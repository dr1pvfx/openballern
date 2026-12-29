import SwiftUI

/// A session is only committed when the rider chooses a row. Browsing the
/// library, including the FTP protocols, leaves the current ride untouched.
enum RideSession: Identifiable {
    case workout(Workout)
    case ramp(RampProtocol)
    case twenty

    var id: String {
        switch self {
        case .workout(let plan): plan.id.uuidString
        case .ramp(let ramp): ramp.rawValue
        case .twenty: "twenty"
        }
    }

    var name: String {
        switch self {
        case .workout(let plan): plan.name
        case .ramp(let ramp): "Ramp test · " + ramp.rawValue
        case .twenty: "20 min test"
        }
    }

    var blocks: [Interval] {
        switch self {
        case .workout(let plan): plan.blocks
        case .ramp(let ramp): ramp.blocks
        case .twenty: Mode.twenty.plan(.sweetSpot)
        }
    }

    func detail(ftp: Int) -> String {
        switch self {
        case .workout(let plan): plan.targetSummary(ftp: ftp)
        case .ramp(let ramp): "5 min at \(ramp.warmup) W, then \(ramp.start) W and +\(ramp.increment) W each minute"
        case .twenty: "20 min prep, 20 min at your own pace, 5 min cool down"
        }
    }

    @MainActor static func selected(in game: Game) -> Self? {
        switch game.mode {
        case .free: nil
        case .workout: .workout(game.selected)
        case .ramp: .ramp(game.rampProtocol)
        case .twenty: .twenty
        }
    }

    @MainActor func select(in game: Game) {
        guard game.preview, game.panel == .training else { return }
        switch self {
        case .workout(let plan):
            game.selected = plan
            game.mode = .workout
        case .ramp(let ramp):
            game.rampProtocol = ramp
            game.mode = .ramp
        case .twenty: game.mode = .twenty
        }
        game.panel = .setup
    }
}

struct RideWorkouts: View {
    @ObservedObject var game: Game
    @Environment(\.scenePhase) private var phase
    let inputEnabled: Bool
    enum Page: String, CaseIterable {
        case quick = "Quick picks", library = "Library", saved = "My Workouts", winter = "Winter plan", tests = "FTP tests"

        var usesBrowser: Bool { self == .library || self == .saved || self == .winter }
    }
    @State private var page = Page.quick
    @State private var showSync = false
    @State private var filter = WorkoutFilter()
    private var tests: Bool { page == .tests }
    @State private var cursor: String?

    private var sessions: [RideSession] {
        if tests { return RampProtocol.allCases.map(RideSession.ramp) + [.twenty] }
        return game.trainingPlans.map(RideSession.workout)
    }

    private var browserItems: [TrainingSession] {
        filter.choices(winter: page == .winter, ftp: game.library.rider.ftp,
                       completions: game.progress.workoutCompletions,
                       savedIDs: page == .saved ? game.library.savedWorkoutIDs : nil, custom: game.customWorkouts)
    }

    var body: some View {
        let emptySaved = page == .saved && game.library.savedWorkoutIDs.isEmpty && game.customWorkouts.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if page == .saved {
                    Button { showSync.toggle() } label: {
                        Label(syncLabel, systemImage: "arrow.triangle.2.circlepath")
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .buttonStyle(Press(small: true))
                    .popover(isPresented: $showSync) {
                        WorkoutSyncControls(game: game, online: game.online)
                            .padding(18).frame(width: 336)
                            .foregroundStyle(.white).background(Paint.ink).environment(\.colorScheme, .dark)
                    }
                } else {
                    Text("Choose a workout").font(.system(size: 24, weight: .heavy, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                Text("\(game.library.rider.ftp) W FTP").digits(14).foregroundStyle(Paint.mint)
                Picker("Category", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 535)
            }
            if let error = game.customWorkoutError, !tests, page != .winter {
                HStack {
                    Text(error).foregroundStyle(Paint.gold)
                    Button("Retry") { game.refreshCustomWorkouts() }.buttonStyle(Press(small: true))
                }
            }
            if emptySaved && game.customWorkoutTask != nil {
                ProgressView("Loading Companion workouts…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if emptySaved {
                ContentUnavailableView {
                    Label("No saved workouts yet", systemImage: "bookmark")
                } description: {
                    Text("Save a workout in Builder, sign in for your Companion workouts or bookmark a Library ride.")
                } actions: {
                    Button("Browse library") { page = .library }.buttonStyle(Press(accent: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if page.usesBrowser {
                WorkoutBrowser(game: game, filter: $filter, page: page, items: browserItems)
            } else {
                quickPicks
            }
        }
        .font(.system(size: 14))
        .task(id: phase) {
            if phase == .active { await game.watchCustomWorkouts() }
        }
        .onAppear {
            filter.threshold = game.library.rider.cyclingThresholdHR.map(String.init) ?? ""
            if game.mode.isTest {
                page = .tests
            } else if game.mode == .workout, let session = WorkoutLibrary.byID[game.selected.id] {
                filter.selection = session.id
                if let slot = WinterPlan.slots[session.id] {
                    filter.week = slot / 4
                    page = .winter
                } else {
                    page = .library
                }
            }
        }
        .onChange(of: page) { _, page in
            cursor = nil
            showSync = false
            if page == .quick || page == .library || page == .saved { game.refreshCustomWorkouts() }
            if page == .saved || page == .library { game.syncWorkouts() }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active, page == .saved || page == .library { game.syncWorkouts() }
        }
        .modifier(RideMenuInput(game: game, panel: .training, enabled: inputEnabled && !showSync, handle: navigate))
    }

    private var syncLabel: String {
        guard game.library.workoutLink != nil else { return "Sync with Companion" }
        guard game.workoutAccountMatches else { return "Sync paused" }
        switch game.workoutSyncStatus {
        case .idle: return "Sync settings"
        case .syncing: return "Syncing…"
        case .synced: return "Synced"
        case .failed: return "Sync failed"
        }
    }

    @ViewBuilder private var quickPicks: some View {
        if tests {
            Text("Use a trainer for an FTP result. Pausing or losing power during the measured effort invalidates the test.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(sessions) { session in
                        row(session).id(session.id)
                    }
                }.padding(5)
            }
            .onChange(of: cursor ?? RideSession.selected(in: game)?.id, initial: true) { _, value in
                if let value { reader.scrollTo(value) }
            }
        }
        if tests {
            Text("Ramp test  ·  Finish with the flag when you can’t hold the target. FTP is 75% of your best minute after warm-up.\n20 min test  ·  Use the gears for a steady effort. FTP is 95% of the average power for those 20 minutes.")
                .font(.system(size: 13)).lineSpacing(4).foregroundStyle(Paint.dim)
        }
    }

    private func navigate(_ action: RideMenuAction) {
        switch action {
        case .back:
            game.panel = .setup
            return
        case .left, .right:
            let pages = Page.allCases
            let current = pages.firstIndex(of: page) ?? 0
            page = pages[min(pages.count - 1, max(0, current + (action == .left ? -1 : 1)))]
            return
        default: break
        }
        if page.usesBrowser {
            let items = browserItems
            guard let item = filter.selected(in: items),
                  let index = items.firstIndex(where: { $0.id == item.id }) else { return }
            if action == .confirm { filter.apply(item, to: game) }
            else { filter.selection = items[min(items.count - 1, max(0, index + (action == .up ? -1 : 1)))].id }
            return
        }
        let options = sessions
        guard !options.isEmpty else { return }
        let currentID = cursor ?? RideSession.selected(in: game)?.id
        let i = options.firstIndex { $0.id == currentID }
        switch action {
        case .back, .left, .right: break
        case .up: cursor = options[max(0, (i ?? 1) - 1)].id
        case .down: cursor = options[min(options.count - 1, (i ?? -1) + 1)].id
        case .confirm: options[i ?? 0].select(in: game)
        }
    }

    private func row(_ session: RideSession) -> some View {
        let ftp = game.library.rider.ftp
        let active = RideSession.selected(in: game)?.id == session.id
        let blocks = session.blocks
        return Button { session.select(in: game) } label: {
            HStack(spacing: 20) {
                BlockGraph(blocks: blocks, ftp: ftp).frame(width: 152, height: 45).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(session.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text(session.detail(ftp: ftp)).foregroundStyle(Paint.dim).lineLimit(2)
                }
                Spacer()
                if case .ramp = session {
                    Text("Up to 41 min").digits(15)
                } else {
                    Text(durationText(blocks.reduce(0) { $0 + $1.seconds })).digits(15)
                }
                Image(systemName: active ? "checkmark.circle.fill" : "chevron.right")
                    .foregroundStyle(active ? Paint.orange : Paint.dim).frame(width: 22)
            }
            .padding(.horizontal, 18).frame(height: 76).tile(active).contentShape(Rectangle())
        }
        .buttonStyle(.plain).rideCursor(session.id == cursor)
        .accessibilityLabel(session.name + ", " + session.detail(ftp: ftp))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension Workout {
    func targetSummary(ftp: Int) -> String {
        let powers = blocks.map { $0.watts(ftp: ftp) }
        guard let low = powers.min(), let high = powers.max() else { return "No intervals" }
        let units: String
        if blocks.allSatisfy(\.absolute) { units = "Fixed watts" }
        else if WorkoutLibrary.byID[id]?.heartPercent != nil { units = "HR guided" }
        else { units = blocks.contains(where: \.absolute) ? "FTP + fixed" : "Scales with FTP" }
        let range = low == high ? "\(high) W" : "\(low)–\(high) W"
        return "\(range)  ·  \(units)"
    }
}

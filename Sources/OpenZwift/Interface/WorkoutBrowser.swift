import SwiftUI

struct WorkoutFilter {
    var focus: WorkoutFocus?
    var intensity: WorkoutIntensity?
    // Keep the most recent choice when the rider moves one limit past the other.
    var minimumMinutes: Int? {
        didSet {
            if let minimumMinutes, let maximumMinutes, minimumMinutes > maximumMinutes {
                self.maximumMinutes = nil
            }
        }
    }
    var maximumMinutes: Int? {
        didSet {
            if let minimumMinutes, let maximumMinutes, maximumMinutes < minimumMinutes {
                self.minimumMinutes = nil
            }
        }
    }
    var query = ""
    var threshold = ""
    var selection: UUID?
    var week = WinterPlan.week(at: Date(), calendar: WinterPlan.calendar(.current)) ?? 0

    private static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "₂", with: "2").filter { !$0.isWhitespace && $0 != "-" }
    }

    private static let index: [(item: TrainingSession, seconds: Int, search: String)] = {
        WorkoutLibrary.sessions.map { session in
            let terms = [session.focus.rawValue, session.workout.name, session.source?.rawValue ?? ""]
            return (session, session.workout.duration, normalized(terms.joined(separator: " ")))
        }.sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.workout.name < rhs.0.workout.name }
            return lhs.1 < rhs.1
        }
    }()

    static let featuredLimit = 3

    func choices(winter: Bool, ftp: Int, completions: [UUID: Int] = [:], savedIDs: Set<UUID>? = nil,
                 custom: [Workout] = []) -> [TrainingSession] {
        if winter { return Array(WinterPlan.sessions[(week * 4)..<(week * 4 + 4)]) }
        let term = Self.normalized(query)
        let minimumSeconds = (minimumMinutes ?? 0) * 60
        let maximumSeconds = maximumMinutes.map { $0 * 60 } ?? .max
        func matchesFilters(_ item: TrainingSession, seconds: Int, search: String) -> Bool {
            (focus == nil || item.focus == focus) &&
                seconds >= minimumSeconds && seconds <= maximumSeconds &&
                (intensity == nil || item.intensity(ftp: ftp) == intensity) &&
                (term.isEmpty || search.contains(term))
        }
        let matches: [TrainingSession] = Self.index.compactMap { row in
            if let savedIDs, !savedIDs.contains(row.item.id) { return nil }
            return matchesFilters(row.item, seconds: row.seconds, search: row.search) ? row.item : nil
        }
        let personal = custom.map(TrainingSession.init(custom:)).filter { item in
            matchesFilters(item, seconds: item.workout.duration, search: Self.normalized("Custom " + item.workout.name))
        }.sorted { ($0.workout.duration, $0.workout.name) < ($1.workout.duration, $1.workout.name) }
        if savedIDs != nil { return personal + matches }
        // Keep controller navigation in the same order as the cards and
        // preserve the usual duration/name ordering in the rest of the list.
        var top: [(item: TrainingSession, rank: (Int, Int))] = []
        for item in matches {
            let rank = (-(completions[item.id] ?? 0), WorkoutLibrary.featuredOrder[item.id] ?? Int.max)
            let position = top.firstIndex { rank < $0.rank } ?? top.count
            if position < Self.featuredLimit {
                top.insert((item, rank), at: position)
                if top.count > Self.featuredLimit { top.removeLast() }
            }
        }
        let featured = top.map(\.item)
        let ids = Set(featured.map(\.id))
        return featured + personal + matches.filter { !ids.contains($0.id) }
    }

    mutating func resetFilters() {
        self = WorkoutFilter(threshold: threshold, week: week)
    }

    func selected(in choices: [TrainingSession]) -> TrainingSession? {
        choices.first { $0.id == selection } ?? choices.first
    }

    func canSelect(_ item: TrainingSession) -> Bool {
        item.heartPercent == nil || HeartRateControl.thresholdRange.contains(Int(threshold) ?? 0)
    }

    @MainActor func apply(_ item: TrainingSession, to game: Game) {
        guard game.preview, game.panel == .training, canSelect(item) else { return }
        var rider = game.library.rider
        if item.heartPercent != nil, rider.cyclingThresholdHR != Int(threshold) {
            rider.cyclingThresholdHR = Int(threshold)
            guard game.saveRider(rider) else { return }
        }
        RideSession.workout(item.workout).select(in: game)
    }
}

struct WorkoutBrowser: View {
    @ObservedObject var game: Game
    @Binding var filter: WorkoutFilter
    let page: RideWorkouts.Page
    let items: [TrainingSession]
    private var winter: Bool { page == .winter }
    private var ftp: Int { game.library.rider.ftp }
    private let calendar = WinterPlan.calendar(.current)
    private var season: Int {
        let now = Date()
        return calendar.component(.year, from: now) + (calendar.component(.month, from: now) >= 10 ? 1 : 0)
    }
    private var completed: Set<Int> { game.progress.winter.completed[season] ?? [] }

    var body: some View {
        let selected = filter.selected(in: items)
        let picks = items.prefix(page == .library ? WorkoutFilter.featuredLimit : 0).prefix { $0.focus != .custom }
        let remaining = items.dropFirst(picks.count)
        VStack(spacing: 12) {
            if winter { schedule } else { controls(count: items.count) }
            if let selected {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !picks.isEmpty {
                            Label("Featured", systemImage: "star.fill").captionStyle(Paint.mint)
                                .help("Your most completed matches come first. Classic picks fill any remaining spots.")
                            HStack(spacing: 8) {
                                ForEach(picks) { item in
                                    card(item, active: item.id == selected.id)
                                }
                            }.padding(2)
                            if !remaining.isEmpty { Text("More workouts").captionStyle(Paint.dim) }
                        }
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(remaining) { item in
                                        row(item, active: item.id == selected.id).id(item.id)
                                    }
                                }.padding(2)
                            }
                            .onChange(of: selected.id, initial: true) { _, value in
                                if picks.contains(where: { $0.id == value }) {
                                    if let first = remaining.first { reader.scrollTo(first.id, anchor: .top) }
                                } else {
                                    reader.scrollTo(value)
                                }
                            }
                        }.id(page)
                    }
                    details(selected).frame(width: 330)
                }
            } else {
                ContentUnavailableView {
                    Label(page == .saved ? "No matching saved workouts" : "No matching workouts", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another intensity, duration or search.")
                } actions: {
                    Button("Clear filters") { filter.resetFilters() }.buttonStyle(Press(small: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private static let intensityHint = "Peak target as a share of FTP · Easy up to 75% · Medium up to 95% · Hard above 95%"

    private func intensityLabel(_ item: TrainingSession) -> some View {
        let level = item.intensity(ftp: ftp)
        let color = level == .easy ? Paint.mint : level == .medium ? Paint.gold : Paint.orange
        return Text(level.rawValue).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
            .help(Self.intensityHint)
    }

    private var bookmark: some View {
        Image(systemName: "bookmark.fill").foregroundStyle(Paint.mint).accessibilityLabel("In My Workouts")
    }

    private func card(_ item: TrainingSession, active: Bool) -> some View {
        let plan = item.workout
        let count = game.progress.workoutCompletions[item.id, default: 0]
        let includesTime = plan.name.hasSuffix(" · \(plan.duration / 60) min")
        return Button { filter.selection = item.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if game.library.savedWorkoutIDs.contains(item.id) { bookmark }
                    ViewThatFits(in: .horizontal) {
                        Text(count == 0 ? "Classic pick" : "Ridden \(count)×")
                        if count == 0 {
                            Image(systemName: "star.fill").accessibilityLabel("Classic pick")
                        } else {
                            Text("\(count)×").accessibilityLabel("Ridden \(count) times")
                        }
                    }.foregroundStyle(count == 0 ? Paint.dim : Paint.mint)
                    Spacer(minLength: 0)
                    Text(includesTime ? item.focus.rawValue : durationText(plan.duration)).monospacedDigit().layoutPriority(1)
                }.font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(plan.name).font(.system(size: 14, weight: .bold)).lineLimit(2, reservesSpace: true)
                    .minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    BlockGraph(blocks: plan.blocks, ftp: ftp).frame(height: 26).accessibilityHidden(true)
                    intensityLabel(item).fixedSize()
                }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading).tile(active).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private static let durations = Array(stride(from: 15, through: 90, by: 5)) + [105, 120, 135, 150, 165, 180]

    private func controls(count: Int) -> some View {
        HStack(spacing: 8) {
            Picker("Category", selection: $filter.focus) {
                Text("All categories").tag(nil as WorkoutFocus?)
                ForEach(WorkoutFocus.allCases, id: \.self) { focus in
                    Text(focus.rawValue).tag(Optional(focus))
                }
            }.labelsHidden().frame(width: 145)
            Picker("Intensity", selection: $filter.intensity) {
                Text("Any intensity").tag(nil as WorkoutIntensity?)
                ForEach(WorkoutIntensity.allCases, id: \.self) { level in
                    Text(level.rawValue).tag(Optional(level))
                }
            }.labelsHidden().frame(width: 125).help(Self.intensityHint).accessibilityHint(Self.intensityHint)
            HStack(spacing: 6) {
                Image(systemName: "clock").foregroundStyle(Paint.dim).accessibilityHidden(true)
                Picker("Minimum duration", selection: $filter.minimumMinutes) {
                    Text("No minimum").tag(nil as Int?)
                    ForEach(Self.durations, id: \.self) { Text("From \($0) min").tag(Optional($0)) }
                }.labelsHidden().frame(width: 130)
                Picker("Maximum duration", selection: $filter.maximumMinutes) {
                    Text("No maximum").tag(nil as Int?)
                    ForEach(Self.durations, id: \.self) { Text("Up to \($0) min").tag(Optional($0)) }
                }.labelsHidden().frame(width: 130)
            }
            TextField("Search…", text: $filter.query).fieldStyle().accessibilityLabel("Search workouts")
                .help("Search by name, category, interval pattern or source")
            Text(count == 1 ? "1 ride" : "\(count) rides").digits(13).foregroundStyle(Paint.dim)
            IconButton(icon: "arrow.counterclockwise", label: "Reset filters", size: 34) {
                filter.resetFilters()
            }
        }.pickerStyle(.menu)
    }

    private var schedule: some View {
        HStack(spacing: 12) {
            Image(systemName: "snowflake").font(.title).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 4) {
                Text(WinterPlan.title).font(.headline)
                Text("Jan 1 – Apr 1, \(String(season))  ·  4 × 45 min  ·  \(completed.count)/52 rides")
                    .foregroundStyle(Paint.dim)
            }
            Spacer(minLength: 0)
            Picker("Week", selection: $filter.week) {
                ForEach(WinterPlan.phases.indices, id: \.self) { index in
                    Text("Week \(index + 1) · \(WinterPlan.phases[index])").tag(index)
                }
            }.pickerStyle(.menu).labelsHidden().frame(width: 245)
            let done = completed.filter { $0 / 4 == filter.week }.count
            Text("\(done)/4").digits(16).foregroundStyle(Paint.mint)
        }.lineLimit(1).minimumScaleFactor(0.78).padding(12).tile()
    }

    private func row(_ item: TrainingSession, active: Bool) -> some View {
        let plan = item.workout
        let slot = WinterPlan.slots[item.id]
        return Button { filter.selection = item.id } label: {
            HStack(spacing: 12) {
                BlockGraph(blocks: plan.blocks, ftp: ftp).frame(width: 86, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.name).font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 6) {
                        if let slot {
                            Text(WinterPlan.date(slot: slot, year: season, calendar: calendar),
                                 format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        }
                        Text(item.focus.rawValue)
                        if !winter {
                            intensityLabel(item)
                            if game.library.savedWorkoutIDs.contains(item.id) { bookmark }
                        }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                }
                Spacer(minLength: 0)
                if let slot, completed.contains(slot) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.mint).accessibilityLabel("Completed")
                } else {
                    Text(durationText(plan.duration)).digits(13).foregroundStyle(active ? .white : Paint.dim)
                }
            }.padding(.horizontal, 12).frame(height: 65).tile(active).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func details(_ item: TrainingSession) -> some View {
        let plan = item.workout
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(item.focus.rawValue.uppercased()).captionStyle(Paint.mint)
                        Spacer()
                        if !winter { intensityLabel(item) }
                    }
                    Text(plan.name).font(.system(size: 19, weight: .heavy, design: .rounded)).fixedSize(horizontal: false, vertical: true)
                    BlockGraph(blocks: plan.blocks, ftp: ftp).frame(height: 54)
                    Text(plan.targetSummary(ftp: ftp)).digits(14)
                    Text(item.focus.guidance).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                    if let percent = item.heartPercent { heartSetup(percent: percent) }
                    if winter, let badge = game.progress.badges.first(where: { $0.id == WinterPlan.badgeID }) {
                        HStack(spacing: 10) {
                            Medal(badge: badge, size: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(badge.name).bold()
                                Text(badge.earned ? "Earned" : "All 4 rides each week · \(game.progress.winter.weeks(in: season))/13 weeks. Days are flexible within each week.")
                                    .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(10).tile()
                    }
                    if let source = item.source {
                        Link(destination: source.url) {
                            Label("Method · \(source.rawValue)", systemImage: "arrow.up.right.square")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.cyan)
                        }
                    } else {
                        let online = game.companionWorkouts.contains(plan)
                        Label(online ? "Companion" : "On this device", systemImage: online ? "cloud" : "internaldrive")
                            .foregroundStyle(Paint.mint)
                    }
                    DisclosureGroup("Intervals · \(plan.blocks.count)") {
                        ForEach(plan.blocks) { block in
                            HStack {
                                Text(block.name)
                                Spacer()
                                Text(durationText(block.seconds))
                                Text(block.powerLabel(ftp: ftp)).foregroundStyle(Paint.mint)
                            }.font(.system(size: 12)).monospacedDigit()
                        }
                    }.id(item.id)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !winter, item.focus != .custom {
                let saved = game.library.savedWorkoutIDs.contains(item.id)
                Button { game.setWorkoutSaved(item.id, saved: !saved) } label: {
                    Label(saved ? "Remove from My Workouts" : "Add to My Workouts",
                          systemImage: saved ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(saved ? Paint.mint : .white).frame(maxWidth: .infinity)
                }.buttonStyle(Press(small: true))
            }
            Button { filter.apply(item, to: game) } label: {
                Label("Select workout · " + durationText(plan.duration), systemImage: "bicycle")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(Press(accent: true)).disabled(!filter.canSelect(item))
        }.padding(14).tile()
    }

    private func heartSetup(percent: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Cycling threshold HR").bold()
                Spacer()
                TextField("bpm", text: $filter.threshold).fieldStyle().frame(width: 76)
                    .accessibilityLabel("Cycling threshold heart rate in beats per minute")
            }
            if let goal = HeartRateControl.goal(threshold: Int(filter.threshold), percent: percent) {
                Label("Goal \(goal) bpm · \(percent)% of threshold", systemImage: "heart.fill").foregroundStyle(Paint.pink)
            } else {
                Text("Enter your cycling threshold (80–220 bpm).").foregroundStyle(Paint.gold)
            }
            Text("Pair a heart sensor for automatic targets. If the signal drops, power won’t increase.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13))
    }
}

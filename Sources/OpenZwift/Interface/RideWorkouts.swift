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
    let inputEnabled: Bool
    @State private var tests = false
    @State private var cursor: String?

    private var sessions: [RideSession] {
        if tests { return RampProtocol.allCases.map(RideSession.ramp) + [.twenty] }
        return game.trainingPlans.map(RideSession.workout)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Choose a workout").font(.system(size: 24, weight: .heavy, design: .rounded))
                Spacer()
                Text("\(game.library.rider.ftp) W FTP").digits(14).foregroundStyle(Paint.mint)
                Picker("Category", selection: $tests) {
                    Text("Workouts").tag(false)
                    Text("FTP tests").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 248)
            }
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
        .font(.system(size: 14))
        .onAppear { tests = game.mode.isTest }
        .onChange(of: tests) { _, _ in cursor = nil }
        .modifier(RideMenuInput(game: game, panel: .training, enabled: inputEnabled, handle: navigate))
    }

    private func navigate(_ action: RideMenuAction) {
        let options = sessions
        guard !options.isEmpty else { return }
        let currentID = cursor ?? RideSession.selected(in: game)?.id
        let i = options.firstIndex { $0.id == currentID }
        switch action {
        case .back: game.panel = .setup
        case .left: tests = false
        case .right: tests = true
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
        let units = blocks.allSatisfy(\.absolute) ? "Fixed watts" :
            (blocks.contains(where: \.absolute) ? "FTP + fixed" : "Scales with FTP")
        let range = low == high ? "\(high) W" : "\(low)–\(high) W"
        return "\(range)  ·  \(units)"
    }
}

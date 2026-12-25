import SwiftUI

enum RideChoice: Int, CaseIterable {
    case free, workouts, worlds, realWorld, advanced, start

    func moving(_ action: RideMenuAction) -> Self {
        switch action {
        case .left: Self(rawValue: rawValue - rawValue % 2) ?? self
        case .right: Self(rawValue: rawValue - rawValue % 2 + 1) ?? self
        case .up: Self(rawValue: rawValue - 2) ?? self
        case .down: Self(rawValue: rawValue + 2) ?? self
        case .back, .confirm: self
        }
    }

    @MainActor func select(in game: Game) {
        guard game.preview, game.panel == .setup, game.result == nil else { return }
        switch self {
        case .free: game.mode = .free
        case .workouts: game.open(.training)
        case .worlds: game.open(.worlds)
        case .realWorld: game.open(.realLife)
        case .advanced: game.open(.advanced)
        case .start:
            if game.ride.roam?.ready == false { game.open(.realLife) }
            else if !game.inputReady { game.open(.devices) }
            else if game.canStart { game.start() }
        }
    }
}

struct RideHome: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    @ObservedObject var online: Multiplayer
    let inputEnabled: Bool
    let showGuide: () -> Void
    @State private var cursor: RideChoice?
    @State private var hover: RideChoice?
    @State private var editingWeather = false

    private var world: RideWorld { game.world }
    private var ftp: Int { game.library.rider.ftp }
    private var holdingPower: Bool { game.mode == .free && game.startFreeERG }
    private var startTitle: String {
        if game.ride.roam?.ready == false { return "Change start" }
        if !game.inputReady { return "Pair trainer" }
        if game.source == .demo { return "Start demo" }
        return game.mode.isTest ? "Start FTP test" : "Start ride"
    }

    var body: some View {
        GeometryReader { geo in
            let gap = max(24, min(64, geo.size.width * 0.045))
            let height = min(540, geo.size.height - 44)
            HStack(spacing: gap) {
                VStack(alignment: .leading, spacing: 0) {
                    choices("Ride type") {
                        choice(.free, "Free ride", "bicycle", game.mode == .free)
                        choice(.workouts, "ERG workout", "chart.bar.fill", game.mode != .free)
                    }
                    Spacer(minLength: 18)
                    choices("Location") {
                        choice(.worlds, "Worlds", "globe.americas.fill", world.track == nil)
                        choice(.realWorld, "Real world", "map.fill", world.track != nil)
                    }
                    Spacer(minLength: 16)
                    if world.track != nil {
                        WeatherPicker(settings: $game.weatherSettings) { editingWeather = $0 }
                            .padding(12)
                            .background(Paint.panel.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paint.line))
                        Spacer(minLength: 6)
                    }
                    Button { pick(.advanced) } label: {
                        Label("Advanced options", systemImage: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(hover == .advanced ? .white : Paint.dim)
                            .padding(.horizontal, 4).frame(height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).rideCursor(cursor == .advanced)
                        .onHover { highlight(.advanced, $0) }
                }
                .frame(width: (geo.size.width - gap) * 0.45, height: height - 24)
                preview.frame(height: height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .modifier(RideMenuInput(game: game, panel: .setup, enabled: inputEnabled && !editingWeather) { action in
            switch action {
            case .back: cursor = nil
            case .confirm:
                if let cursor { pick(cursor) } else { cursor = .start }
            default:
                cursor = (cursor ?? (game.mode == .free ? RideChoice.free : .workouts)).moving(action)
            }
        })
    }

    private func pick(_ choice: RideChoice) {
        cursor = nil
        choice.select(in: game)
    }

    private func highlight(_ choice: RideChoice, _ inside: Bool) {
        if inside { hover = choice; cursor = nil }
        else if hover == choice { hover = nil }
    }

    private func choices<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 24, weight: .heavy, design: .rounded)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12, content: content)
        }
    }

    private func choice(_ item: RideChoice, _ title: String, _ symbol: String, _ selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button { pick(item) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Image(systemName: symbol).font(.system(size: 26, weight: .bold)).frame(height: 31)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .bold)).foregroundStyle(Paint.orange)
                    }
                }
                HStack(spacing: 3) {
                    Text(title).font(.system(size: 18, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if item != .free {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .heavy)).opacity(0.7)
                    }
                }
            }
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 100, maxHeight: 132)
            .foregroundStyle(selected ? Paint.ink : Color.white)
            .background(selected ? Color.white : Paint.panel.opacity(0.9), in: shape)
            .overlay(shape.strokeBorder(hover == item ? Paint.orange : Paint.line, lineWidth: hover == item ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain).rideCursor(cursor == item)
        .onHover { highlight(item, $0) }
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
        .help(tooltip(item))
    }

    private func tooltip(_ item: RideChoice) -> String {
        switch item {
        case .free: "Ride at your own pace. Hold a steady wattage in Advanced options."
        case .workouts: "Choose an interval workout or an FTP test."
        case .worlds: "Choose a virtual world and ride as many laps as you like."
        case .realWorld: "Browse routes, use your own GPX or free roam from a GPS location."
        case .advanced, .start: ""
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            artwork
            VStack(alignment: .leading, spacing: 13) {
                Text(world.track?.roamStart?.name ?? world.track?.sourceRoute.name ?? world.name)
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.65).fixedSize(horizontal: false, vertical: true)
                    .help(world.name)
                stats
                if let session = RideSession.selected(in: game) {
                    workout(session)
                } else {
                    if game.ride.roam == nil {
                        ProfileGraph(distance: 0, world: world, marker: false).frame(height: 48)
                    }
                    if holdingPower {
                        Label("Hold \(game.freeERGStartWatts) W", systemImage: "bolt.fill").foregroundStyle(Paint.mint)
                    }
                }
                status
                Button { pick(.start) } label: {
                    Label(startTitle, systemImage: game.ride.roam?.ready == false ? "mappin" :
                            game.inputReady ? "play.fill" : Panel.devices.icon)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(Paint.orange, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .brightness(hover == .start ? 0.08 : 0)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).rideCursor(cursor == .start)
                .onHover { highlight(.start, $0) }
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 22)
        }
        .background(Paint.panel)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Paint.line))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
    }

    @ViewBuilder private var artwork: some View {
        if let track = world.track {
            TrackMapView(track: track, distance: 0, overview: !track.isRoaming,
                         streets: track.isRoaming ? game.scenery.snapshot?.mapRoads ?? [] : [], roam: game.ride.roam)
                .id(track.id).accessibilityHidden(true)
        } else if let picture = WorldPicker.pictures[world] {
            GeometryReader { proxy in
                Image(nsImage: picture).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            }.accessibilityHidden(true)
        }
    }

    private var stats: some View {
        HStack(spacing: 16) {
            if let point = world.track?.roamStart {
                Label("Free roam", systemImage: "location.fill")
                Text(String(format: "%.5f°, %.5f°", point.latitude, point.longitude))
            } else {
                Label(world.track == nil ? "\(world.distanceLabel) per lap" : world.distanceLabel,
                      systemImage: world.track == nil ? "arrow.triangle.2.circlepath" : "flag.checkered")
                Label("\(world.ascent) m", systemImage: "mountain.2.fill")
                if world.track?.outbound != nil { Text("Out and back") }
            }
        }.foregroundStyle(Paint.dim).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func workout(_ session: RideSession) -> some View {
        HStack(spacing: 12) {
            BlockGraph(blocks: session.blocks, ftp: ftp).frame(width: 94, height: 45).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name).font(.system(size: 16, weight: .bold)).lineLimit(1).help(session.name)
                Text(game.mode == .ramp ? "+\(game.rampProtocol.increment) W each minute" :
                     game.mode == .twenty ? "45 min  ·  Self-paced test" :
                     "\(durationText(game.selected.duration))  ·  \(game.selected.targetSummary(ftp: ftp))")
                    .font(.system(size: 12)).foregroundStyle(Paint.dim).lineLimit(2)
            }
        }
    }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let roam = game.ride.roam, !roam.ready {
                RoamLoadStatus(scenery: game.scenery, status: roam.status)
            } else if game.source == .demo {
                Text("Simulated power · No recording or FTP changes")
            } else if game.inputReady {
                Label("\(devices.trainerName ?? "Trainer") · Connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Paint.mint).lineLimit(1)
            } else if FirstRidePlan.shouldOffer(in: game) {
                Button(action: showGuide) {
                    Label("First ride? Open the pairing guide", systemImage: "questionmark.circle")
                        .foregroundStyle(Paint.mint)
                }.buttonStyle(.plain)
            } else {
                Text("Pedal to wake your trainer, then pair it to ride.")
            }
            if let track = world.track {
                RideMapStatus(scenery: game.scenery, streaming: game.liveEarth)
                if game.mode != .free && !track.isRoaming {
                    Text(game.mode.isTest ? "Ends at the route finish or the end of the test."
                         : "After the workout, keep riding until the route finish.")
                }
            }
            FriendSharing(online: online).foregroundStyle(Paint.mint)
            if game.startOnDesktop { Label("Desktop mode", systemImage: "macwindow") }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.dim)
        .lineLimit(2).minimumScaleFactor(0.85)
    }
}

private struct RideMapStatus: View {
    @ObservedObject var scenery: RealScenery
    let streaming: Bool

    var body: some View {
        if let label = scenery.snapshot?.atlasLabel {
            Label(label, systemImage: "map.fill").foregroundStyle(Paint.mint)
        } else if streaming {
            Text("Streaming maps")
        }
    }
}

private struct RoamLoadStatus: View {
    @ObservedObject var scenery: RealScenery
    let status: String

    var body: some View {
        let waiting = scenery.snapshot == nil && scenery.status != "GPX only"
        Label(waiting ? scenery.status : status, systemImage: "map")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.gold).lineLimit(2)
    }
}

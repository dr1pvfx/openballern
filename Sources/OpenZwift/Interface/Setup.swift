import SwiftUI

/// Keep the ride state and an explicit pause within reach while the HUD is covered.
struct RideMenuControls: View {
    @ObservedObject var game: Game

    var body: some View {
        if !game.preview && game.result == nil {
            HStack(spacing: 8) {
                Text(game.paused ? "Ride paused" : "Riding · \(durationText(Int(game.ride.elapsed)))")
                    .digits(13).foregroundStyle(game.paused ? Paint.gold : Paint.mint)
                IconButton(icon: game.paused ? "play.fill" : "pause.fill",
                           label: game.paused ? "Resume ride" : "Pause ride", size: 34) { game.pause() }
            }.fixedSize()
        }
    }
}

struct SetupPanel: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    @State private var guide = false
    @State private var popup: Popup?
    @State private var computer: ComputerSession?
    private enum Popup { case profile, settings, ftp, help }

    private var page: Panel { game.panel ?? .setup }
    private var home: Bool { game.preview && page == .setup }

    var body: some View {
        Group {
            if guide && home {
                FirstRideGuide(game: game, devices: devices, online: game.online) { guide = false }
            } else {
                GeometryReader { proxy in
                    let inset = max(24, min(72, proxy.size.width * 0.045))
                    VStack(spacing: 0) {
                        header.padding(.horizontal, inset)
                            .frame(height: min(80, proxy.size.height * 0.105))
                            .background(Paint.ink.opacity(0.94))
                            .overlay(alignment: .bottom) { Rectangle().fill(Paint.line).frame(height: 1) }
                        if home {
                            RideHome(game: game, devices: devices, online: game.online, inputEnabled: popup == nil && computer == nil) {
                                guide = true
                            }.frame(maxWidth: 1180).padding(.horizontal, inset)
                        } else {
                            details.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .background(LinearGradient(colors: [Paint.ink.opacity(0.76), Paint.ink.opacity(0.45), Paint.ink.opacity(0.8)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .frame(minWidth: 828, minHeight: 610)
            }
        }
        .rideSheet(item: $computer) { ComputerEditor(game: game, session: $0) }
        .onChange(of: game.panel) { _, panel in
            popup = nil
            if panel != .setup { guide = false }
        }
    }

    private func showing(_ item: Popup) -> Binding<Bool> {
        Binding(get: { popup == item || (item == .profile && popup == .ftp) || (item == .settings && popup == .help) },
                set: { popup = $0 ? item : nil })
    }

    private var header: some View {
        HStack(spacing: 12) {
            Brand().fixedSize()
            Spacer(minLength: 0)
            headerLink("Garage", icon: "bicycle") { game.openCareer(.garage, showBikes: true) }
                .help("Garage · \(game.library.rider.kit?.bikeName ?? RiderKit.standard.bikeName)")
            headerLink("Friends", icon: Panel.friends.icon, active: page == .friends) { game.open(.friends) }
                .overlay(alignment: .topTrailing) {
                    if page != .friends && game.preview { FriendsBadge(online: game.online) }
                }
            OnlineButton(game: game, online: game.online).fixedSize()
            Divider().frame(height: 26)
            Button { popup = .profile } label: {
                HStack(spacing: 8) {
                    RankShield(level: game.progress.level, size: 33)
                    Text(game.library.rider.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        .frame(maxWidth: 104, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Paint.dim)
                }.frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Profile, FTP, career and history")
            .accessibilityLabel("Profile · \(game.library.rider.name)")
            .popover(isPresented: showing(.profile)) {
                if popup == .ftp { FTPEntry(game: game).id(game.library.active) }
                else { menu(profile: true) }
            }
            IconButton(icon: "gearshape.fill", label: "Settings", size: 40) { popup = .settings }
                .popover(isPresented: showing(.settings)) {
                    if popup == .help { SetupTips(title: page.rawValue, tips: page.tips) }
                    else { menu(profile: false) }
                }
            if home && game.allowsDemoRides {
                IconButton(icon: "xmark", label: "Back to demo", size: 36) { game.close() }
            }
        }
    }

    private func headerLink(_ title: String, icon: String, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(active ? Paint.mint : Color.white)
                .padding(.horizontal, 6).frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize()
    }

    private func menu(profile: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(profile ? "Profile" : "Settings").font(.title3.bold()).padding(8)
            if profile && game.preview {
                menuLink("Switch rider", icon: "person.2.fill") { game.showRiderPicker() }
            }
            ForEach(profile ? Panel.profilePages : Panel.settingsPages, id: \.self) { item in
                menuLink(item.rawValue, icon: item.icon) {
                    if item == .career { game.openCareer() } else { game.open(item) }
                }.help(item.setupHelp)
            }
            Divider()
            if profile {
                menuLink("Edit FTP · \(game.library.rider.ftp) W", icon: "pencil") { popup = .ftp }
                    .disabled(page == .riders)
            } else {
                #if os(macOS)
                GraphicsPicker(game: game).padding(5)
                #endif
                menuLink("Bike computer", icon: "rectangle.split.2x2") {
                    computer = ComputerSession(settings: game.hudSettings)
                }
                RideAlertButton(alerts: game.alerts, compact: true).padding(5)
                if home && game.mode == .free && game.world.track == nil {
                    menuLink("First ride", icon: "flag.fill") { guide = true }
                }
                menuLink("Help with \(page.rawValue)", icon: "questionmark.circle") { popup = .help }
            }
        }.padding(12).frame(width: 256).preferredColorScheme(.dark)
    }

    private func menuLink(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            popup = nil
            action()
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(Press(small: true))
    }

    private func returnToSetup() {
        game.devices.stopScan()
        game.panel = .setup
    }

    private var details: some View {
        VStack(spacing: 12) {
            HStack {
                if page != .setup {
                    Button(action: returnToSetup) {
                        Label(game.preview ? "Ride setup" : "Ride menu", systemImage: "chevron.left")
                    }.buttonStyle(Press(small: true))
                        .modifier(RideMenuInput(game: game, panel: page,
                                                enabled: popup == nil && computer == nil && [.advanced, .devices].contains(page),
                                                backOnly: true) { _ in returnToSetup() })
                }
                Spacer()
                RideMenuControls(game: game)
                if page == .devices && game.preview && game.allowsDemoRides {
                    Picker("Power source", selection: $game.source) {
                        ForEach(RideInput.allCases, id: \.self) { input in Text(input.rawValue).tag(input) }
                    }.pickerStyle(.segmented).frame(width: 286)
                }
                if page == .training {
                    Button { game.open(.workouts) } label: {
                        Label("Builder", systemImage: Panel.workouts.icon)
                    }.buttonStyle(Press(small: true))
                }
                IconButton(icon: "questionmark.circle", label: "Help with \(page.rawValue)", size: 34) { popup = .help }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if !game.preview {
                HStack {
                    Button(game.usesControl ? "End & release  ·  Esc" : "Finish ride") { game.finish() }.buttonStyle(Press())
                    Spacer()
                    if page == .setup && game.ride.roam == nil { TrafficControls(game: game) }
                    Spacer()
                    Button("Back to ride") { game.close() }.buttonStyle(Press(accent: true))
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(maxWidth: page == .realLife || page == .training || page == .worlds ? 1060 : 870, maxHeight: 608)
        .glass(22).padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .friends: FriendsPane(game: game, online: game.online).id(game.library.active)
        case .online: OnlinePane(game: game, online: game.online)
        case .worlds: WorldPicker(game: game, inputEnabled: popup == nil && computer == nil)
        case .realLife: RealLifePane(game: game, inputEnabled: popup == nil && computer == nil)
        case .speed: SpeedSetup(game: game).id(game.library.active)
        case .devices: DevicesPane(game: game, devices: devices)
        case .workouts: Builder(game: game)
        case .training: RideWorkouts(game: game, inputEnabled: popup == nil && computer == nil)
        case .advanced: AdvancedOptions(game: game)
        case .riders: Profiles(game: game)
        case .history: History(game: game)
        case .coach: TrainerPane(coach: game.coach)
        default: currentRide
        }
    }

    private var currentRide: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ride menu").font(.system(size: 26, weight: .heavy, design: .rounded))
            Text(game.ride.mode.rawValue + "  ·  " + game.ride.world.name).font(.title3.bold())
            if let track = game.ride.world.track {
                EarthSettings(game: game, online: game.online, track: track).frame(maxWidth: 500)
            } else {
                WorldBanner(world: game.ride.world, title: game.ride.world.name,
                            detail: game.ride.world.distanceLabel + " per lap", height: 164)
                ProfileGraph(distance: game.ride.distance, world: game.ride.world).frame(height: 54)
            }
            if game.ride.mode == .free {
                Text(game.ride.target.map { "ERG · \($0) W" } ?? "Free shifting").foregroundStyle(Paint.mint)
            }
        }
    }
}

#if os(macOS)
private struct GraphicsPicker: View {
    @ObservedObject var game: Game
    @AppStorage(RideGraphics.key) private var mode = RideGraphics.auto

    var body: some View {
        Picker("Graphics", selection: Binding(get: { mode }, set: { choice in
            mode = choice
            game.scene?.graphics = choice
        })) {
            ForEach(RideGraphics.allCases, id: \.self) { choice in
                if choice == .auto, mode == .auto, let scene = game.scene {
                    Text(scene.usingUHD ? "Auto · UHD" : "Auto · Standard").tag(choice)
                } else if choice == .uhd, mode == .uhd, game.scene?.usingUHD == false {
                    Text("UHD unavailable").tag(choice)
                } else {
                    Text(choice.rawValue).tag(choice)
                }
            }
        }
        .pickerStyle(.menu)
        .help("UHD adds soft shadows, richer lighting and up to 4K supersampling. Auto switches to Standard if the GPU can’t keep up.")
    }
}
#endif

private struct AdvancedOptions: View {
    @ObservedObject var game: Game

    private var showsGearRange: Bool {
        game.source == .bluetooth && ((game.mode == .free && !game.startFreeERG) || game.mode == .twenty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Advanced options").font(.system(size: 23, weight: .heavy, design: .rounded))
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 16) {
                    if game.mode == .free {
                        Text("Free ride control").font(.headline)
                        freeRideControl
                    }
                    if showsGearRange {
                        Picker("Gear range", selection: $game.strength) {
                            Text("Light").tag(0.65)
                            Text("Standard").tag(1.0)
                            Text("Strong").tag(1.25)
                        }.pickerStyle(.segmented)
                        Text("Changes how the gears feel. Your measured power still determines speed.")
                            .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    if game.ride.roam == nil { TrafficControls(game: game) }
                    #if os(macOS)
                    GraphicsPicker(game: game)
                    Toggle("Start over my desktop", isOn: $game.startOnDesktop).toggleStyle(.switch)
                        .help("Show ride data over your desktop. Use the bike in the menu bar for controls.")
                    #endif
                    RideAlertButton(alerts: game.alerts, compact: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let track = game.world.track {
                    EarthSettings(game: game, online: game.online, track: track).frame(width: 420)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        WorldBanner(world: game.world, title: game.world.name,
                                    detail: "\(game.world.distanceLabel) per lap  ·  \(game.world.ascent) m ascent", height: 145)
                        if game.mode == .free, let lap = game.library.ghost(for: game.world) {
                            Toggle("Race my best lap  ·  " + durationText(Int(lap.time.rounded())), isOn: Binding(
                                get: { game.library.rider.showGhost ?? false },
                                set: { enabled in
                                    var rider = game.library.rider
                                    rider.showGhost = enabled
                                    game.saveRider(rider)
                                }
                            )).toggleStyle(.switch)
                                .help("Replay your best solo lap alongside you. This never changes resistance.")
                        }
                    }.frame(width: 380)
                }
            }
        }.font(.system(size: 14))
    }

    private var freeRideControl: some View {
        VStack(spacing: 7) {
            Picker("Free ride control", selection: $game.startFreeERG) {
                Text("Shift gears").tag(false)
                Text("Hold watts · ERG").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if game.startFreeERG {
                HStack(spacing: 8) {
                    Text("\(game.freeERGStartWatts) W").digits(17).foregroundStyle(Paint.mint)
                    Text("\(Int((100 * Double(game.freeERGStartWatts) / Double(game.library.rider.ftp)).rounded()))% FTP")
                        .digits(12).foregroundStyle(Paint.dim)
                    Slider(value: Binding(
                        get: { Double(game.freeERGStartWatts) },
                        set: { game.freeERGStartWatts = Int($0.rounded()) }
                    ), in: 30...800, step: 5)
                        .tint(Paint.mint).accessibilityLabel("Starting ERG watts")
                        .accessibilityValue("\(game.freeERGStartWatts) watts")
                    Stepper("Target watts", value: $game.freeERGStartWatts, in: Ride.freeERGRange, step: 5)
                        .labelsHidden().fixedSize()
                }
            }
        }.help("Shift gears yourself or use ERG to hold a target power. Use − and + to adjust while riding.")
    }
}

import SwiftUI

private extension Mode {
    var setupHelp: String {
        switch self {
        case .free: "Shift through virtual gears or set a steady power target."
        case .workout: "Follow timed intervals. ERG adjusts trainer resistance to hold each power target."
        case .ramp: "Estimate FTP with progressively harder steps."
        case .twenty: "Estimate FTP from a self-paced 20-minute effort after a warm-up."
        }
    }
}

struct SetupPanel: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    @State private var editingFTP = false
    @State private var guide = false
    @State private var rideOptions = false

    var body: some View {
        Group {
            if guide && game.panel == .setup && game.preview {
                FirstRideGuide(game: game, devices: devices, online: game.online) {
                    guide = false
                }
            } else {
                menu
            }
        }
        .onAppear {
            if !game.previewOnly && FirstRidePlan.shouldOffer(in: game) { guide = true }
        }
        .onChange(of: game.panel) { _, panel in
            if panel != .setup { guide = false }
        }
    }

    private var menu: some View {
        VStack(spacing: 18) {
            HStack(spacing: 6) {
                Brand().fixedSize()
                let kit = game.library.rider.kit ?? .standard
                Button { game.openCareer(.garage, showBikes: true) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bicycle").foregroundStyle(Paint.mint)
                        Text(kit.bikeName).lineLimit(1).minimumScaleFactor(0.77).frame(maxWidth: 106, alignment: .leading)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Paint.dim)
                    }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10)
                    .frame(height: 32).tile(false)
                }.buttonStyle(.plain).accessibilityLabel("Garage").help("Choose bike  ·  B").padding(.leading, 4)
                OnlineButton(game: game, online: game.online).fixedSize()
                Spacer(minLength: 0)
                Button { game.openCareer() } label: {
                    HStack(spacing: 6) {
                        RankShield(level: game.progress.level, size: 31)
                        Text("Career").font(.system(size: 14, weight: .bold)).foregroundStyle(Paint.gold)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.gold)
                    }
                }.buttonStyle(.plain).help("Career  ·  P").fixedSize()
                Text(game.library.rider.name).font(.system(size: 14, weight: .bold)).lineLimit(1).frame(maxWidth: 82, alignment:.trailing)
                Button { editingFTP = true } label: {
                    HStack(spacing: 5) {
                        Text("\(game.library.rider.ftp) W FTP").digits(13)
                        Image(systemName: "pencil").font(.caption.bold())
                    }.foregroundStyle(Paint.mint).padding(.horizontal, 9).frame(height: 32).tile()
                }.fixedSize().buttonStyle(.plain)
                    .disabled(game.panel == .riders)
                    .help("Set functional threshold power (FTP) and view your power zones")
                    .popover(isPresented: $editingFTP, arrowEdge: .bottom) {
                        FTPEntry(game: game).id(game.library.active).preferredColorScheme(.dark)
                    }
                if !game.preview || game.allowsDemoRides || game.panel != .setup {
                    let label = game.preview && !game.allowsDemoRides ? "Back to ride setup  ·  Esc" : "Close  ·  Esc"
                    IconButton(icon: "xmark", label: label, size: 32) { game.close() }.padding(.leading, 4)
                }
            }
            HStack(spacing: 6) {
                ForEach(Panel.setupTabs, id: \.self) { page in
                    Button {
                        game.panel = page
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: page.icon)
                            Text(page.rawValue)
                        }
                            .font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85)
                            .frame(minWidth: page == .setup ? 110 : nil, maxWidth: .infinity)
                            .frame(height: 39)
                            .foregroundStyle(game.panel == page ? .white : Paint.dim).tile(game.panel == page)
                            .overlay(alignment: .topTrailing) {
                                if page == .friends, game.panel != .friends {
                                    FriendsBadge(online: game.online).padding(5)
                                }
                            }
                    }.buttonStyle(.plain).help(page.setupHelp)
                        .accessibilityAddTraits(game.panel == page ? .isSelected : [])
                }
                let active = game.panel ?? .setup
                Menu {
                    ForEach(Panel.moreTabs, id: \.self) { page in
                        Button { game.panel = page } label: { Label(page.rawValue, systemImage: page.icon) }
                            .help(page.setupHelp)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(Panel.moreTabs.contains(active) ? active.rawValue : "More")
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.font(.system(size: 13, weight: .bold))
                        .frame(width: 124, height: 39).tile(Panel.moreTabs.contains(active))
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Ride history, coaching and speed settings")
                MenuHelp(title: active.rawValue, tips: active.tips)
            }
            Group {
                switch game.panel {
                case .friends: FriendsPane(game: game, online: game.online).id(game.library.active)
                case .online: OnlinePane(game: game, online: game.online)
                case .worlds: WorldPicker(game: game)
                case .realLife: RealLifePane(game:game)
                case .speed: SpeedSetup(game:game).id(game.library.active)
                case .devices: DevicesPane(game: game, devices: devices)
                case .workouts: Builder(game: game)
                case .riders: Profiles(game: game)
                case .history: History(game: game)
                case .coach: TrainerPane(coach: game.coach)
                default: SetupPane(game: game, devices: devices) { guide = true }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 12) {
                if !game.preview {
                    Button(game.usesControl ? "End & release  ·  Esc" : "Finish ride") { game.finish() }.buttonStyle(Press())
                    Spacer()
                    if game.panel == .setup && game.ride.roam == nil { TrafficControls(game:game) }
                    else { Text(game.panel == .coach ? "Applies when you resume." : "Setup changes apply to your next ride.").foregroundStyle(Paint.dim) }
                    Spacer()
                    Button("Back to ride") { game.close() }.buttonStyle(Press(accent: true))
                } else if game.panel != .setup {
                    #if os(macOS)
                    if game.allowsDemoRides { Text("Esc  ·  Back to demo").foregroundStyle(Paint.dim) }
                    #else
                    if game.allowsDemoRides { Button("Back to demo") { game.close() }.buttonStyle(Press()) }
                    #endif
                    Spacer()
                    Button("Ride setup") { game.panel = .setup }.buttonStyle(Press())
                } else {
                    if hasRideOptions {
                        Button { rideOptions = true } label: {
                            Label("Ride options", systemImage: "slider.horizontal.3")
                        }.buttonStyle(Press())
                            .help("Adjust the options available for this ride and power source.")
                            .popover(isPresented: $rideOptions) { options }
                    }
                    if game.startOnDesktop { Label("Desktop", systemImage: "macwindow").foregroundStyle(Paint.mint) }
                    if game.ride.roam == nil && game.trafficEnabled {
                        Label("Traffic on", systemImage: "car.fill").foregroundStyle(Paint.mint)
                    }
                    Spacer()
                    if game.ride.roam?.ready != false && !game.trafficEnabled {
                        FriendSharing(online: game.online, world: game.world)
                    }
                    if let roam = game.ride.roam, !roam.ready {
                        RoamLoadStatus(scenery: game.scenery, status: roam.status)
                        Button("Change start") { game.open(.realLife) }.buttonStyle(Press())
                    } else {
                        Button {
                            if game.canStart { game.start() } else { game.open(.devices) }
                        } label: {
                            Label(game.canStart ? startTitle : "Pair trainer", systemImage: game.canStart ? "play.fill" : "antenna.radiowaves.left.and.right")
                        }.buttonStyle(Press(accent: true))
                    }
                }
            }
        }.padding(24).frame(width: 828, height: 610).glass(25)
    }

    private var showsGearRange: Bool {
        game.source == .bluetooth && ((game.mode == .free && !game.startFreeERG) || game.mode == .twenty)
    }

    private var hasRideOptions: Bool {
        #if os(macOS)
        true
        #else
        game.ride.roam == nil || showsGearRange
        #endif
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Ride options").font(.headline)
                Spacer()
                Button("Done") { rideOptions = false }.buttonStyle(Press(small: true))
            }
            #if os(macOS)
            Toggle("Start over my desktop", isOn: $game.startOnDesktop).toggleStyle(.switch)
                .help("Show ride data over your desktop. Use the bike in the menu bar for controls.")
            #endif
            if game.ride.roam == nil { TrafficControls(game: game) }
            if showsGearRange {
                Picker("Gear range", selection: $game.strength) {
                    Text("Light").tag(0.65)
                    Text("Standard").tag(1.0)
                    Text("Strong").tag(1.25)
                }.pickerStyle(.segmented)
                Text("Changes how the gears feel. Your measured power still determines speed.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.system(size: 14)).padding(18).frame(width: 380).preferredColorScheme(.dark)
    }

    var startTitle: String {
        switch game.source {
        case .bluetooth:
            if game.mode == .free {
                return game.startFreeERG ? "Start ERG · \(game.freeERGStartWatts) W" : "Start free ride"
            }
            return game.mode.isTest ? "Start FTP test" : "Start with ERG"
        case .demo: return "Start demo"
        }
    }
}

private struct SetupPane: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    let showGuide: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("ROUTE").captionStyle()
                    if game.mode != .free {
                        Text(game.world.name).lineLimit(1).fontWeight(.semibold)
                    }
                    Spacer()
                    Button { game.open(.worlds) } label: {
                        Label("Worlds", systemImage: "globe.americas.fill")
                    }.buttonStyle(Press(small: true)).disabled(!game.preview)
                        .help("Choose a looping course with automatic steering.")
                    Button { game.open(.realLife) } label: {
                        Label("Real Life", systemImage: "map.fill")
                    }.buttonStyle(Press(small: true)).disabled(!game.preview)
                        .help("Ride a mapped route, import a GPX or steer in free roam.")
                }
                HStack(spacing: 6) {
                    ForEach([Mode.free, .workout], id: \.self) { mode in
                        Button {
                            game.mode = mode
                        } label: {
                            Text(mode.rawValue).font(.system(size: 13, weight: .bold))
                                .frame(maxWidth: .infinity).frame(height: 43).tile(mode == game.mode)
                        }.buttonStyle(.plain).help(mode.setupHelp)
                            .accessibilityAddTraits(game.mode == mode ? .isSelected : [])
                    }
                    Menu {
                        ForEach([Mode.ramp, .twenty], id: \.self) { mode in
                            Button(mode.rawValue) { game.mode = mode }.help(mode.setupHelp)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(game.mode.isTest ? game.mode.rawValue : "FTP tests")
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }.font(.system(size: 13, weight: .bold))
                            .frame(maxWidth: .infinity).frame(height: 43).tile(game.mode.isTest)
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        .help("Estimate functional threshold power with a ramp or 20 minute test.")
                }
                if game.mode == .free, let track = game.world.track {
                    EarthSettings(game:game,online:game.online,track:track)
                } else if game.mode == .free {
                    VStack(alignment: .leading, spacing: 12) {
                        WorldBanner(world: game.world, title: game.world.name,
                                    detail: "\(game.world.distanceLabel) per lap  ·  \(game.world.ascent) m ascent", height: 110)
                        ProfileGraph(distance: 0, world: game.world).frame(height: 60)
                        HStack {
                            if let lap = game.library.ghost(for: game.world) {
                                Toggle("Race my best lap  ·  " + durationText(Int(lap.time.rounded())), isOn: Binding(
                                    get: { game.library.rider.showGhost ?? false },
                                    set: { enabled in
                                        var rider = game.library.rider
                                        rider.showGhost = enabled
                                        game.saveRider(rider)
                                    }
                                )).toggleStyle(.switch)
                                    .help("Replay your best solo lap alongside you. This never changes resistance.")
                            } else {
                                Text("Ride at your own pace. Finish anytime.").foregroundStyle(Paint.dim)
                            }
                            Spacer()
                            if game.preview {
                                Button("First ride", action: showGuide).buttonStyle(Press(small: true))
                                    .help("Walk through pairing, route selection and starting a free ride.")
                            }
                        }
                    }.padding(12).tile()
                } else if game.mode == .workout {
                    workoutChooser
                } else {
                    test
                }
            }.frame(width: 452)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing:5) {
                    Text("POWER SOURCE").captionStyle()
                    Spacer(minLength:0)
                    BikeSoundButton(audio:game.bikeAudio,compact:true)
                        .help("Adjust freehub, drivetrain, tyre and wind sounds.")
                }
                if game.allowsDemoRides {
                    input(.demo, "play.circle.fill", "Simulated power and heart rate.")
                }
                input(.bluetooth, "antenna.radiowaves.left.and.right", devices.trainerName ?? "Pair your trainer and sensors.")
                if game.mode == .free && game.preview {
                    freeRideControl
                } else if !game.preview && game.ride.mode == .free {
                    Text(game.ride.target.map { "ERG · \($0) W" } ?? "Free shifting")
                        .digits(15).foregroundStyle(Paint.mint)
                    Text("Resume to switch control.").foregroundStyle(Paint.dim)
                }
                if game.world.track?.isRoaming == false && game.mode != .free {
                    Text("GPX · Ends at route finish or plan end.").font(.system(size:12,weight:.medium)).foregroundStyle(Paint.mint)
                }
                switch game.source {
                case .bluetooth:
                    if game.mode != .free {
                        Text(game.mode == .twenty ? "ERG PREP  ·  SELF-PACED TEST" : "ERG  ·  AUTOMATIC POWER")
                            .captionStyle(Paint.mint).padding(.top, 5)
                    }
                    Text("Close other trainer apps. Spin above 45 rpm to start. Use End & release to stop.")
                        .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                case .demo:
                    Text("Simulated rides won’t save to history or change your FTP.")
                        .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true).lineSpacing(3).padding(.top, 6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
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

    func input(_ source: RideInput, _ icon: String, _ detail: String) -> some View {
        Button {
            if game.source == source && source == .bluetooth { game.open(.devices) }
            else { game.source = source }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).foregroundStyle(game.source == source ? Paint.orange : Paint.dim)
                    .font(.system(size: 18, weight: .bold)).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.rawValue).font(.system(size: 15, weight: .bold))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Paint.dim).lineLimit(1)
                }
                Spacer()
                if game.source == source {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.orange)
                }
            }.padding(.horizontal, 12).frame(height: 62).tile(game.source == source)
        }.buttonStyle(.plain)
            .help(source == .demo ? "Simulate power at the pedals without recording a ride." :
                  "Use trainer power. Select again to manage Bluetooth devices.")
            .accessibilityAddTraits(game.source == source ? .isSelected : [])
    }

    var workoutChooser: some View {
        VStack(spacing: 10) {
            HStack {
                Text("INTERVALS  ·  FTP \(game.library.rider.ftp) W").captionStyle()
                Spacer()
                Button("New workout") { game.panel = .workouts }.buttonStyle(Press(small: true))
            }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(game.trainingPlans) { plan in
                        Button { game.selected = plan } label: {
                            HStack {
                                BlockGraph(blocks: plan.blocks, ftp: game.library.rider.ftp).frame(width: 94, height: 33)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plan.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                    Text(plan.targetSummary(ftp: game.library.rider.ftp))
                                        .font(.system(size: 12, weight: .medium)).lineLimit(1)
                                        .foregroundStyle(Paint.dim)
                                }
                                Spacer()
                                Text(durationText(plan.duration)).digits(14).foregroundStyle(Paint.dim)
                            }.padding(.horizontal, 12).frame(height: 56).tile(game.selected.id == plan.id)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    var test: some View {
        let ramp = game.mode == .ramp
        let protocolChoice = game.rampProtocol
        let plan = game.mode.plan(game.selected, ramp: protocolChoice)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(ramp ? "FTP ramp" : "20 minute test").font(.system(size: 20, weight: .bold))
                Spacer()
                if ramp {
                    Picker("Protocol", selection: $game.rampProtocol) {
                        ForEach(RampProtocol.allCases, id: \.self) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 188)
                } else { Text("45 min").foregroundStyle(Paint.mint) }
            }
            if ramp {
                Text("5 min at \(protocolChoice.warmup) W   →   \(protocolChoice.start) W   →   +\(protocolChoice.increment) W each minute")
                    .digits(14).foregroundStyle(Paint.mint)
            }
            BlockGraph(blocks: plan, ftp: game.library.rider.ftp).frame(height: 50)
            Text(ramp ? "Keep a steady cadence. Finish with F or the flag when you can’t hold the target. FTP is 75% of your best 60 seconds after warm-up." :
                   "After 20 minutes of preparation, ride a steady 20 minute effort using the gears. FTP is estimated at 95% of your average for that effort.")
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("Use Bluetooth for a result. Pausing or losing power during the measured effort invalidates the test.")
                .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(16).tile()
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

private struct RoamLoadStatus: View {
    @ObservedObject var scenery: RealScenery
    let status: String

    var body: some View {
        let waiting = scenery.snapshot == nil && scenery.status != "GPX only"
        Label(waiting ? scenery.status : status, systemImage: "map")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.gold).lineLimit(2)
    }
}

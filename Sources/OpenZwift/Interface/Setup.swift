import SwiftUI

struct SetupPanel: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 6) {
                Brand().fixedSize()
                let kit = game.library.rider.kit ?? .standard
                Button { game.openCareer(.garage, showBikes: true) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bicycle").foregroundStyle(RiderKit.color(kit.paintRGB))
                        Text(kit.model.name).lineLimit(1).minimumScaleFactor(0.77).frame(maxWidth: 106, alignment: .leading)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Paint.dim)
                    }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10)
                    .frame(height: 32).tile(false)
                }.buttonStyle(.plain).help("Choose bike  ·  B").padding(.leading, 4)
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
                Text("\(game.library.rider.ftp) W FTP").font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.dim).fixedSize()
                IconButton(icon: "xmark", label: "Close  ·  Esc", size: 32) { game.close() }.padding(.leading, 4)
            }
            HStack(spacing: 6) {
                ForEach(Panel.allCases.filter { ![.career,.worlds,.online,.realLife,.speed].contains($0) }, id: \.self) { page in
                    Button {
                        game.panel = page
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: page.icon)
                            Text(page.rawValue)
                        }
                            .font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity).frame(height: 39)
                            .foregroundStyle(game.panel == page ? .white : Paint.dim).tile(game.panel == page)
                            .overlay(alignment: .topTrailing) {
                                if page == .friends, game.panel != .friends {
                                    FriendsBadge(online: game.online).padding(5)
                                }
                            }
                    }.buttonStyle(.plain)
                }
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
                default: SetupPane(game: game, devices: devices)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 12) {
                if !game.preview {
                    Button(game.usesControl ? "End & release  ·  Esc" : "Finish ride") { game.finish() }.buttonStyle(Press())
                    Spacer()
                    if game.panel == .setup { TrafficControls(game:game) }
                    else { Text(game.panel == .coach ? "Applies when you resume." : "Setup changes apply to your next ride.").foregroundStyle(Paint.dim) }
                    Spacer()
                    Button("Back to ride") { game.close() }.buttonStyle(Press(accent: true))
                } else if game.panel != .setup {
                    Text("Esc  ·  Back to demo").foregroundStyle(Paint.dim)
                    Spacer()
                    Button("Ride setup") { game.panel = .setup }.buttonStyle(Press())
                } else {
                    Toggle("Desktop HUD", isOn: $game.startOnDesktop).toggleStyle(.switch)
                        .help("Start directly over your desktop. Use the bike in the menu bar for controls.")
                    Divider().frame(height:22)
                    TrafficControls(game:game)
                    Spacer()
                    Button {
                        if game.canStart { game.start() } else { game.open(.devices) }
                    } label: {
                        Label(game.canStart ? startTitle : "Pair devices", systemImage: game.canStart ? "play.fill" : "antenna.radiowaves.left.and.right")
                    }.buttonStyle(Press(accent: true))
                }
            }
        }.padding(24).frame(width: 828, height: 610).glass(25)
    }

    var startTitle: String {
        switch game.source {
        case .bluetooth: return game.mode == .free ? "Start free shifting" : "Start with ERG"
        case .demo: return "Start demo"
        }
    }
}

private struct SetupPane: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("RIDE MODE").captionStyle()
                    Spacer()
                    Button { game.open(.realLife) } label: {
                        Label("Real Life",systemImage:"map.fill").font(.system(size:13,weight:.bold))
                            .foregroundStyle(Paint.mint).padding(.horizontal,9).frame(height:30).tile(game.world.track != nil)
                    }.buttonStyle(.plain).disabled(!game.preview).help("Import a GPX route  ·  I")
                    Button { game.open(.worlds) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe.americas.fill").foregroundStyle(RiderKit.color(game.world.accent))
                            Text(game.world.track == nil ? "\(game.world.name)  ·  \(game.world.distanceLabel)  /  \(game.world.ascent) m" : "Worlds").lineLimit(1).minimumScaleFactor(0.84)
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }.font(.system(size: 13, weight: .semibold)).padding(.horizontal,10).frame(height:30).tile()
                    }.buttonStyle(.plain).disabled(!game.preview).help("Choose from eight worlds  ·  R")
                }
                HStack(spacing: 6) {
                    ForEach(Mode.allCases, id: \.self) { mode in
                        Button {
                            game.mode = mode
                        } label: {
                            Text(mode.rawValue).font(.system(size: 13, weight: .bold))
                                .frame(maxWidth: .infinity).frame(height: 43).tile(mode == game.mode)
                        }.buttonStyle(.plain)
                    }
                }
                if game.mode == .free, let track = game.world.track {
                    EarthSettings(game:game,online:game.online,track:track)
                } else if game.mode == .free {
                    VStack(alignment: .leading, spacing: 13) {
                        HStack {
                            Text(game.world.name).font(.system(size: 24, weight: .heavy, design: .rounded))
                            Spacer()
                            Button("Worlds") { game.open(.worlds) }.buttonStyle(Press(small:true)).disabled(!game.preview)
                        }
                        ProfileGraph(distance: 0, world:game.world).frame(height: 74)
                        Text("Sprint from 250 to 450 m each lap for the green jersey. Shift with Click or ↑ / ↓. In Demo, W and S change your effort.")
                            .foregroundStyle(Paint.dim).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        Divider()
                        HStack(spacing: 8) {
                            Image(systemName: "person.2.fill").foregroundStyle(.cyan)
                            Text("Lap ghost").fontWeight(.bold)
                            Spacer()
                            if let lap = game.library.ghost(for: game.world) {
                                Text("Free ride best  ·  " + durationText(Int(lap.time.rounded())))
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.dim)
                                Toggle("Show lap ghost", isOn: Binding(
                                    get: { game.library.rider.showGhost ?? false },
                                    set: { enabled in
                                        var rider = game.library.rider
                                        rider.showGhost = enabled
                                        game.saveRider(rider)
                                    }
                                )).toggleStyle(.switch).labelsHidden()
                            } else {
                                Text("Save a \(Int(game.world.length / 1000)) km solo lap in Free ride.")
                                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.dim)
                            }
                        }.frame(height: 23)
                            .help("Replay your best saved free ride lap alongside you. The ghost never changes resistance.")
                    }.padding(18).tile()
                } else if game.mode == .workout {
                    workoutChooser
                } else {
                    test
                }
            }.frame(width: 452)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing:5) {
                    Text("RIDE INPUT").captionStyle()
                    Spacer(minLength:0)
                    BikeSoundButton(audio:game.bikeAudio,compact:true)
                    Button { game.panel = .speed } label: {
                        Label("Speed model", systemImage:"speedometer")
                            .font(.system(size:13,weight:.bold)).foregroundStyle(Paint.mint)
                            .padding(.horizontal,7).frame(height:30).tile()
                    }.buttonStyle(.plain).help("Road surface, power meter, drag and rolling resistance")
                }
                input(.demo, "play.circle.fill", "Simulated power and heart rate.")
                input(.bluetooth, "antenna.radiowaves.left.and.right", devices.trainerName ?? "Pair your trainer and sensors.")
                if game.world.track != nil && game.mode != .free {
                    Text("GPX · Ends at route finish or plan end.").font(.system(size:12,weight:.medium)).foregroundStyle(Paint.mint)
                }
                switch game.source {
                case .bluetooth:
                    Text(game.mode == .free ? "FREE SHIFTING  ·  24 GEARS" : "ERG  ·  AUTOMATIC POWER")
                        .captionStyle(Paint.mint).padding(.top, 5)
                    Text("Close other trainer apps first. Spin gently above 45 rpm to start. Press Esc at any time to end and release.")
                        .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                    if game.mode == .free || game.mode == .twenty {
                        Picker("Gear range", selection: $game.strength) {
                            Text("Light").tag(0.65)
                            Text("Standard").tag(1.0)
                            Text("Strong").tag(1.25)
                        }.frame(width: 230)
                    }
                    Button("Manage devices") { game.open(.devices) }.buttonStyle(Press(small: true))
                case .demo:
                    Text("Try the course or preview any workout. Demo rides stay out of your history and cannot change your FTP.")
                        .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true).lineSpacing(3).padding(.top, 6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 14))
    }

    func input(_ source: RideInput, _ icon: String, _ detail: String) -> some View {
        Button {
            game.source = source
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
    }

    var workoutChooser: some View {
        VStack(spacing: 10) {
            HStack {
                Text("INTERVALS").captionStyle()
                Spacer()
                Button("New workout") { game.panel = .workouts }.buttonStyle(Press(small: true))
            }
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(game.trainingPlans) { plan in
                        Button { game.selected = plan } label: {
                            HStack {
                                BlockGraph(blocks: plan.blocks, ftp: game.library.rider.ftp).frame(width: 94, height: 33)
                                Text(plan.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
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
        let plan = game.mode.plan(game.selected)
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(ramp ? "Ramp test" : "20 minute test").font(.system(size: 20, weight: .bold))
                Spacer()
                Text(ramp ? "Up to 31 min" : "45 min").foregroundStyle(Paint.mint)
            }
            BlockGraph(blocks: plan, ftp: game.library.rider.ftp).frame(height: 65)
            Text(ramp ? "After 5 minutes, power steps up every minute. Finish with the flag when you’re done. FTP is estimated at 75% of your best full ramp minute." :
                   "After 20 minutes of preparation, ride a steady 20 minute effort using the gears. FTP is estimated at 95% of your average for that effort.")
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("Requires uninterrupted Bluetooth power for a result. Pausing the measured effort invalidates the test.")
                .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(16).tile()
    }
}

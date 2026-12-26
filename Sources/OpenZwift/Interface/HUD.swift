import SwiftUI

struct RideOverlay: View {
    @ObservedObject var game: Game
    var body: some View {
        GeometryReader { proxy in
            let s = min(1.3, min(proxy.size.width / 1170, proxy.size.height / 715))
            ZStack {
                if game.desktopActive { Color.clear }
                else if game.panel != nil || game.result != nil {
                    Paint.ink.opacity(0.46)
                    if game.panel == .welcome {
                        WelcomePanel(game: game, online: game.online)
                    } else if game.panel == .career && game.careerTab == .garage {
                        Garage(game: game, showBikes: game.showBikes)
                            .id(game.library.active)
                            .frame(width:min(1220,proxy.size.width-32),height:min(774,proxy.size.height-28))
                    } else if game.panel == .career { CareerPanel(game: game) }
                    else if let result = game.result { FinishView(game: game, result: result) }
                    else { SetupPanel(game: game, devices: game.devices) }
                } else {
                    if let field = game.visiblePrecipitation {
                        RidePrecipitation(field:field)
                            .frame(width:proxy.size.width,height:proxy.size.height)
                    }
                    HUD(game: game)
                        .frame(width: proxy.size.width / s, height: proxy.size.height / s)
                        .scaleEffect(s)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                if !game.desktopActive, let feedback = game.feedback {
                    Text(feedback).font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 11).glass(22)
                        .offset(y: game.active && !game.minimal && !game.preview
                                ? proxy.size.height / 2 - 224 * s : proxy.size.height * 0.32)
                        .allowsHitTesting(false)
                }
                if !game.desktopActive, let issue = game.problem {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text(issue).font(.system(size: 14, weight: .medium))
                        IconButton(icon: "xmark", label: "Dismiss", size: 29) { game.problem = nil }
                    }.padding(12).glass(14).frame(maxWidth: 540)
                        .offset(y: -proxy.size.height * 0.25)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }.foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        .sheet(item: $game.exportRide) { StravaPane(ride: $0, login: game.strava) }
    }
}

/// Only an actual interaction extends the deadline. Sensor updates and the
/// ride clock can redraw the HUD many times between pointer events.
@MainActor @Observable
final class RideControlsIdle {
    private(set) var hidden = false
    @ObservationIgnored private var deadline = ContinuousClock.now
    @ObservationIgnored private var pointer: CGPoint?

    func wake(at now: ContinuousClock.Instant = .now) {
        deadline = now + .seconds(5)
        hidden = false
    }

    func moved(to location: CGPoint?) {
        guard pointer != location else { return }
        pointer = location
        if location != nil { wake() }
    }

    func hideIfDue(at now: ContinuousClock.Instant) {
        if now >= deadline { hidden = true }
    }

    func waitForIdle() async {
        wake()
        while !Task.isCancelled && !hidden {
            do { try await Task.sleep(until:deadline,clock:.continuous) }
            catch { return }
            if !Task.isCancelled { hideIfDue(at:.now) }
        }
    }
}

// Only the riding instruments let scenery through. Keep modal panels, alerts
// and menus on their usual solid surfaces.
private struct RidePanel: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        content.background(
            shape.fill(LinearGradient(colors: [Paint.ink.opacity(opaque ? 1 : 0.72),
                                               Color.black.opacity(opaque ? 1 : 0.55)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(.white.opacity(0.23)))
                .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
        )
    }
}

extension View {
    func ridePanel() -> some View { modifier(RidePanel()) }
}

private struct HUD: View {
    @ObservedObject var game: Game
    @State private var idle = RideControlsIdle()
    @State private var soundOpen = false
    @State private var desktopOpen = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canHide: Bool {
        #if os(iOS)
        // Steering, braking and push-to-talk use sustained touch.
        if game.canSteer || game.canTalk { return false }
        #endif
        return game.active && !game.preview && !game.minimal && !game.expandedMap &&
            !voiceOver && !soundOpen && !desktopOpen
    }

    private var hideControls: Bool { canHide && idle.hidden }

    var ride: Ride { game.ride }
    var body: some View {
        ZStack {
            if !game.minimal {
                if game.online.riding {
                    RiderTags(game: game, voice: game.online.voice)
                }
                VStack(spacing: 8) {
                    instruments
                    if graphVisible {
                        RideHistoryGraph(ride: ride, settings: game.hudSettings, compact: false)
                            .equatable().ridePanel()
                    }
                }
                .padding(.horizontal,16).padding(.top,16)
                .padding(.bottom,ride.world.track == nil ? 16 : 23)
            } else {
                VStack {
                    Spacer()
                    VoiceStatus(voice: game.online.voice, available: true, compact: true)
                    Button { game.minimal = false } label: {
                        Label("Show HUD", systemImage: "eye").padding(11).glass(12)
                    }.buttonStyle(.plain)
                }.padding(22)
            }
            if let track = ride.world.track, game.expandedMap {
                RideAtlas(game:game,online:game.online,scenery:game.scenery,track:track)
            } else if ride.world.track != nil && !game.minimal {
                EarthCredits().padding(.horizontal,8).padding(.vertical,2).background(Paint.ink.opacity(0.86),in:Capsule())
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom).padding(.bottom,3)
            }
            if game.minimal || game.expandedMap {
                rideActions.padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if game.paused {
                VStack(spacing: 14) {
                    Text("Ride paused").font(.system(size: 27, weight: .heavy, design: .rounded))
                    if ride.testInterrupted {
                        Text("FTP test interrupted. You can resume riding without a result.")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Paint.gold)
                    }
                    HStack {
                        Button("Ride menu") { game.open(.setup) }.buttonStyle(Press())
                        Button("Resume") { game.pause() }.buttonStyle(Press(accent: true))
                    }
                }.padding(24).glass(22)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): idle.moved(to:point)
            case .ended: idle.moved(to:nil)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { idle.wake() })
        .onChange(of:canHide) { _, _ in idle.wake() }
        .task(id:canHide && !idle.hidden) {
            if canHide && !idle.hidden { await idle.waitForIdle() }
        }
    }

    private var graphVisible: Bool {
        game.hudSettings.showGraph && !game.preview && !game.expandedMap
    }

    private var instruments: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                PowerPanel(ride: ride, history: graphVisible || game.preview ? nil : game.hudSettings)
                if let track = ride.world.track {
                    EarthHUD(game: game, scenery: game.scenery, conditions: game.conditions,
                             online: game.online, track: track)
                } else if !game.preview { SprintHUD(game: game) }
                if ride.assistance == .draft { DraftHUD(ride: ride) }
                Spacer(minLength: 0)
                GearPanel(game: game)
            }
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                RideStats(ride: ride, settings: game.hudSettings, graphAvailable: !game.preview)
                if ride.current != nil {
                    Rectangle().fill(Paint.line).frame(height: 1)
                    WorkoutPanel(game: game)
                    WorkoutCueCard(game: game, alerts: game.alerts)
                } else if let stats = ride.workoutStats {
                    Rectangle().fill(Paint.line).frame(height: 1)
                    CompletedWorkoutPanel(stats: stats)
                }
            }.frame(width: 586).ridePanel()
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                // Allow the multiplayer list to scroll on short windows.
                // Alerts, trainer release and the page arrows stay reachable.
                ViewThatFits(in: .vertical) {
                    routeCards.fixedSize(horizontal: false, vertical: true)
                    ScrollView { routeCards }
                }
                Spacer(minLength: 0)
                if !game.expandedMap { rideActions }
                RideComputer(game: game)
            }.frame(width: 262)
        }
        // Keep the controls in the gap between the two bottom cards.
        // The optional voice coach can expand above them without covering the map.
        .overlay(alignment:.bottom) {
            VStack(spacing: 9) {
                if game.active { TrainerHUD(coach: game.coach) }
                controls
                    .opacity(hideControls ? 0 : 1)
                    .allowsHitTesting(!hideControls)
                    .accessibilityHidden(hideControls)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2), value:hideControls)
            }.padding(.horizontal,270)
        }
    }

    private var routeCards: some View {
        VStack(spacing: 8) {
            if let roam = ride.roam {
                RoamSteeringHUD(game: game, roam: roam)
            } else {
                ElevationCard(ride: ride, ghost: game.ghost)
            }
            if !game.preview && game.online.enabled {
                OnlineHUD(game:game, online:game.online)
            }
            if let previous = ride.previousLap, ride.lapElapsed < 7 {
                HStack {
                    Image(systemName: "flag.checkered").foregroundStyle(Paint.mint)
                    Text("Lap \(ride.lap) complete").fontWeight(.bold)
                    Spacer()
                    Text(ride.world == .glenmore ? String(format: "%.2f s", previous)
                         : durationText(Int(previous.rounded()))).digits(16)
                }.padding(13).frame(width: 262).ridePanel()
            } else if let milestone = game.milestones.current, ride.source == .bluetooth {
                HStack(spacing: 10) {
                    Medal(badge: milestone, size: 37)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(milestone.period == "Lifetime" ? "BADGE REACHED" : "MISSION REACHED").captionStyle(Paint.gold)
                        Text(milestone.name).fontWeight(.semibold)
                    }
                    Spacer(minLength: 0)
                }.padding(13).frame(width: 262).ridePanel()
            }
            if ride.source == .bluetooth, let goal = game.progress.tracked(for: game.library.rider, ride: ride) {
                MissionHUD(goal: goal)
            }
        }
    }

    private var rideActions: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if game.active, !game.preview, !game.expandedMap, game.trafficEnabled {
                if let pass = ride.traffic.pass, pass.canReport || pass.showReceipt {
                    TrafficPrompt(game: game, pass: pass)
                }
                if let item = ride.traffic.parked, item.canAct || item.armed {
                    RoadsidePrompt(game: game, item: item)
                }
            }
            if game.usesControl {
                Button { game.finish() } label: {
                    Label("End & release  ·  Esc", systemImage: "stop.fill")
                }.buttonStyle(Press(accent: true))
            }
        }.fixedSize().frame(width: 262, alignment: .trailing)
    }

    // When the graph raises the toolbar, leave a gap for the rider.
    @ViewBuilder private var controls: some View {
        if graphVisible {
            HStack(spacing: 0) {
                rideControls.padding(6).ridePanel()
                Spacer(minLength: 0)
                sessionControls.padding(6).ridePanel()
            }
        } else {
            HStack(spacing: 6) {
                rideControls
                sessionControls
            }.padding(6).ridePanel()
        }
    }

    private var rideControls: some View {
        HStack(spacing: 6) {
            Button { game.open(.setup) } label: {
                #if os(iOS)
                if graphVisible {
                    Label("Ride menu", systemImage: "square.grid.2x2.fill").labelStyle(.iconOnly)
                } else {
                    Label("Ride menu", systemImage: "square.grid.2x2.fill")
                }
                #else
                Label("Ride menu", systemImage: "square.grid.2x2.fill")
                #endif
            }.buttonStyle(Press(accent: true)).help("Ride menu  ·  M")
            IconButton(icon: "antenna.radiowaves.left.and.right", label: ride.roam == nil ? "Devices  ·  D" : "Devices  ·  ⇧D") {
                game.open(.devices)
            }
            #if os(macOS)
            DesktopLauncher(game: game) { desktopOpen = $0 }
            #else
            TouchControls(game: game, voice: game.online.voice)
            #endif
        }
    }

    private var sessionControls: some View {
        HStack(spacing: 6) {
            #if os(iOS)
            if !game.canSteer {
                IconButton(icon: "eye.slash", label: "Hide HUD") { game.minimal = true }
            }
            #endif
            RideAlertButton(alerts:game.alerts) { soundOpen = $0 }
            IconButton(icon: "camera.fill", label: "Change camera  ·  C") { game.nextCamera() }
            IconButton(icon: game.paused ? "play.fill" : "pause.fill", label: "Pause or resume  ·  Space") { game.pause() }
            IconButton(icon: "flag.checkered", label: "Finish ride  ·  F") { game.finish() }
        }
    }
}

private struct PowerPanel: View {
    let ride: Ride
    let history: RideHUDSettings?
    var zone: Int { Paint.zone(Double(ride.drivingWatts) / Double(ride.rider.ftp)) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill").font(.system(size: 20)).foregroundStyle(Paint.orange)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(ride.drivingWatts)).digits(56).tracking(-2)
                    Text("W").digits(20).foregroundStyle(Paint.dim)
                }.minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 4) {
                        if ride.drivingWatts > ride.watts { Text("+10").digits(13).foregroundStyle(Paint.orange) }
                        Text("Z\(zone + 1)").digits(16)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .foregroundStyle(Paint.zones[zone])
                            .background(.black.opacity(0.32), in: Capsule())
                    }
                    Text(String(format: "%.1f W/kg", Double(ride.drivingWatts) / ride.rider.weight)).digits(14)
                }.fixedSize()
            }.lineLimit(1).frame(height: 52)
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Capsule().fill(Paint.zones[i].opacity(i <= zone ? 1 : 0.28)).frame(height: i == zone ? 7 : 5)
                }
            }.frame(height: 9)
            HStack(spacing: 0) {
                sensor("heart.fill", value: ride.heart, unit: "bpm", color: Paint.pink)
                Spacer()
                Rectangle().fill(Paint.line).frame(width: 1, height: 25)
                Spacer()
                sensor("metronome.fill", value: ride.rpm, unit: "rpm", color: Paint.mint)
            }
            if let history, history.compactGraph || history.showStats {
                Rectangle().fill(Paint.line).frame(height: 1).padding(.vertical, 2)
                if history.compactGraph {
                    RideHistoryGraph(ride: ride, settings: history, compact: true).equatable()
                } else {
                    RideTrends(ride: ride).equatable()
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 10).frame(width: 262).ridePanel()
    }
    func sensor(_ icon: String, value: Int?, unit: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 16, weight: .bold))
            Text(value.map(String.init) ?? "–").digits(23)
            Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
        }
    }
}

private struct DraftHUD: View {
    let ride: Ride
    var body: some View {
        VStack(spacing:8) {
            HStack {
                Label(ride.draftingCar ? "Car draft" : "Rider draft",systemImage:"wind")
                    .font(.system(size:14,weight:.bold)).foregroundStyle(Paint.mint)
                Spacer()
                Text("−\(ride.draftPercent)% drag").digits(15)
            }
            if ride.draftingCar, let pass = ride.traffic.pass, pass.leading {
                HStack {
                    Text(String(format:"Lead car  %.1f km/h",pass.leadSpeed*3.6))
                    Spacer()
                    Text("\(Int(ceil(TrafficPass.leadLength-pass.leadMeters))) m left")
                }.font(.system(size:13,weight:.medium)).monospacedDigit().foregroundStyle(Paint.dim)
            }
        }.padding(14).frame(width:262).ridePanel()
    }
}

private struct RideStats: View {
    let ride: Ride
    let settings: RideHUDSettings
    let graphAvailable: Bool
    @State private var showSpeed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { showSpeed.toggle() } label: {
                    stat(ride.assistance == .band ? "person.2.fill" : "speedometer",
                         ride.assistance == .band ? "Group speed" : "Speed",
                         String(format: "%.1f", ride.speed * 3.6), "km/h")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("See the live power and road speed breakdown")
                    .popover(isPresented: $showSpeed, arrowEdge: .bottom) { SpeedBreakdown(ride: ride) }
                line
                stat("point.topleft.down.to.point.bottomright.curvepath", "Distance",
                     String(format: "%.2f", ride.distance / 1000), "km")
                line
                stat("mountain.2.fill", "Climb", String(Int(ride.ascent)), "m")
                line
                stat("stopwatch.fill", "Time", durationText(Int(ride.elapsed)), "")
                if graphAvailable {
                    Button { settings.showGraph.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chart.bar.fill")
                            Text("Graph")
                        }
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 79, height: 33)
                        .foregroundStyle(settings.showGraph ? Paint.ink : Color.white)
                        .background(settings.showGraph ? Paint.mint : Color.white.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Ride history graph")
                        .accessibilityValue(settings.showGraph ? "Shown" : "Hidden")
                        .help("Toggle ride history  ·  ⇧G")
                        .padding(.trailing, 5)
                }
                Button { settings.showStats.toggle() } label: {
                    HStack(spacing: 5) {
                        Text("Stats")
                        Image(systemName: settings.showStats ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 73, height: 33)
                    .foregroundStyle(settings.showStats ? Paint.ink : Color.white)
                    .background(settings.showStats ? Paint.mint : Color.white.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 9))
                    .frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Additional ride stats")
                    .accessibilityValue(settings.showStats ? "Shown" : "Hidden")
                    .help("Toggle average power, work, calories and drag area")
            }.frame(height: 48)
            if settings.showStats {
                Rectangle().fill(Paint.line).frame(height: 1)
                HStack(spacing: 0) {
                    detail("Avg", "Average power", String(ride.meanPower), "W")
                    line
                    detail("Work", "Mechanical work", String(Int((ride.joules / 1000).rounded())), "kJ")
                    line
                    stat("flame.fill", "Estimated calories", String(ride.estimatedCalories), "kcal", size: 17)
                    line
                    detail("CdA 3s", "Effective drag area over the last three seconds, including drafting",
                           String(format: "%.3f", ride.cda3s), "m²")
                }.frame(height: 34)
            }
        }.padding(.horizontal, 8)
    }

    private var line: some View { Rectangle().fill(Paint.line).frame(width: 1, height: 20) }

    private func detail(_ name: String, _ title: String, _ value: String, _ unit: String) -> some View {
        stat(nil, title, value, unit, size: 17, name: name)
    }

    private func stat(_ icon: String?, _ title: String, _ value: String, _ unit: String,
                      size: Double = 21, name: String = "") -> some View {
        let suffix = Text(unit.isEmpty ? "" : " \(unit)").font(.system(size: 12, weight: .semibold)).foregroundColor(Paint.dim)
        return HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Paint.mint)
            } else {
                Text(name).digits(12).foregroundStyle(Paint.mint)
            }
            Text("\(value)\(suffix)").digits(size)
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value) \(unit)")
        .help(title)
    }
}

struct ProfileGraph: View {
    let distance: Double
    var world: RideWorld = .azure
    var marker = true

    var body: some View {
        Canvas { context, size in
            guard world.track?.isRoaming != true else { return }
            let w = size.width - 14, h = size.height
            let loc = (world.track == nil ? distance.truncatingRemainder(dividingBy: world.length) : min(world.length,distance)) / world.length
            let low = world.minElevation, range = world.maxElevation - low
            func point(_ f: Double) -> CGPoint {
                let fraction = range == 0 ? 0.5 : (world.elevation(at: f * world.length) - low) / max(1,range)
                return .init(x: 7 + w * f, y: h - 4 - fraction * (h - 8))
            }
            var line = Path()
            line.move(to: point(0))
            for i in 1...160 { line.addLine(to: point(Double(i) / 160)) }
            var area = line
            area.addLine(to: .init(x: w + 7, y: h))
            area.addLine(to: .init(x: 7, y: h))
            area.closeSubpath()
            let color = RiderKit.color(world.accent)
            context.fill(area, with: .linearGradient(.init(colors: [color.opacity(0.6), color.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: .init(x: 0, y: h)))
            context.stroke(line, with: .color(color), lineWidth: 2)
            guard marker else { return }
            let start = 7 + w * world.sprintStart/world.length
            let end = 7 + w * world.sprintEnd/world.length
            if world.track == nil { context.fill(Path(CGRect(x:start,y:0,width:max(2,end-start),height:h)),with:.color(.green.opacity(0.45))) }
            let p = point(loc)
            context.fill(Path(CGRect(x: p.x - 1, y: p.y, width: 2, height: h - p.y)), with: .color(.white.opacity(0.6)))
            let pin = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            context.fill(pin, with: .color(Paint.orange))
            context.stroke(pin, with: .color(.white), lineWidth: 2)
        }
    }
}

extension Ride {
    var courseProgressLabel: String {
        if let roam { return RoamCompass.label(roam.pose.bearing * 180 / .pi) }
        let remaining = world.length - lapDistance
        let left = remaining < 1000 ? "\(Int(ceil(remaining))) M" : String(format: "%.2f KM", remaining / 1000)
        if world.track != nil { return "\(left) TO GO" }
        if partialLap { return "LAP 1 IN \(left)" }
        return "LAP \(lap + 1)  /  \(world.distanceLabel.uppercased())"
    }
}

private struct ElevationCard: View {
    let ride: Ride
    let ghost: LapGhost?
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ride.world.name).font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(ride.world.track == nil && ride.world.circuit == nil ? 1 : 2).minimumScaleFactor(0.8)
                    Text(ride.courseProgressLabel).captionStyle()
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: ride.grade < 0 ? "arrow.down.right" : "arrow.up.right")
                        .font(.system(size: 14, weight: .bold))
                    Text(String(format: "%.1f%%", abs(ride.grade))).digits(19)
                }
                .foregroundStyle(ride.grade < 0 ? Paint.mint : .white)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(.white.opacity(0.095), in: RoundedRectangle(cornerRadius: 9))
            }
            if let circuit = ride.world.circuit, let map = WorldPicker.pictures[ride.world] {
                let p = circuit.line.sample(Float(ride.lapDistance)).p
                let marker = circuit.diagram.project(Double(p.x),Double(p.z))
                Image(nsImage:map).resizable().frame(width:200,height:90)
                    .overlay {
                        Circle().fill(Paint.orange).overlay(Circle().strokeBorder(.white,lineWidth:2))
                            .frame(width:12,height:12)
                            .position(x:marker.x/1.8,y:marker.y/1.8)
                    }
                    .accessibilityLabel("Circuit map, \(Int(ride.lapDistance)) metres into the lap")
                ProfileGraph(distance:ride.routeDistance,world:ride.world).frame(height:24)
                if let ring = circuit.ring {
                    HStack {
                        Text(ring.section(at:Int(ride.lapDistance)).name)
                            .font(.system(size:14,weight:.bold,design:.rounded))
                            .foregroundStyle(Paint.mint).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                        Text(String(format:"%.2f km",ride.lapDistance/1000))
                            .font(.caption.monospacedDigit())
                    }
                }
                Text(circuit.credit.replacingOccurrences(of:" · ©",with:"\n©"))
                    .font(.system(size:9)).foregroundStyle(Paint.dim)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.82)
            } else if ride.world == .glenmore {
                HStack {
                    Text("\(Int(ride.lapDistance)) m").digits(15)
                    Spacer()
                    Text(String(format: "%.2f s", ride.lapElapsed)).digits(17)
                }
                ProfileGraph(distance: ride.routeDistance, world: ride.world).frame(height: 24)
            } else {
                ProfileGraph(distance: ride.routeDistance, world: ride.world).frame(height: 49)
            }
            if let ghost {
                let gap = ghost.delta(distance: ride.lapDistance, elapsed: ride.lapElapsed)
                HStack {
                    Label("GHOST", systemImage: "person.2.fill").captionStyle(.cyan)
                    Text(durationText(Int(ghost.time.rounded()))).digits(14)
                    Spacer()
                    Text(abs(gap) < 0.1 ? "Even" : String(format: "%.1f s", abs(gap)) + (gap < 0 ? " ahead" : " behind"))
                        .digits(13).foregroundStyle(gap <= 0 ? Paint.mint : .white)
                }.padding(.top, 5)
            }
        }.padding(12).frame(width: 262).ridePanel()
    }
}

extension Ride {
    /// Free ERG is a fixed wattage. Workout bias is a separate percentage.
    var freeERGFTPLabel: String? {
        guard mode == .free, let target else { return nil }
        let percent = Int((Double(target) * 100 / Double(max(1, rider.ftp))).rounded())
        return "\(percent)% FTP"
    }

    func intervalPowerLabel(_ block: Interval) -> String {
        if heartGoal != nil, block.id == current?.id, let target {
            return "\(target) W"
        }
        return block.powerLabel(ftp: rider.ftp, bias: bias, wattsOnly: mode == .ramp)
    }

    var rampEstimateLabel: String? {
        guard mode == .ramp, let estimate else { return nil }
        return "Est. FTP \(estimate) W"
    }
}

/// Shared by the game and the desktop menu-bar controls. The desktop panel
/// itself remains click-through and never captures ordinary keyboard input.
struct FreeERGSwitch: View {
    @ObservedObject var game: Game
    var showsKey = true
    @State private var hovered = false
    private var on: Bool { game.ride.target != nil }
    private var hint: String {
        if game.preview { return "Start a free ride to use ERG" }
        if game.paused { return "Resume to change ERG" }
        return on ? "Return to free shifting" : "Hold a fixed power target"
    }

    var body: some View {
        Button { game.toggleFreeERG() } label: {
            HStack(spacing: 8) {
                Capsule().fill(on ? Paint.mint : Color.white.opacity(0.23))
                    .frame(width: 29, height: 17)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(on ? Paint.ink : Color.white).frame(width: 13, height: 13).padding(2)
                    }
                Text(on ? "ERG on" : "ERG off")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(on ? Paint.mint : Color.white)
                if showsKey {
                    Spacer(minLength: 0)
                    if game.preview {
                        Text("Start a ride first").font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
                    }
                    Text("E").digits(11).foregroundStyle(Paint.dim)
                        .frame(width: 21, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Paint.dim.opacity(0.48)))
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background((on ? Paint.mint : Color.white).opacity(hovered ? 0.18 : (on ? 0.12 : 0.07)),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(!game.canToggleFreeERG)
            .onHover { hovered = $0 && game.canToggleFreeERG }
            .accessibilityLabel("Free ride ERG")
            .accessibilityValue(on ? "On" : "Off")
            .accessibilityHint(hint)
            .help(hint + (showsKey ? "  ·  E" : ""))
    }
}

private struct GearPanel: View {
    @ObservedObject var game: Game
    var ride: Ride { game.ride }
    var adjustable: Bool { ride.target == nil || ride.mode == .workout || ride.mode == .free }

    private func adjust(_ direction: Int) -> some View {
        let up = direction > 0
        let step = ride.freeERGFTPLabel != nil ? "5 W" : "5% intensity"
        let label = ride.target == nil ? (up ? "Harder" : "Easier") : (up ? "Raise by " : "Lower by ") + step
        return IconButton(icon: up ? "plus" : "minus", label: label + (up ? "  ·  ↑" : "  ·  ↓"), size: 38) {
            game.shift(direction)
        }.disabled(!game.active || (ride.freeERGEnabled && !game.canToggleFreeERG))
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                if adjustable { adjust(-1) }
                Spacer(minLength: 0)
                if let target = ride.target {
                    Text(ride.mode == .free ? "TARGET" : "ERG").captionStyle(Paint.mint)
                    Text("\(target) W").digits(23).padding(.leading, 7).lineLimit(1).minimumScaleFactor(0.82)
                } else {
                    Text("GEAR").captionStyle()
                    Text(String(ride.gear)).digits(28).padding(.leading, 8)
                }
                Spacer(minLength: 0)
                if adjustable { adjust(1) }
            }
            if ride.target == nil {
                HStack(spacing: 3) {
                    ForEach(1...24, id: \.self) { i in
                        let on = i <= ride.gear
                        Capsule().fill(on ? Paint.orange : .white.opacity(0.18)).frame(height: 7)
                    }
                }
            } else if let percentage = ride.freeERGFTPLabel {
                Text(percentage + "  ·  ±5 W").captionStyle(.white).monospacedDigit()
                    .help(ride.roam != nil && game.roamControls.clickSteering
                          ? "Use ↑ and ↓ to adjust your target by 5 watts"
                          : "Use ↑ and ↓ or the Click buttons to adjust your target by 5 watts")
            } else if let estimate = ride.rampEstimateLabel {
                Divider()
                Text(estimate).digits(17).foregroundStyle(Paint.mint)
                Label("Finish with flag  ·  F", systemImage: "flag.checkered")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
            } else if adjustable {
                Text("INTENSITY  ·  \(100 + ride.bias)%").captionStyle()
            }
            if game.active && game.ergLimited {
                Label("ERG load reduced", systemImage: "gauge.with.dots.needle.0percent").captionStyle(Paint.gold)
            } else if game.usesControl, game.active, ride.target != nil {
                switch game.devices.ergStatus {
                case .normal: EmptyView()
                case .resent:
                    Label("ERG target resent", systemImage:"arrow.clockwise").captionStyle(Paint.gold)
                case .offTarget:
                    Label("ERG off target", systemImage:"exclamationmark.triangle.fill").captionStyle(Paint.gold)
                }
            }
            if ride.testInterrupted { Text("TEST INTERRUPTED").captionStyle(Paint.gold) }
            if ride.mode == .free { FreeERGSwitch(game: game) }
        }.padding(.horizontal,14).padding(.vertical,9).frame(width: 262).ridePanel()
    }
}

struct WorkoutCueCard: View {
    @ObservedObject var game: Game
    @ObservedObject var alerts: RideAlerts
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cue: WorkoutCallout? {
        guard alerts.workoutCallouts, game.active, !game.preview,
              !game.expandedMap, game.problem == nil, game.feedback == nil else { return nil }
        return game.ride.workoutCallout
    }

    private func style(_ kind: WorkoutCallout.Kind) -> (String, Color) {
        switch kind {
        case .effort: ("bolt.fill", Paint.orange)
        case .next: ("forward.fill", Paint.gold)
        case .easy: ("wind", Paint.mint)
        case .form: ("figure.outdoor.cycle", Paint.mint)
        case .praise: ("checkmark", Paint.mint)
        case .drink: ("drop.fill", .cyan)
        case .pulse: ("heart.fill", Paint.pink)
        }
    }

    var body: some View {
        let current = cue
        ZStack {
            if let current {
                let (icon, tint) = style(current.kind)
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Paint.ink)
                        .frame(width: 32, height: 32)
                        .background(tint, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(current.title.uppercased()).captionStyle(tint)
                        Text(current.message).font(.system(size: compact ? 15 : 19, weight: .bold))
                            .lineLimit(compact ? 2 : 1).minimumScaleFactor(0.84).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let seconds = current.countdown {
                        Text("\(seconds)s").digits(compact ? 20 : 26).foregroundStyle(tint)
                    }
                }
                .padding(.horizontal, compact ? 12 : 15).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(tint.opacity(0.08), in: UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14))
                .overlay(alignment: .top) { Rectangle().fill(tint.opacity(0.25)).frame(height: 1) }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: current != nil)
        .allowsHitTesting(false)
    }
}

private struct WorkoutPanel: View {
    @ObservedObject var game: Game
    @State private var scale = WorkoutGraph.Scale.all
    private var ride: Ride { game.ride }

    var body: some View {
        if let block = ride.current {
            // Neutralize the tiny rounding residue from subdividing a ride tick.
            let seconds = max(0, block.seconds - Int(floor(ride.blockElapsed + 1e-7)))
            let future = ride.blocks.dropFirst(ride.index + 1)
            let left = future.reduce(seconds) { $0 + $1.seconds }
            VStack(spacing: 4) {
                HStack(spacing: 9) {
                    Text("\(ride.index + 1)/\(ride.blocks.count)").digits(13)
                        .padding(.horizontal, 7).frame(height: 22).background(.white.opacity(0.09), in: Capsule())
                    Text(ride.pulseStatus ?? block.name).font(.system(size: 16, weight: .bold)).truncationMode(.tail)
                        .layoutPriority(-1).help(block.name)
                    Spacer(minLength: 0)
                    if ride.target != nil {
                        Text("TARGET").captionStyle()
                        Text(ride.intervalPowerLabel(block)).digits(18).foregroundStyle(Paint.mint)
                    } else { Text("SELF-PACED").captionStyle(Paint.mint) }
                    Rectangle().fill(Paint.line).frame(width: 1, height: 19)
                    Text(durationText(seconds)).digits(19).accessibilityLabel("Interval remaining \(durationText(seconds))")
                    if ride.mode == .workout {
                        IconButton(icon: "forward.end.fill", label: "Next interval  ·  N", size: 29) { game.skip() }
                    }
                }.frame(height: 29)
                WorkoutGraph(ride: ride, scale: scale).frame(height: 50)
                HStack(spacing: 6) {
                    if let next = future.first {
                        Text("NEXT").captionStyle()
                        Text(next.name).font(.system(size: 13, weight: .semibold)).truncationMode(.tail)
                            .layoutPriority(-1).help(next.name)
                        Text(ride.intervalPowerLabel(next)).digits(12).foregroundStyle(Paint.mint)
                        Text(durationText(next.seconds)).digits(12).foregroundStyle(Paint.dim)
                    } else { Text("FINAL INTERVAL").captionStyle() }
                    Spacer(minLength: 0)
                    Text("\(durationText(left)) left").digits(12).foregroundStyle(Paint.dim)
                    HStack(spacing: 1) {
                        ForEach(WorkoutGraph.Scale.allCases, id: \.self) { item in
                            Button { scale = item } label: {
                                Text(item.rawValue).digits(12)
                                    .foregroundStyle(item == scale ? .white : Paint.dim)
                                    .frame(width: 32, height: 21)
                                    .background(.white.opacity(item == scale ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(item.help)
                                .accessibilityLabel(item.help)
                                .accessibilityAddTraits(item == scale ? .isSelected : [])
                        }
                    }.padding(2).background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 8))
                }.frame(height: 25)
            }
            .lineLimit(1).padding(.horizontal, 15).padding(.vertical, 7)
        }
    }
}

import SwiftUI

/// The panel proposes the usable display area. Everything except the small
/// edge cards remains completely transparent, including the subtitle area.
struct DesktopHUD: View {
    @ObservedObject var game: Game
    @ObservedObject var settings: DesktopSettings
    // Live controls are hosted by their own nonactivating window.
    var previewControls = false
    private var ride: Ride { game.ride }
    private var prefs: DesktopPreferences { settings.preferences }
    private var items: Set<DesktopItem> { prefs.items }
    private var hasTraces: Bool { !items.isDisjoint(with: DesktopItem.graphs) }
    private var hasWorkout: Bool { items.contains(.workout) && ride.current != nil }
    private var primary: [DesktopItem] { DesktopItem.primary.filter(items.contains) }
    private var secondary: [DesktopItem] {
        DesktopItem.secondary.filter { items.contains($0) && ($0 != .remaining || ride.current != nil) }
    }
    private var split: Bool {
        !secondary.isEmpty || items.contains(.terrain) || hasWorkout || items.contains(.mission)
    }
    private var alignment: Alignment {
        if prefs.corner.top { return prefs.corner.left ? .topLeading : .topTrailing }
        return prefs.corner.left ? .bottomLeading : .bottomTrailing
    }
    private var edge: HorizontalAlignment { prefs.corner.left ? .leading : .trailing }
    private var opposite: HorizontalAlignment { prefs.corner.left ? .trailing : .leading }

    var body: some View {
        GeometryReader { proxy in
            let inset = DesktopRideBar.inset
            let width = max(1, proxy.size.width - 2 * inset)
            let height = max(1, proxy.size.height - 2 * inset)
            let bar = DesktopRideBar.frame(in: CGRect(origin: .zero, size: proxy.size), preferences: prefs)
            let show = game.desktopActive && prefs.showsRideControls
            let reserved = show ? bar.height + 8 : 0
            let scale = min(prefs.scale, width / (split ? 820 : 398), max(1, height - reserved) / 535)
            let anchor = UnitPoint(x: prefs.corner.left ? 0 : 1, y: prefs.corner.top ? 0 : 1)
            Group {
                if let result = game.result {
                    DesktopFinish(game: game, devices: game.devices, result: result)
                        .padding(15).frame(width: 350).desktopCard(prefs.opacity)
                        .padding(prefs.corner.top ? .top : .bottom, reserved / scale)
                } else {
                    HStack(alignment: prefs.corner.top ? .top : .bottom, spacing: 0) {
                        if !prefs.corner.left { additional }
                        if !prefs.corner.left { Spacer(minLength: 0) }
                        main.padding(prefs.corner.top ? .top : .bottom, reserved / scale)
                        if prefs.corner.left { Spacer(minLength: 0) }
                        if prefs.corner.left { additional }
                    }
                }
            }.frame(width: width / scale, height: height / scale, alignment: alignment)
                .scaleEffect(scale, anchor: anchor)
                .frame(width: width, height: height, alignment: alignment)
                .overlay(alignment: alignment) {
                    if previewControls && show {
                        DesktopRideBar(game: game, back: {}).frame(width: bar.width, height: bar.height)
                    }
                }
                .padding(inset)
        }.foregroundStyle(.white).allowsHitTesting(false)
    }

    private var main: some View {
        VStack(alignment: edge, spacing: 8) {
            if !primary.isEmpty { DesktopNumbers(ride: ride, fields: primary, opacity: prefs.opacity) }
            if items.contains(.interval), let block = ride.current {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "timer").foregroundStyle(Paint.mint)
                        Text(block.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        Spacer(minLength: 0)
                        if let estimate = ride.rampEstimateLabel {
                            Text(estimate).digits(13).foregroundStyle(Paint.mint)
                        } else if ride.testInterrupted {
                            Text("Test interrupted").digits(13).foregroundStyle(Paint.gold)
                        }
                        Text(durationText(block.seconds - Int(floor(ride.blockElapsed + 1e-7)))).digits(19)
                    }.padding(.horizontal, 15).frame(height: 39)
                    WorkoutCueCard(game: game, alerts: game.alerts, compact: true)
                }.frame(width: 390).desktopCard(prefs.opacity)
            } else if let stats = ride.workoutStats, items.contains(.interval) || items.contains(.workout) {
                CompletedWorkoutPanel(stats: stats).frame(width: 390).desktopCard(prefs.opacity)
            }
            if hasTraces {
                DesktopTraces(ride: ride, power: items.contains(.powerGraph),
                              heart: items.contains(.heartGraph), cadence: items.contains(.cadenceGraph))
                    .frame(width: 360, height: 104).padding(.horizontal, 15).padding(.vertical, 11)
                    .desktopCard(prefs.opacity)
            }
            status
            if let lost = ride.windbreakWatts {
                Label(String(format: "Windbreak · %.0f W lost", lost), systemImage: "parachute")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.gold)
                    .padding(9).desktopCard(prefs.opacity)
            }
            if items.contains(.coach), game.active {
                DesktopCue(coach: game.coach, opacity: prefs.opacity)
            }
        }
    }

    private var additional: some View {
        VStack(alignment: opposite, spacing: 8) {
            if !secondary.isEmpty {
                DesktopNumbers(ride: ride, fields: secondary, opacity: prefs.opacity)
            }
            if hasWorkout {
                DesktopWorkoutGraph(ride: ride).frame(width: 360, height: 104)
                    .padding(.horizontal, 15).padding(.vertical, 11).desktopCard(prefs.opacity)
            }
            if items.contains(.terrain) {
                VStack(spacing: 5) {
                    HStack {
                        Text(ride.world.name.uppercased()).captionStyle(.white).lineLimit(1)
                        Spacer()
                        Text(ride.courseProgressLabel).captionStyle(Paint.mint).fixedSize()
                    }
                    if let roam = ride.roam, let track = ride.world.track {
                        TrackMapView(track: track, distance: 0, streets: game.scenery.snapshot?.mapRoads ?? [], roam: roam)
                            .frame(height: 52)
                    } else if ride.world.routeGroup == .flat {
                        FlatLapProgress(ride: ride).frame(height: 52)
                    } else {
                        ProfileGraph(distance: ride.routeDistance, world: ride.world).frame(height: 52)
                    }
                }.padding(14).frame(width: 390).desktopCard(prefs.opacity)
            }
            if items.contains(.mission), ride.source == .bluetooth,
               let goal = game.progress.tracked(for: game.library.rider, ride: ride) {
                VStack(spacing: 7) {
                    HStack {
                        Label(goal.name, systemImage: goal.icon).fontWeight(.semibold)
                        Spacer()
                        Text(goal.progressText).digits(14)
                    }
                    XPBar(fraction: goal.progress, tint: Paint.mint)
                }.padding(14).frame(width: 390).desktopCard(prefs.opacity)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let message = game.problem ?? game.feedback {
            Label(message, systemImage: game.problem == nil ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .lineLimit(3).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(game.problem == nil ? .white : Paint.gold)
                .padding(11).frame(maxWidth: 390, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .desktopCard(max(prefs.opacity, 0.9))
        }
        HStack(spacing: 12) {
            if game.paused {
                Label("Paused", systemImage: "pause.fill").foregroundStyle(Paint.gold)
            } else if game.ergLimited {
                Label("ERG load reduced", systemImage: "gauge.with.dots.needle.0percent").foregroundStyle(Paint.gold)
            } else if ride.source == .demo {
                Label("Demo", systemImage: "play.fill").foregroundStyle(Paint.dim)
            }
            if game.usesControl {
                Label(settings.endShortcut ? "End  ⌃⌥⌘E" : "End via menu bar", systemImage: "stop.fill")
                    .foregroundStyle(.white)
            }
        }.font(.system(size: 12, weight: .bold))
            .padding(.horizontal, 11).padding(.vertical, 6)
            .desktopCard(max(prefs.opacity, 0.75))
            .opacity(ride.source == .demo || game.paused || game.usesControl ? 1 : 0)
    }
}

private extension View {
    func desktopCard(_ opacity: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(shape.fill(LinearGradient(colors: [Paint.panel, Paint.ink],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(opacity))
            .overlay(shape.strokeBorder(.white.opacity(0.20)))
            .shadow(color: .black.opacity(0.20), radius: 5, y: 2)
    }
}

private struct DesktopNumbers: View {
    let ride: Ride
    let fields: [DesktopItem]
    let opacity: Double

    var body: some View {
        // The full workout layout has nine readings. Balance them over three rows.
        let columns = fields.count == 9 ? 3 : 4
        VStack(spacing: 0) {
            ForEach(0..<((fields.count + columns - 1) / columns), id: \.self) { row in
                if row > 0 { Rectangle().fill(Paint.line).frame(height: 1).padding(.horizontal, 12) }
                HStack(spacing: 0) {
                    ForEach(fields.dropFirst(columns * row).prefix(columns), id: \.self) { item in
                        if item != fields[row * columns] {
                            Rectangle().fill(Paint.line).frame(width: 1, height: 32)
                        }
                        metric(item).frame(maxWidth: .infinity)
                    }
                }.frame(height: 66)
            }
        }.frame(width: CGFloat(min(4, fields.count)) * 97.5).desktopCard(opacity)
    }

    private func metric(_ item: DesktopItem) -> some View {
        let data = DesktopMetric(item, ride: ride)
        return VStack(spacing: 3) {
            HStack(spacing: 4) {
                if item == .drive && ride.freeERGFTPLabel != nil {
                    Text(data.name).font(.system(size: 10, weight: .heavy)).monospacedDigit()
                } else {
                    Image(systemName: data.icon).font(.system(size: 11, weight: .bold))
                    Text(data.name.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(0.65)
                }
            }.foregroundStyle(data.tint)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(data.value).digits(25)
                if !data.unit.isEmpty {
                    Text(data.unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(Paint.dim)
                }
            }.frame(height: 29)
        }.padding(.horizontal, 5).lineLimit(1).minimumScaleFactor(0.63)
    }
}

struct DesktopMetric {
    let name, icon, value, unit: String
    let tint: Color
    init(_ item: DesktopItem, ride: Ride) {
        let ratio = Double(ride.drivingWatts) / Double(max(1, ride.rider.ftp))
        let zone = Paint.zone(ratio)
        func sensor(_ value: Int?) -> String { value.map(String.init) ?? "–" }
        var result: (String, String, String, String, Color)
        switch item {
        case .power: result = (ride.drivingWatts > ride.watts ? "Power +10" : "Power", "bolt.fill", "\(ride.drivingWatts)", "W", Paint.orange)
        case .heart: result = ("Heart", "heart.fill", sensor(ride.heart.flatMap { $0 > 0 ? $0 : nil }), "bpm", Paint.pink)
        case .cadence: result = ("Cadence", "metronome.fill", sensor(ride.rpm), "rpm", Paint.mint)
        case .drive:
            if let target = ride.target, let percentage = ride.freeERGFTPLabel {
                result = ("ERG · " + percentage, "scope", "\(target)", "W", Paint.mint)
            } else if let target = ride.target { result = ("Target", "scope", "\(target)", "W", Paint.gold) }
            else { result = ("Gear", "gearshape.fill", "\(ride.gear)", "", Paint.gold) }
        case .elapsed: result = ("Time", "stopwatch.fill", durationText(Int(ride.elapsed)), "", Paint.dim)
        case .distance: result = ("Distance", "point.topleft.down.to.point.bottomright.curvepath",
                                  String(format: "%.1f", ride.distance / 1000), "km", Paint.dim)
        case .speed: result = (ride.assistance == .band ? "Group speed" : "Speed", "speedometer", String(format: "%.1f", ride.speed * 3.6), "km/h", Paint.dim)
        case .grade: result = ("Grade", "mountain.2.fill", String(format: "%+.1f", ride.grade), "%", Paint.dim)
        case .zone: result = ("Zone", "chart.bar.fill", "Z\(zone + 1)", "", Paint.zones[zone])
        case .ratio: result = ("W / kg", "bolt.fill", String(format: "%.2f", Double(ride.drivingWatts) / ride.rider.weight), "", Paint.dim)
        case .average: result = ("Average", "waveform.path.ecg", "\(ride.meanPower)", "W", Paint.dim)
        case .peak: result = ("Peak", "arrow.up", "\(ride.peak)", "W", Paint.dim)
        case .climb: result = ("Climb", "mountain.2.fill", "\(Int(ride.ascent))", "m", Paint.dim)
        case .work: result = ("Work", "gearshape.2.fill", "\(Int(ride.joules / 1000))", "kJ", Paint.dim)
        case .calories: result = ("Calories", "flame.fill", "\(ride.estimatedCalories)", "kcal", Paint.dim)
        case .lap:
            let label = ride.world.track != nil ? "Route" : ride.partialLap ? "Lead-in" : "Lap \(ride.lap + 1)"
            result = (label, "flag.checkered", durationText(Int(ride.lapElapsed)), "", Paint.dim)
        case .remaining:
            let seconds = ride.blocks.dropFirst(ride.index).reduce(0) { $0 + $1.seconds } - Int(floor(ride.blockElapsed + 1e-7))
            result = ("Time left", "timer", durationText(seconds), "", Paint.dim)
        default: result = ("", "circle", "–", "", Paint.dim)
        }
        (name, icon, value, unit, tint) = result
    }
}

private struct DesktopCue: View {
    @ObservedObject var coach: Trainer
    let opacity: Double
    var body: some View {
        if coach.enabled && !coach.hint.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label(coach.author.uppercased(), systemImage: "waveform").captionStyle(Paint.mint)
                Text(verbatim: coach.hint).font(.system(size: 14, weight: .semibold))
                    .lineLimit(5).fixedSize(horizontal: false, vertical: true)
            }.padding(12).frame(width: 390, alignment: .leading).desktopCard(opacity)
        }
    }
}

private struct DesktopFinish: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    let result: RideSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(result.input == RideInput.demo.rawValue ? "Demo finished" : "Ride finished", systemImage: "flag.checkered")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(Paint.mint)
            Text(String(format: "%.2f km   ·   ", result.distance / 1000) + durationText(result.duration) + "   ·   \(result.average) W")
                .digits(19)
            if result.input == RideInput.bluetooth.rawValue {
                ReleaseLabel(devices: devices)
                if let ftp = result.ftp {
                    Text("Estimated FTP · \(ftp) W").digits(16).foregroundStyle(Paint.mint)
                    Text("Choose Show ride results to apply it.").font(.caption)
                } else if game.ride.mode.isTest {
                    Text(game.ride.ftpResultNote).font(.caption).foregroundStyle(Paint.gold)
                }
            }
            if let issue = game.problem { Text(issue).foregroundStyle(Paint.gold).lineLimit(3) }
            Label("Results in the openballern menu bar item", systemImage: "bicycle")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
        }
    }
}

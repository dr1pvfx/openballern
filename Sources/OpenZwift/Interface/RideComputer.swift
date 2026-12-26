import SwiftUI

enum RideComputerPage: String, CaseIterable {
    case rider, averages, fiveMinutes, heart, power

    var title: String {
        switch self {
        case .rider: "Rider"
        case .averages: "Ride averages"
        case .fiveMinutes: "5 min averages"
        case .heart: "Heart rate"
        case .power: "Power"
        }
    }

    func neighbor(forward: Bool) -> Self {
        let pages = Self.allCases
        let index = pages.firstIndex(of: self)!
        return pages[(index + (forward ? 1 : pages.count - 1)) % pages.count]
    }
}

/// Keep the same instruments through menus, camera changes and future rides.
/// Synthetic rides use in-memory settings and never change the rider's layout.
@MainActor @Observable
final class RideHUDSettings {
    private let defaults: UserDefaults?
    private static let pageKey = "RideHUD.page"
    private static let statsKey = "RideHUD.stats"

    var page: RideComputerPage {
        didSet { defaults?.set(page.rawValue, forKey: Self.pageKey) }
    }
    var showStats: Bool {
        didSet { defaults?.set(showStats, forKey: Self.statsKey) }
    }

    var showGraph: Bool {
        didSet { defaults?.set(showGraph, forKey: "RideHUD.graph") }
    }
    var graphRange: RideHistoryRange {
        didSet { defaults?.set(graphRange.rawValue, forKey: "RideHUD.graphRange") }
    }
    var graphHeart: Bool {
        didSet { defaults?.set(graphHeart, forKey: "RideHUD.graphHeart") }
    }
    var graphCadence: Bool {
        didSet { defaults?.set(graphCadence, forKey: "RideHUD.graphCadence") }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        page = defaults?.string(forKey: Self.pageKey).flatMap(RideComputerPage.init) ?? .rider
        showStats = defaults?.bool(forKey: Self.statsKey) ?? false
        showGraph = defaults?.bool(forKey: "RideHUD.graph") ?? false
        graphRange = defaults?.string(forKey: "RideHUD.graphRange").flatMap(RideHistoryRange.init) ?? .ride
        graphHeart = defaults?.object(forKey: "RideHUD.graphHeart") as? Bool ?? true
        graphCadence = defaults?.bool(forKey: "RideHUD.graphCadence") ?? false
    }
}

struct RideComputer: View {
    @ObservedObject var game: Game
    private var ride: Ride { game.ride }
    private var page: RideComputerPage { game.hudSettings.page }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                arrow(forward: false)
                VStack(spacing: 5) {
                    Text(page.title.uppercased()).captionStyle(.white)
                    HStack(spacing: 4) {
                        ForEach(RideComputerPage.allCases, id: \.self) { item in
                            Capsule().fill(item == page ? Paint.mint : .white.opacity(0.36))
                                .frame(width: item == page ? 15 : 5, height: 4)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Bike computer")
                .accessibilityValue(page.title)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: turn(forward: true)
                    case .decrement: turn(forward: false)
                    @unknown default: break
                    }
                }
                arrow(forward: true)
            }
            Rectangle().fill(Paint.line).frame(height: 1).padding(.horizontal, 12)
            Group {
                switch page {
                case .rider: RiderHUD(game: game)
                case .averages: averages
                case .fiveMinutes: fiveMinutes
                case .heart: heart
                case .power: power
                }
            }.frame(height: 92)
        }.frame(width: 262).ridePanel()
    }

    private func turn(forward: Bool) {
        game.hudSettings.page = page.neighbor(forward: forward)
    }

    private func arrow(forward: Bool) -> some View {
        let destination = page.neighbor(forward: forward)
        let label = (forward ? "Next page" : "Previous page") + ", " + destination.title
        return Button { turn(forward: forward) } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.system(size: 16, weight: .bold))
                #if os(iOS)
                .frame(width: 52, height: 52)
                #else
                .frame(width: 44, height: 44)
                #endif
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var averages: some View {
        let speed = ride.elapsed > 0 ? String(format: "%.1f", 3.6 * ride.distance / ride.elapsed) : "–"
        return Grid(horizontalSpacing: 0, verticalSpacing: 9) {
            GridRow {
                number("bolt.fill", "Average power", ride.elapsed > 0 ? String(ride.meanPower) : "–", "W", Paint.orange)
                number("heart.fill", "Average heart rate", reading(ride.metrics.averageHeart), "bpm", Paint.pink)
            }
            GridRow {
                number("metronome.fill", "Average cadence", reading(ride.metrics.averageCadence), "rpm", Paint.mint)
                number("speedometer", "Average speed", speed, "km/h", .cyan)
            }
        }.padding(.horizontal, 6)
    }

    private func reading(_ value: Int?) -> String { value.map(String.init) ?? "–" }

    private func number(_ icon: String, _ label: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint).font(.system(size: 14, weight: .bold))
            Text(value).digits(23)
            Text(unit).digits(12).foregroundStyle(Paint.dim)
        }
        .lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue("\(value) \(unit)")
        .help(label)
    }

    private var fiveMinutes: some View {
        let window = ride.lastFiveMinutes
        let seconds = min(300, ride.points.count)
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                column("Power", ride.recentPower(seconds: 300, allowPartial: true), "W", Paint.orange)
                column("Cadence", window.averageCadence, "rpm", Paint.mint)
                column("Heart rate", window.averageHeart, "bpm", Paint.pink)
            }
            HStack(spacing: 9) {
                GeometryReader { proxy in
                    Capsule().fill(Paint.line)
                    Capsule().fill(Paint.mint).frame(width: proxy.size.width * CGFloat(seconds) / 300)
                }.frame(height: 3).accessibilityHidden(true)
                Text(seconds < 300 ? "\(durationText(seconds)) of 05:00" : "Last 5 min").digits(12)
            }.padding(.horizontal, 16)
        }
        .help("Averages use the available readings from the last five minutes of riding, including coasting.")
    }

    private func column(_ title: String, _ value: Int?, _ unit: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(reading(value)).digits(24)
                Text(unit).digits(11).foregroundStyle(Paint.dim)
            }.lineLimit(1).minimumScaleFactor(0.78)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private var heart: some View {
        let change = ride.heartChangePerMinute
        let rate = change?.formatted(.number.sign(strategy: .always(includingZero: false))) ?? "–"
        return HStack(spacing: 8) {
            VStack(spacing: 3) {
                Label("60 s change", systemImage: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Paint.pink)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(rate).digits(30)
                    Text("bpm/min").digits(12).foregroundStyle(Paint.dim)
                }
            }.frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.74)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate change over the last minute")
            .accessibilityValue(change == nil ? "Waiting for a minute of heart rate data" : "\(rate) beats per minute")
            .help("Change over 60 seconds of continuous readings. A negative value means your heart rate is falling.")
            Rectangle().fill(Paint.line).frame(width: 1, height: 54)
            VStack(spacing: 7) {
                pulse("Avg", ride.metrics.averageHeart)
                pulse("Max", ride.metrics.peakHeart)
            }
        }.padding(.horizontal, 13)
    }

    private func pulse(_ label: String, _ value: Int?) -> some View {
        HStack(spacing: 4) {
            Text(label).digits(12).foregroundStyle(Paint.dim)
            Spacer(minLength: 0)
            Text(reading(value)).digits(19)
            Text("bpm").digits(11).foregroundStyle(Paint.dim)
        }.frame(width: 106).lineLimit(1).minimumScaleFactor(0.84)
            .accessibilityElement(children: .combine)
    }

    private var power: some View {
        VStack(spacing: 2) {
            powerBar("Peak", ride.elapsed > 0 ? ride.peak : nil)
            powerBar("5 sec", ride.recentPower(seconds: 5))
            powerBar("1 min", ride.recentPower(seconds: 60))
            powerBar("5 min", ride.recentPower(seconds: 300))
        }.padding(.horizontal, 15)
        .help("Peak power this ride and rolling averages over each full interval. Bar colors indicate power zones.")
    }

    private func powerBar(_ label: String, _ value: Int?) -> some View {
        let watts = Double(value ?? 0)
        let zone = Paint.zone(watts / Double(max(1, ride.rider.ftp)))
        return HStack(spacing: 7) {
            Text(label).digits(12).frame(width: 38, alignment: .leading)
            GeometryReader { proxy in
                Capsule().fill(Paint.line)
                Capsule().fill(Paint.zones[zone])
                    .frame(width: proxy.size.width * min(1, watts / Double(max(1, ride.peak))))
            }.frame(height: 5)
            Text(reading(value)).digits(15).frame(width: 43, alignment: .trailing)
            Text("W").digits(12).foregroundStyle(Paint.dim)
        }.accessibilityElement(children: .combine)
    }
}

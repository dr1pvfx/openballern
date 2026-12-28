import SwiftUI

enum RideComputerPage: String, CaseIterable {
    case rider, averages, fiveMinutes, heart, power

    static let editable = Array(allCases.dropFirst())
    var index: Int? { Self.editable.firstIndex(of: self) }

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

    private static let pagesKey = "RideHUD.computerPages.v1"
    private(set) var pages: [ComputerPage]

    @discardableResult
    func save(_ newPages: [ComputerPage]) -> Bool {
        guard newPages.count == RideComputerPage.editable.count, newPages.allSatisfy(\.valid),
              let data = try? JSONEncoder().encode(newPages) else { return false }
        defaults?.set(data, forKey: Self.pagesKey)
        pages = newPages
        return true
    }

    private static let hudKey = "RideHUD.configuration.v1"
    private(set) var hud: HUDConfiguration
    private(set) var mappedButtons: Set<RideButton>
    var workoutScale = WorkoutGraph.Scale.all

    @discardableResult
    func saveHUD(_ updated: HUDConfiguration) -> Bool {
        guard updated.valid, let data = try? JSONEncoder().encode(updated) else { return false }
        defaults?.set(data, forKey: Self.hudKey)
        hud = updated
        mappedButtons = Set(updated.bindings.keys.compactMap(RideButton.init(rawValue:)))
        return true
    }

    var page: RideComputerPage {
        didSet { defaults?.set(page.rawValue, forKey: Self.pageKey) }
    }
    var showStats: Bool {
        didSet { defaults?.set(showStats, forKey: Self.statsKey) }
    }

    var showGraph: Bool {
        didSet { defaults?.set(showGraph, forKey: "RideHUD.graph") }
    }
    // With no explicit placement, the original Stats shortcut still shows
    // the recent three-minute plot. Docking a graph leaves Stats alone.
    var compactGraph: Bool {
        didSet { defaults?.set(compactGraph, forKey: "RideHUD.compactGraph") }
    }

    func dockGraph() {
        compactGraph = true
        showGraph = false
    }

    func closeGraph() {
        compactGraph = false
        showGraph = false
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
        let config = defaults?.data(forKey: Self.hudKey).flatMap {
            try? JSONDecoder().decode(HUDConfiguration.self, from: $0)
        }
        let current = config.flatMap { $0.valid ? $0 : nil } ?? HUDConfiguration()
        hud = current
        mappedButtons = Set(current.bindings.keys.compactMap(RideButton.init(rawValue:)))
        if let data = defaults?.data(forKey: Self.pagesKey),
           let stored = try? JSONDecoder().decode([ComputerPage].self, from: data),
           stored.count == RideComputerPage.editable.count, stored.allSatisfy(\.valid) {
            pages = stored
        } else {
            pages = ComputerPage.presets
        }
        compactGraph = defaults?.bool(forKey: "RideHUD.compactGraph") ?? false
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
    private func title(_ item: RideComputerPage) -> String {
        item.index.map { game.hudSettings.pages[$0].name } ?? "Rider"
    }

    private var page: RideComputerPage { game.hudSettings.page }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                arrow(forward: false)
                Button {
                    game.editComputer(.pages)
                } label: {
                    VStack(spacing: 5) {
                        HStack(spacing: 5) {
                            Text(title(page).uppercased()).captionStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Image(systemName: "pencil").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Paint.mint)
                        }
                        HStack(spacing: 4) {
                            ForEach(RideComputerPage.allCases, id: \.self) { item in
                                Capsule().fill(item == page ? Paint.mint : .white.opacity(0.36))
                                    .frame(width: item == page ? 15 : 5, height: 4)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit bike computer pages")
                .accessibilityLabel("Edit bike computer pages")
                .accessibilityValue(title(page))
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
                if let index = page.index {
                    ComputerReadout(ride: game.ride, config: game.hudSettings.pages[index])
                } else {
                    RiderHUD(game: game)
                }
            }.frame(height: 92)
        }.frame(width: 262).ridePanel()
            .contextMenu {
                Button("Edit bike computer pages…") { game.editComputer(.pages) }
                Button("HUD transparency…") { game.editComputer(.transparency) }
                Button("Map ride controls…") { game.editComputer(.controls) }
            }
    }

    private func turn(forward: Bool) {
        game.hudSettings.page = page.neighbor(forward: forward)
    }

    private func arrow(forward: Bool) -> some View {
        let destination = page.neighbor(forward: forward)
        let label = (forward ? "Next page" : "Previous page") + ", " + title(destination)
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
}

struct ComputerReadout: View {
    @Environment(\.ridePanelStrength) private var strength
    let ride: Ride
    let config: ComputerPage

    private var fiveMinutes: Bool {
        config.layout == .triple && config.fields.allSatisfy { [.power5min, .heart5min, .cadence5min].contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ComputerGrid(layout: config.layout) { index in
                field(config.fields[index], index)
            }
            if fiveMinutes {
                let seconds = min(300, ride.points.count)
                HStack(spacing: 9) {
                    GeometryReader { proxy in
                        Capsule().fill(Paint.line)
                        Capsule().fill(Paint.mint).frame(width: proxy.size.width * CGFloat(seconds) / 300)
                    }.frame(height: 3).accessibilityHidden(true)
                    Text(seconds < 300 ? "\(durationText(seconds)) of 05:00" : "Last 5 min").digits(12)
                }.padding(.horizontal, 10).padding(.bottom, 9)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
    }

    private func field(_ metric: ComputerMetric, _ index: Int) -> some View {
        let info = metric.info
        let value = metric.reading(ride, partial: fiveMinutes)
        let layout = config.layout
        let small = layout == .grid || (layout == .focus && index != 0)
        let size: Double = small ? 19 : layout == .single ? 42 : layout == .triple ? 23 : 29
        return Group {
            if layout == .rows {
                HStack(spacing: 7) {
                    Text(info.title).digits(12)
                        .foregroundStyle(info.unit == "W" ? .white : info.group.tint)
                        .frame(width: 102, alignment: .leading)
                    if info.unit == "W" {
                        let watts = Double(value) ?? 0
                        let zone = Paint.zone(watts / Double(max(1, ride.rider.ftp)))
                        GeometryReader { proxy in
                            Capsule().fill(Paint.line)
                            Capsule().fill(Paint.zones[zone])
                                .frame(width: proxy.size.width * min(1, watts / Double(max(1, ride.peak))))
                        }.frame(height: 5)
                    } else {
                        Spacer(minLength: 0)
                    }
                    Text(value).digits(16).frame(minWidth: 42, alignment: .trailing)
                    if !info.unit.isEmpty { Text(info.unit).digits(12).foregroundStyle(Paint.dim) }
                }.padding(.horizontal, 8)
            } else {
                VStack(spacing: 1) {
                    Text(layout == .single ? info.title : info.short)
                        .font(.system(size: small ? 11 : 12, weight: .bold)).foregroundStyle(info.group.tint)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(value).digits(size)
                        if !info.unit.isEmpty {
                            Text(info.unit).digits(small || layout == .triple ? 11 : 13).foregroundStyle(Paint.dim)
                        }
                    }
                }
                .padding(.horizontal, 3).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.13 * strength), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lineLimit(1).minimumScaleFactor(0.62)
        .accessibilityElement(children: .ignore).accessibilityLabel(info.title)
        .accessibilityValue(value == "–" ? "No reading" : "\(value) \(info.unit)")
        .help(metric == .heartChange ? "Change over 60 seconds of continuous readings. Negative means falling." : info.title)
    }
}

import SwiftUI

enum EditorSection: String, CaseIterable {
    case pages = "Pages", topLeft = "Top left", topCenter = "Top center", stats = "Stats", controls = "Controls"
    case transparency = "Transparency"

    var panel: HUDPanel? {
        switch self {
        case .topLeft: .topLeft
        case .topCenter: .topCenter
        case .stats: .stats
        default: nil
        }
    }
}

enum HUDPanel: String, CaseIterable {
    case topLeft, topCenter, stats

    var section: EditorSection {
        switch self {
        case .topLeft: .topLeft
        case .topCenter: .topCenter
        case .stats: .stats
        }
    }

    var layouts: [HUDLayout] {
        self == .topLeft ? [.classic, .single, .split, .triple, .focus, .grid] :
                           [.strip, .single, .split, .triple, .focus, .grid]
    }

    var preset: HUDFields {
        switch self {
        case .topLeft: HUDFields(layout: .classic, fields: [.drivePower, .zone, .driveRatio, .heart, .cadence])
        case .topCenter: HUDFields(layout: .strip, fields: [.speed, .distance, .ascent, .elapsed])
        case .stats: HUDFields(layout: .strip, fields: [.averagePower, .work, .calories, .cda])
        }
    }
}

enum HUDLayout: String, Codable, CaseIterable {
    case classic, single, split, triple, focus, grid, strip

    var positions: [String] {
        switch self {
        case .classic: ["Main", "Upper right", "Lower right", "Bottom left", "Bottom right"]
        case .strip: ["First", "Second", "Third", "Fourth"]
        case .single: ComputerLayout.single.positions
        case .split: ComputerLayout.split.positions
        case .triple: ComputerLayout.triple.positions
        case .focus: ComputerLayout.focus.positions
        case .grid: ComputerLayout.grid.positions
        }
    }
}

struct HUDFields: Codable, Equatable {
    var layout: HUDLayout
    var fields: [ComputerMetric]

    func valid(for panel: HUDPanel) -> Bool {
        panel.layouts.contains(layout) && fields.count == layout.positions.count
    }

    mutating func resize(_ next: HUDLayout, panel: HUDPanel) {
        guard panel.layouts.contains(next), layout != next else { return }
        let count = next.positions.count
        layout = next
        // Preserve the main and lower sensor readings when leaving Classic.
        if fields.count == 5 { fields = [fields[0], fields[3], fields[4], fields[2], fields[1]] }
        if next == .classic {
            var restored = panel.preset.fields
            for (slot, metric) in zip([0, 3, 4, 2, 1], fields) { restored[slot] = metric }
            fields = restored
            return
        }
        fields = Array(fields.prefix(count))
        for metric in panel.preset.fields + [.heart, .cadence, .power] where fields.count < count {
            if !fields.contains(metric) { fields.append(metric) }
        }
    }
}

struct HUDConfiguration: Codable, Equatable {
    var topLeft = HUDPanel.topLeft.preset
    var topCenter = HUDPanel.topCenter.preset
    var stats = HUDPanel.stats.preset
    var bindings: [String: RideAction] = [:]

    // Keep layouts and mappings saved before this preference was introduced.
    static let defaultTransparency = 36
    private var transparencyPercent: Int?
    var transparency: Int {
        get { transparencyPercent ?? Self.defaultTransparency }
        set { transparencyPercent = newValue == Self.defaultTransparency ? nil : newValue }
    }

    subscript(panel: HUDPanel) -> HUDFields {
        get {
            switch panel {
            case .topLeft: topLeft
            case .topCenter: topCenter
            case .stats: stats
            }
        }
        set {
            switch panel {
            case .topLeft: topLeft = newValue
            case .topCenter: topCenter = newValue
            case .stats: stats = newValue
            }
        }
    }

    var valid: Bool {
        (0...100).contains(transparency) &&
            HUDPanel.allCases.allSatisfy { self[$0].valid(for: $0) } &&
            bindings.keys.allSatisfy { RideControl.inputs[$0] != nil }
    }
}

/// Render the layout selector, editable previews and live panels in the same order.
struct HUDGrid<Cell: View>: View {
    let layout: HUDLayout
    var gap: CGFloat = 2
    @ViewBuilder let cell: (Int) -> Cell

    var body: some View {
        switch layout {
        case .classic:
            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    cell(0)
                    VStack(spacing: gap) { cell(1); cell(2) }
                }
                HStack(spacing: gap) { cell(3); cell(4) }
            }
        case .strip: HStack(spacing: gap) { cell(0); cell(1); cell(2); cell(3) }
        default:
            ComputerGrid(layout: ComputerLayout(rawValue: layout.rawValue) ?? .grid, gap: gap, cell: cell)
        }
    }
}

struct HUDReadout: View {
    let ride: Ride
    let panel: HUDPanel
    let config: HUDFields
    var game: Game?
    var picking: Int?
    var select: ((Int) -> Void)?

    private var height: CGFloat {
        if panel == .topLeft { return 98 }
        if config.layout == .focus || config.layout == .grid { return 80 }
        if panel == .stats { return config == panel.preset ? 34 : 43 }
        return 48
    }

    var body: some View {
        Group {
            if config.layout == .classic {
                VStack(spacing: 6) {
                    HStack(spacing: 3) {
                        cell(0)
                        VStack(spacing: 0) { cell(1); cell(2) }.frame(width: 86)
                    }.frame(height: 52)
                    HStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { i in
                            Capsule().fill(Paint.zones[i].opacity(i <= zone ? 1 : 0.28))
                                .frame(height: i == zone ? 7 : 5)
                        }
                    }.frame(height: 9).accessibilityLabel("Power zone \(zone + 1)")
                    HStack(spacing: 2) { cell(3); cell(4) }
                }
            } else {
                HUDGrid(layout: config.layout, gap: 1) { cell($0) }
            }
        }.frame(height: height)
    }

    private var zone: Int { Paint.zone(Double(ride.drivingWatts) / Double(max(1, ride.rider.ftp))) }

    private func cell(_ index: Int) -> some View {
        let metric = config.fields[index]
        let speed = metric == .speed
        let label = speed && ride.assistance == .band ? "Group speed" : metric.info.title
        let value = metric.reading(ride)
        let layout = config.layout
        let primary = layout == .single || (index == 0 && (layout == .classic || layout == .focus))
        let secondary = layout == .classic && (index == 1 || index == 2)
        let small = secondary || (layout == .classic && index > 2)
        let preset = config == panel.preset
        return field(index) {
            if let select { select(index) }
            else if speed { game?.showSpeed.toggle() }
            else { game?.editComputer(panel.section, slot: index) }
        } label: {
            Group {
                if layout == .classic && index == 0 && metric == .drivePower {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(Paint.orange)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(value).digits(56).tracking(-2)
                            Text("W").digits(20).foregroundStyle(Paint.dim)
                        }
                    }
                } else if secondary && metric == .zone {
                    HStack(spacing: 4) {
                        if ride.drivingWatts > ride.watts { Text("+10").digits(13).foregroundStyle(Paint.orange) }
                        Text(value).digits(16).foregroundStyle(Paint.zones[zone])
                            .padding(.horizontal, 8).padding(.vertical, 2).background(.black.opacity(0.32), in: Capsule())
                    }
                } else if secondary && metric == .driveRatio {
                    Text("\(value) W/kg").digits(14)
                } else if small || (preset && panel != .topLeft) {
                    inline(metric, value, compact: secondary)
                } else {
                    let big = primary && (panel == .topLeft || layout == .focus)
                    VStack(spacing: 0) {
                        Text(metric.info.short).font(.system(size: 11, weight: .bold)).foregroundStyle(metric.info.group.tint)
                        number(value, metric.info.unit, size: big ? 31 : (panel == .topLeft && layout == .split ? 26 : 20))
                    }
                }
            }.lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: secondary ? .trailing : .center)
            .overlay(alignment: .leading) {
                if (layout == .strip && index > 0) || (layout == .classic && index == 4) {
                    Rectangle().fill(Paint.line).frame(width: 1, height: 20)
                }
            }
            .overlay {
                if picking == index { RoundedRectangle(cornerRadius: 6).strokeBorder(Paint.mint, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).accessibilityValue("\(value) \(metric.info.unit)")
        .help(speed && game != nil ? "See the live power and road speed breakdown" : label)
    }

    @ViewBuilder private func field<Label: View>(_ index: Int, action: @escaping () -> Void,
                                                @ViewBuilder label: () -> Label) -> some View {
        if let game {
            #if os(iOS)
            // A live updating reading must not become an animated lift preview.
            // A menu with a primary action preserves both tap and long press.
            Menu { options(game, index) } label: { label() } primaryAction: { action() }
                .menuIndicator(.hidden)
            #else
            Button(action: action, label: label).contextMenu { options(game, index) }
            #endif
        } else {
            Button(action: action, label: label)
        }
    }

    @ViewBuilder private func options(_ game: Game, _ index: Int) -> some View {
        Button("Change reading…") { game.editComputer(panel.section, slot: index) }
        Button("Edit \(panel.section.rawValue.lowercased()) layout…") { game.editComputer(panel.section) }
        Button("HUD transparency…") { game.editComputer(.transparency) }
        Button("Map ride controls…") { game.editComputer(.controls) }
        Divider()
        Button("Reset \(panel.section.rawValue.lowercased())") {
            var updated = game.hudSettings.hud
            updated[panel] = panel.preset
            game.hudSettings.saveHUD(updated)
        }
    }

    private func number(_ value: String, _ unit: String, size: Double) -> some View {
        let suffix = Text(unit.isEmpty ? "" : " \(unit)").font(.system(size: 12, weight: .semibold)).foregroundColor(Paint.dim)
        return Text("\(value)\(suffix)").digits(size)
    }

    private func inline(_ metric: ComputerMetric, _ value: String, compact: Bool) -> some View {
        let title: String? = switch metric {
        case .averagePower: "Avg"
        case .work: "Work"
        case .cda: "CdA 3s"
        default: nil
        }
        let symbol = switch metric {
        case .speed: ride.assistance == .band ? "person.2.fill" : "speedometer"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .ascent: "mountain.2.fill"
        case .elapsed: "stopwatch.fill"
        case .calories: "flame.fill"
        default: metric.info.group.icon
        }
        let left = panel == .topLeft
        return HStack(spacing: 4) {
            if left && ![.heart, .cadence, .power, .drivePower, .speed, .elapsed, .calories, .distance, .ascent].contains(metric) {
                Text(metric.info.short).digits(11).foregroundStyle(metric.info.group.tint)
            } else if let title {
                Text(title).digits(12).foregroundStyle(Paint.mint)
            } else {
                Image(systemName: symbol).font(.system(size: left && !compact ? 16 : 14, weight: .semibold))
                    .foregroundStyle(left ? metric.info.group.tint : Paint.mint)
            }
            number(value, metric.info.unit, size: compact ? 15 : left ? 23 : panel == .stats ? 17 : 21)
        }
    }
}

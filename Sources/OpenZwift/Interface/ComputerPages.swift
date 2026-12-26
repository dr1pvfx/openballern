import SwiftUI

enum ComputerLayout: String, Codable, CaseIterable {
    case single, split, triple, focus, grid, rows

    var count: Int {
        switch self {
        case .single: 1
        case .split: 2
        case .triple, .focus: 3
        case .grid, .rows: 4
        }
    }

    var positions: [String] {
        switch self {
        case .single: ["Center"]
        case .split: ["Left", "Right"]
        case .triple: ["Left", "Center", "Right"]
        case .focus: ["Left", "Top right", "Bottom right"]
        case .grid: ["Top left", "Top right", "Bottom left", "Bottom right"]
        case .rows: ["Row 1", "Row 2", "Row 3", "Row 4"]
        }
    }
}

struct ComputerPage: Equatable, Codable {
    var name: String
    var layout: ComputerLayout
    var fields: [ComputerMetric]

    static let presets = [
        Self(name: "Ride averages", layout: .grid, fields: [.averagePower, .averageHeart, .averageCadence, .averageSpeed]),
        Self(name: "5 min averages", layout: .triple, fields: [.power5min, .cadence5min, .heart5min]),
        Self(name: "Heart rate", layout: .focus, fields: [.heartChange, .averageHeart, .peakHeart]),
        Self(name: "Power", layout: .rows, fields: [.peakPower, .power5s, .power1min, .power5min])
    ]

    static let nameLimit = 16
    var valid: Bool {
        fields.count == layout.count && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            name.count <= Self.nameLimit && name.utf8.count <= 128 &&
            name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    mutating func resize(to newLayout: ComputerLayout) {
        layout = newLayout
        fields = Array(fields.prefix(layout.count))
        for metric in [ComputerMetric.power, .heart, .cadence, .speed] where fields.count < layout.count {
            if !fields.contains(metric) { fields.append(metric) }
        }
    }
}

enum ComputerMetric: String, Codable, CaseIterable {
    case power, averagePower, peakPower, power5s, power1min, power5min, wattsPerKg, target
    case heart, averageHeart, peakHeart, heart5min, heartChange
    case cadence, averageCadence, cadence5min
    case speed, averageSpeed, peakSpeed, distance, ascent, grade
    case elapsed, work, calories, gear, draft
    case drivePower, driveRatio, zone, cda

    enum Group: String, CaseIterable {
        case power = "Power", heart = "Heart rate", cadence = "Cadence", road = "Road", ride = "Ride", bike = "Bike"

        var tint: Color {
            switch self {
            case .power: Paint.orange
            case .heart: Paint.pink
            case .cadence: Paint.mint
            case .road: .cyan
            case .ride: .yellow
            case .bike: Paint.orange
            }
        }

        var icon: String {
            switch self {
            case .power: "bolt.fill"
            case .heart: "heart.fill"
            case .cadence: "metronome.fill"
            case .road: "speedometer"
            case .ride: "bicycle"
            case .bike: "bolt.circle.fill"
            }
        }
    }

    var info: (group: Group, title: String, short: String, unit: String) {
        switch self {
        case .power: (.power, "Power", "Power", "W")
        case .averagePower: (.power, "Average power", "Avg power", "W")
        case .peakPower: (.power, "Peak power", "Peak power", "W")
        case .power5s: (.power, "5 sec power", "5 s power", "W")
        case .power1min: (.power, "1 min power", "1 min power", "W")
        case .power5min: (.power, "5 min power", "5 min power", "W")
        case .wattsPerKg: (.power, "Power to weight", "Power/kg", "W/kg")
        case .target: (.power, "Target power", "Target", "W")
        case .heart: (.heart, "Heart rate", "Heart rate", "bpm")
        case .averageHeart: (.heart, "Average heart rate", "Avg HR", "bpm")
        case .peakHeart: (.heart, "Max heart rate", "Max HR", "bpm")
        case .heart5min: (.heart, "5 min heart rate", "5 min HR", "bpm")
        case .heartChange: (.heart, "60 sec HR change", "HR change", "bpm/min")
        case .cadence: (.cadence, "Cadence", "Cadence", "rpm")
        case .averageCadence: (.cadence, "Average cadence", "Avg cad.", "rpm")
        case .cadence5min: (.cadence, "5 min cadence", "5 min cad.", "rpm")
        case .speed: (.road, "Speed", "Speed", "km/h")
        case .averageSpeed: (.road, "Average speed", "Avg speed", "km/h")
        case .peakSpeed: (.road, "Max speed", "Max speed", "km/h")
        case .distance: (.road, "Distance", "Distance", "km")
        case .ascent: (.road, "Ascent", "Ascent", "m")
        case .grade: (.road, "Gradient", "Gradient", "%")
        case .elapsed: (.ride, "Ride time", "Ride time", "")
        case .work: (.ride, "Work", "Work", "kJ")
        case .calories: (.ride, "Est. calories", "Calories", "kcal")
        case .gear: (.ride, "Gear", "Gear", "")
        case .draft: (.ride, "Draft reduction", "Draft", "%")
        case .drivePower: (.bike, "Driving power", "Drive", "W")
        case .driveRatio: (.bike, "Driving W/kg", "Drive/kg", "W/kg")
        case .zone: (.bike, "Power zone", "Zone", "")
        case .cda: (.bike, "Drag area · 3 sec", "CdA 3s", "m²")
        }
    }

    func reading(_ ride: Ride, partial: Bool = false) -> String {
        func number(_ value: Int?) -> String { value.map(String.init) ?? "–" }
        switch self {
        case .power: return String(ride.watts)
        case .averagePower: return ride.elapsed > 0 ? String(ride.meanPower) : "–"
        case .peakPower: return ride.elapsed > 0 ? String(ride.peak) : "–"
        case .power5s: return number(ride.recentPower(seconds: 5))
        case .power1min: return number(ride.recentPower(seconds: 60))
        case .power5min: return number(ride.recentPower(seconds: 300, allowPartial: partial))
        case .wattsPerKg: return String(format: "%.1f", Double(ride.watts) / ride.rider.weight)
        case .target: return number(ride.target)
        case .heart: return number(ride.heart.flatMap { $0 > 0 ? $0 : nil })
        case .averageHeart: return number(ride.metrics.averageHeart)
        case .peakHeart: return number(ride.metrics.peakHeart)
        case .heart5min: return partial || ride.points.count >= 300 ? number(ride.lastFiveMinutes.averageHeart) : "–"
        case .heartChange:
            return ride.heartChangePerMinute?.formatted(.number.sign(strategy: .always(includingZero: false))) ?? "–"
        case .cadence: return number(ride.rpm)
        case .averageCadence: return number(ride.metrics.averageCadence)
        case .cadence5min: return partial || ride.points.count >= 300 ? number(ride.lastFiveMinutes.averageCadence) : "–"
        case .speed: return String(format: "%.1f", ride.speed * 3.6)
        case .averageSpeed: return ride.elapsed > 0 ? String(format: "%.1f", 3.6 * ride.distance / ride.elapsed) : "–"
        case .peakSpeed: return String(format: "%.1f", ride.peakSpeed * 3.6)
        case .distance: return String(format: "%.2f", ride.distance / 1000)
        case .ascent: return String(Int(ride.ascent))
        case .grade: return String(format: "%.1f", ride.grade)
        case .elapsed: return durationText(Int(ride.elapsed))
        case .work: return String(Int((ride.joules / 1000).rounded()))
        case .calories: return String(ride.estimatedCalories)
        case .gear: return String(ride.gear)
        case .draft: return String(ride.draftPercent)
        case .drivePower: return String(ride.drivingWatts)
        case .driveRatio: return String(format: "%.1f", Double(ride.drivingWatts) / ride.rider.weight)
        case .zone: return "Z\(1 + Paint.zone(Double(ride.drivingWatts) / Double(max(1, ride.rider.ftp))))"
        case .cda: return String(format: "%.3f", ride.cda3s)
        }
    }
}

/// The layout selector and both previews share the HUD's slot order.
struct ComputerGrid<Cell: View>: View {
    let layout: ComputerLayout
    var gap: CGFloat = 2
    @ViewBuilder let cell: (Int) -> Cell

    var body: some View {
        switch layout {
        case .single: cell(0)
        case .split: HStack(spacing: gap) { cell(0); cell(1) }
        case .triple: HStack(spacing: gap) { cell(0); cell(1); cell(2) }
        case .focus:
            HStack(spacing: gap) {
                cell(0)
                VStack(spacing: gap) { cell(1); cell(2) }
            }
        case .grid:
            VStack(spacing: gap) {
                HStack(spacing: gap) { cell(0); cell(1) }
                HStack(spacing: gap) { cell(2); cell(3) }
            }
        case .rows:
            VStack(spacing: gap) { cell(0); cell(1); cell(2); cell(3) }
        }
    }
}

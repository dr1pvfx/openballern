import SwiftUI

enum DesktopItem: String, CaseIterable, Codable {
    case power = "Power", heart = "Heart rate", cadence = "Cadence", drive = "Gear or target"
    case elapsed = "Time", distance = "Distance", speed = "Speed", grade = "Grade"
    case zone = "Power zone", ratio = "Watts / kg", average = "Avg power", peak = "Peak power"
    case climb = "Climbing", work = "Work", calories = "Calories (kcal)", lap = "Lap timer", remaining = "Time left"
    case powerGraph = "Power trace", heartGraph = "Heart rate trace", cadenceGraph = "Cadence trace"
    case interval = "Interval timer", workout = "Workout graph", terrain = "Route profile / map"
    case mission = "Tracked mission", coach = "AI Trainer hints"

    static let primary: [Self] = [.power, .heart, .cadence, .drive, .elapsed, .distance, .speed, .grade]
    static let secondary: [Self] = [.zone, .ratio, .average, .peak, .climb, .work, .calories, .lap, .remaining]
    static let extras: [Self] = [.powerGraph, .heartGraph, .cadenceGraph, .workout, .interval, .terrain, .mission, .coach]
    static let graphs: Set<Self> = [.powerGraph, .heartGraph, .cadenceGraph]
}

enum DesktopPreset: String, CaseIterable, Codable {
    case minimal = "Minimal", medium = "Medium", full = "Full"
    var initial: Set<DesktopItem> {
        switch self {
        case .minimal: return [.power, .heart, .cadence, .drive]
        case .medium: return Set(DesktopItem.primary + [.interval, .powerGraph, .heartGraph, .coach])
        case .full: return Set(DesktopItem.allCases).subtracting([.terrain, .interval])
        }
    }
}

enum DesktopCorner: String, CaseIterable, Codable {
    case topLeft = "Top left", topRight = "Top right", bottomLeft = "Bottom left", bottomRight = "Bottom right"
    var left: Bool { self == .topLeft || self == .bottomLeft }
    var top: Bool { self == .topLeft || self == .topRight }
    var icon: String {
        switch self {
        case .topLeft: return "arrow.up.left"
        case .topRight: return "arrow.up.right"
        case .bottomLeft: return "arrow.down.left"
        case .bottomRight: return "arrow.down.right"
        }
    }
}

struct DesktopPreferences: Codable, Equatable {
    var preset: DesktopPreset = .medium
    var corner: DesktopCorner = .topLeft
    var scale = 1.0
    var opacity = 0.83
    var displayID: UInt32?
    // Older saved layouts predate the bar. Missing means visible.
    private var controlsHidden: Bool?
    var showsRideControls: Bool {
        get { controlsHidden != true }
        set { controlsHidden = newValue ? nil : true }
    }
    private var selections: [String: Set<DesktopItem>] = [:]

    var items: Set<DesktopItem> {
        get { selections[preset.rawValue] ?? preset.initial }
        set { selections[preset.rawValue] = newValue }
    }

    mutating func resetPreset() { selections.removeValue(forKey: preset.rawValue) }
    mutating func normalize() {
        scale = max(0.7, min(1.6, scale))
        opacity = max(0.25, min(1.0, opacity))
    }
}

/// Display preferences are local to the Mac. Riding and entering the overlay
/// are always explicit actions, even after relaunch.
@MainActor
final class DesktopSettings: ObservableObject {
    private static let key = "DesktopHUD.preferences.v1"
    private let defaults: UserDefaults?
    @Published var preferences: DesktopPreferences {
        didSet {
            if let defaults, let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: Self.key)
            }
        }
    }
    @Published var returnShortcut = false
    @Published var endShortcut = false

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        var restored = defaults?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(DesktopPreferences.self, from: $0)
        } ?? DesktopPreferences()
        restored.normalize()
        preferences = restored
    }

    func toggle(_ item: DesktopItem) {
        var next = preferences.items
        if next.contains(item) { next.remove(item) }
        else { next.insert(item) }
        preferences.items = next
    }
}

extension NSScreen {
    var desktopID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

import SwiftUI

/// The garage and level rewards read from one catalogue. Physical choices
/// such as build and equipment can affect speed. Paint and decals do not.
protocol KitOption: RawRepresentable, CaseIterable, Hashable, Codable where RawValue == String {
    var level: Int { get }
}

extension KitOption {
    var level: Int { 1 }
}

struct RiderKit: Codable, Equatable {
    enum Finish: String, KitOption {
        case ember, mint, cobalt, ink, pearl, lime, raspberry, violet, crimson, glacier, lemon, gold
        var rgb: UInt32 {
            switch self {
            case .ember: return 0xff5322
            case .mint: return 0x4eedcf
            case .cobalt: return 0x3175ff
            case .ink: return 0x152039
            case .pearl: return 0xfff8ea
            case .lime: return 0xb5e737
            case .raspberry: return 0xff509e
            case .violet: return 0x9d68ff
            case .crimson: return 0xe82048
            case .glacier: return 0x77dfff
            case .lemon: return 0xffea46
            case .gold: return 0xffae28
            }
        }
        var level: Int {
            switch self {
            case .lime: return 2
            case .raspberry: return 5
            case .violet: return 8
            case .crimson: return 11
            case .glacier: return 14
            case .lemon: return 17
            case .gold: return 20
            default: return 1
            }
        }
        var marking: UInt32 {
            switch self {
            case .mint, .pearl, .lime, .glacier, .lemon, .gold: return Finish.ink.rgb
            default: return Finish.pearl.rgb
            }
        }
    }

    enum Pattern: String, KitOption {
        case ascent, solid, sash, signal, checkers, summit
        var level: Int {
            switch self {
            case .sash: return 3
            case .signal: return 6
            case .checkers: return 12
            case .summit: return 18
            default: return 1
            }
        }
    }

    enum Shell: String, KitOption {
        case vented, mono, stripe, split, aero
        var level: Int {
            switch self {
            case .stripe: return 4
            case .split: return 9
            case .aero: return 15
            default: return 1
            }
        }
    }

    enum Frame: String, KitOption {
        case road, classic, aero, blade, chrono
        var name: String {
            switch self {
            case .road: return "Stock"
            case .classic: return "Bands"
            case .aero: return "Dip"
            case .blade: return "Blade"
            case .chrono: return "Race"
            }
        }
        var level: Int {
            switch self {
            case .aero: return 7
            case .blade: return 13
            case .chrono: return 19
            default: return 1
            }
        }
    }

    enum Wheels: String, KitOption {
        case light, deep, tri, disc
        var level: Int {
            switch self {
            case .tri: return 10
            case .disc: return 16
            default: return 1
            }
        }
    }

    enum Skin: String, KitOption {
        case fair, sand, tan, bronze, umber, deep
        var rgb: UInt32 {
            switch self {
            case .fair: return 0xffd5ba
            case .sand: return 0xeeb687
            case .tan: return 0xd88755
            case .bronze: return 0xac643d
            case .umber: return 0x7d432f
            case .deep: return 0x542e26
            }
        }
    }

    enum Build: String, KitOption {
        case lean, regular, broad
        var width: Float {
            switch self {
            case .lean: return 0.87
            case .regular: return 1
            case .broad: return 1.13
            }
        }
    }

    var jersey = Finish.ember
    var pattern = Pattern.ascent
    var helmet = Finish.ember
    var shell = Shell.vented
    var frame = Finish.mint
    var bike = Frame.road
    var wheels = Wheels.deep
    var skin = Skin.tan
    var build = Build.regular
    var shorts = Finish.ink
    var socks = Finish.pearl

    // Pre-catalogue saves had a single finish and wheelset. Missing flags
    // preserve that paint and those wheels when decoding an existing kit.
    var design: [String:String]? = nil
    var clubBike: ClubBike? = nil
    var factoryPaint: Bool? = nil
    var factoryWheels: Bool? = nil
    static var standard: Self {
        var kit = Self()
        kit.select(.terraRace)
        return kit
    }
    var model: ClubBike { clubBike ?? .terraRace }
    var paintRGB: UInt32 { designRGB("frameColor") ?? (factoryPaint == true ? model.paint : frame.rgb) }
    var customWheels: Wheels? { factoryWheels == true ? nil : wheels }

    mutating func select(_ model: ClubBike) {
        if design != nil {
            for field in DesignCatalog.bikeFields { design?[field.key] = nil }
            if design?.isEmpty == true { design = nil }
        }
        clubBike = model
        frame = .mint
        bike = .road
        wheels = .light
        factoryPaint = true
        factoryWheels = true
    }

    var jerseyColor: Color { Self.color(jerseyRGB) }

    static func color(_ rgb: UInt32) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    var requiredLevel: Int {
        max(jersey.level, pattern.level, helmet.level, shell.level, frame.level,
            bike.level, wheels.level, shorts.level, socks.level)
    }
    func isUnlocked(at level: Int) -> Bool { requiredLevel <= level }

    static func unlocks(at level: Int) -> [String] {
        func items<T: KitOption>(_ type: T.Type, _ label: String) -> [String] {
            type.allCases.filter { $0.level == level }.map { "\($0.rawValue.capitalized) \(label)" }
        }
        return items(Finish.self,"color") + items(Pattern.self,"jersey") + items(Shell.self,"helmet")
             + Frame.allCases.filter { $0.level == level }.map { $0.name + " livery" } + items(Wheels.self,"wheels")
    }
}

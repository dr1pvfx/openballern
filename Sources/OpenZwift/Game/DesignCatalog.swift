import Foundation

/// One schema for the garage, local MCP bridge and incoming cosmetic data.
/// Optional fields layer over the original level rewards, so old saves keep their look.
struct DesignField: Identifiable {
    enum Kind: String { case color, choice, text, logo }
    let key, label, group: String
    let kind: Kind
    var options: [String] = []
    var sample: UInt32 = 0
    var id: String { key }
    var levels: [String:Int] = [:]
    var read: ((RiderKit) -> String)?
    var write: ((inout RiderKit, String) -> Void)?

    static func choice(_ key: String, _ label: String, _ group: String, _ options: [String]) -> Self {
        Self(key:key, label:label, group:group, kind:.choice, options:options)
    }
    static func color(_ key: String, _ label: String, _ group: String, _ sample: UInt32) -> Self {
        Self(key:key, label:label, group:group, kind:.color, sample:sample)
    }
    static func text(_ key: String, _ label: String, _ group: String) -> Self {
        Self(key:key, label:label, group:group, kind:.text)
    }
    static func logo(_ key: String, _ label: String, _ group: String) -> Self {
        Self(key:key, label:label, group:group, kind:.logo, options:KitDecal.symbols)
    }

    /// The original options also remain addressable by name via MCP.
    static func base<T: KitOption>(_ key: String, _ label: String, _ path: WritableKeyPath<RiderKit,T>) -> Self {
        var field = choice(key, label, "Originals", T.allCases.map(\.rawValue))
        field.levels = Dictionary(uniqueKeysWithValues: T.allCases.map { ($0.rawValue, $0.level) })
        field.read = { kit in
            if (key == "frame" && kit.factoryPaint == true) || (key == "wheels" && kit.factoryWheels == true) { return "" }
            return kit[keyPath:path].rawValue
        }
        field.write = { kit, value in
            kit[keyPath:path] = T(rawValue:value) ?? RiderKit.standard[keyPath:path]
            if key == "frame" { kit.factoryPaint = value.isEmpty }
            if key == "wheels" { kit.factoryWheels = value.isEmpty }
        }
        return field
    }

    func validated(_ input: String) throws -> String {
        if input.isEmpty { return input }
        switch kind {
        case .color:
            if input.utf8.count == 7, input.hasPrefix("#"), input.dropFirst().utf8.allSatisfy({
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }) { return input.uppercased() }
        case .text:
            if input.utf8.count <= 72, input.count <= DesignCatalog.textLimit,
               input.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0)
                   && !CharacterSet.newlines.contains($0) }) { return input }
        case .logo:
            if KitDecal.unpack(input) != nil { return input }
            fallthrough
        case .choice:
            if options.contains(input) { return input }
        }
        throw DesignError.invalid(key)
    }
}

enum DesignError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let key): return "Check the field “\(key)” against designer_catalog."
        }
    }
}

enum DesignCatalog {
    static let textLimit = 18
    static let sections = ["jersey", "rider", "bike"]
    private static let club: DesignField = {
        var f = DesignField.choice("clubBike", "Club frame", "Frames", ClubBike.allCases.map(\.rawValue))
        f.read = { $0.model.rawValue }
        f.write = { kit, value in kit.select(ClubBike(rawValue:value) ?? .terraRace) }
        return f
    }()

    private static let reward: DesignField = {
        var field = DesignField.choice("catalogueBike", "Catalogue bike", "Frames", CatalogueBike.allCases.map(\.rawValue))
        field.levels = Dictionary(uniqueKeysWithValues: CatalogueBike.allCases.map { ($0.rawValue, $0.level) })
        field.read = { $0.catalogueBike?.rawValue ?? "" }
        field.write = { kit, value in
            if let bike = CatalogueBike(rawValue: value) { kit.select(bike) }
            else if kit.catalogueBike != nil { kit.select(kit.model) }
        }
        return field
    }()

    private static let bonus: DesignField = {
        var field = DesignField.choice("bonusBike", "RSVE bonus bike", "Frames", ClubBike.allCases.map(\.rawValue))
        field.read = { $0.bonusBike?.rawValue ?? "" }
        field.write = { kit, value in
            if let bike = ClubBike(rawValue: value) { kit.select(bike, bonus: true) }
            else if kit.bonusBike != nil { kit.select(kit.model) }
        }
        return field
    }()

    static let base: [[DesignField]] = [
        [.base("jersey", "Jersey", \.jersey), .base("pattern", "Pattern", \.pattern)],
        [.base("skin", "Skin tone", \.skin), .base("build", "Build", \.build),
         .base("helmet", "Helmet", \.helmet), .base("shell", "Shell", \.shell),
         .base("shorts", "Shorts", \.shorts), .base("socks", "Socks", \.socks)],
        [club, reward, bonus, .base("frame", "Frame paint", \.frame), .base("bike", "Livery", \.bike),
         .base("wheels", "Wheelset", \.wheels)]
    ]
    static let buildFields = bikeFields + BikeCatalogue.extraFields
    static let custom = [jerseyFields, riderFields, buildFields]
    static let fields = sections.indices.flatMap { base[$0] + custom[$0] }
    private static let byKey = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0) })
    private static let overrides = [
        "jersey": ["jerseyColor"], "pattern": ["jerseyPattern"], "helmet": ["helmetColor"],
        "skin": ["skinColor"], "build": ["physique"], "socks": ["socksColor"], "shorts": ["shortsColor"],
        "frame": ["frameColor"], "wheels": ["frontWheel", "rearWheel"]
    ]

    static func describe(section: String?, level: Int, kit: RiderKit? = nil) -> [[String:Any]] {
        var result = [[String:Any]]()
        for i in sections.indices where section == nil || section == sections[i] {
            for field in base[i] + custom[i] {
                var info: [String:Any] = ["key":field.key, "label":field.label, "group":field.group,
                                         "section":sections[i], "kind":field.kind.rawValue]
                if !field.options.isEmpty { info["options"] = field.options }
                if field.kind == .text { info["maxLength"] = textLimit }
                if field.kind == .color { info["format"] = "#RRGGBB" }
                if field.kind == .logo { info["custom"] = "mask: + base64 of 32 × 32 bits, top row first, MSB first" }
                if !field.levels.isEmpty {
                    info["lockedUntilLevel"] = field.levels.filter { entry in
                        if i == 2, field.key != "catalogueBike", let kit {
                            return kit.partLevel(field, value: entry.key) > level
                        }
                        return entry.value > level
                    }
                }
                result.append(info)
            }
        }
        return result
    }

    static func values(_ kit: RiderKit) -> [String:String] {
        var result = kit.design ?? [:]
        for (key, value) in result { result[key] = canonicalOption(value, for:key) }
        for field in base.joined() { result[field.key] = field.read?(kit) }
        if kit.catalogueBike == nil { result["catalogueBike"] = nil }
        if kit.bonusBike == nil { result["bonusBike"] = nil }
        return result
    }

    /// Patches are atomic and order independent. Changing frame restores the stock build
    /// first. A specific part in the same patch always wins over a general wheelset.
    static func applying(_ changes: [String:String], to original: RiderKit) throws -> RiderKit {
        var kit = original
        let catalogue = try changes["catalogueBike"].map(reward.validated)
        let bonusBike = try changes["bonusBike"].map(bonus.validated)
        let frame = try changes["clubBike"].map(club.validated)
        if let catalogue, !catalogue.isEmpty {
            reward.write?(&kit, catalogue)
        } else if let bonusBike, !bonusBike.isEmpty {
            bonus.write?(&kit, bonusBike)
        } else if let frame {
            club.write?(&kit, frame)
        } else if let catalogue, kit.catalogueBike != nil {
            reward.write?(&kit, catalogue)
        } else if let bonusBike {
            bonus.write?(&kit, bonusBike)
        }
        for f in base.joined() where f.group != "Frames" {
            guard let raw = changes[f.key] else { continue }
            if f.key == "pattern", raw == RiderKit.Pattern.cycling1991.rawValue {
                // A complete jersey replaces the previous cut and prints. Explicit
                // changes in this same patch still win, including saved designs.
                for field in jerseyFields { kit.design?[field.key] = nil }
            }
            f.write?(&kit, try f.validated(raw))
            for key in overrides[f.key] ?? [] { kit.design?[key] = nil }
        }
        var values = kit.design ?? [:]
        for (key, value) in values where byKey[key]?.kind == .logo {
            values[key] = KitDecal.normalizedLogo(value)
        }
        for (key, raw) in changes {
            guard let f = byKey[key] else { throw DesignError.invalid(key) }
            guard f.write == nil else { continue }
            let value = try f.validated(canonicalOption(raw, for:key))
            values[key] = value.isEmpty ? nil : value
        }
        if kit.pattern == .cycling1991, values["jerseyPattern"] != nil {
            kit.pattern = .solid
        }
        kit.design = values.isEmpty ? nil : values
        return kit
    }

    fileprivate static func canonicalOption(_ value: String, for key: String) -> String {
        byKey[key]?.kind == .logo ? KitDecal.normalizedLogo(value) : bikeOption(value, for:key)
    }
}

extension RiderKit {
    static let cycling1991Look = [
        "catalogueBike": CatalogueBike.cycling1991.rawValue, "pattern": Pattern.cycling1991.rawValue,
        "helmetColor": "#202126", "helmetTrim": "#39FF14", "shortsColor": "#16171C", "lensColor": "#256339"
    ]
    static let cycling1991Jersey = [
        "jerseyColor": "#202126", "graphicColor": "#39FF14", "accentColor": "#E7EAF0",
        "collarColor": "#15161A", "hemColor": "#15161A", "zipColor": "#37383D",
        "sleeveLength": "Race", "cuffStyle": "Plain", "cuffColor": "#202126", "pocketStyle": "None"
    ]
    var jerseyRGB: UInt32 { designRGB("jerseyColor") ?? jersey.rgb }
    func designOverrideValue(_ key: String) -> String? {
        design?[key].map { DesignCatalog.canonicalOption($0, for: key) }
    }
    func designValue(_ key: String) -> String? {
        if let value = designOverrideValue(key) { return value }
        if customWheels != nil && (key == "frontWheel" || key == "rearWheel") { return nil }
        if pattern == .cycling1991, let value = Self.cycling1991Jersey[key] { return value }
        return catalogueBike?.stockParts[key]
    }
    func designRGB(_ key: String) -> UInt32? {
        guard let value = designValue(key), value.utf8.count == 7, value.first == "#" else { return nil }
        return UInt32(value.dropFirst(), radix:16)
    }
}

extension DesignCatalog {
    /// Curated starting points. Only the listed cosmetics change, never the rider's features, name or race number.
    static let presets: [String:[String:String]] = [
        "Apex": ["jerseyColor":"#172436","graphicColor":"#FF5B28","accentColor":"#FFEFA8","jerseyPattern":"Prism",
                 "sleeveColor":"#FF5B28","cuffColor":"#152030","cuffStyle":"Twin","jerseyLogo":"Peak",
                 "helmetColor":"#FF5B28","frameColor":"#151A26","frameAccent":"#FF5B28","framePattern":"Dash",
                 "groupset":"Larm Blue","frontWheel":"Kivaro D58","rearWheel":"Kivaro Wave 85","bars":"Aero",
                 "frameLogo":"Peak","logoColor":"#FF5B28","rimDecalColor":"#FFF4E6","hubColor":"#FF5B28"],
        "Aurora": ["jerseyColor":"#4833A9","graphicColor":"#1FE1CC","accentColor":"#B4FE42","jerseyPattern":"Pulse",
                   "sleeveColor":"#312366","cuffColor":"#1FE1CC","cuffStyle":"Tricolor","jerseyLogo":KitDecal.openballern,
                   "helmetColor":"#1FE1CC","frameColor":"#5837AF","frameAccent":"#22E2C6","framePattern":"Fade",
                   "groupset":"Baniyes Pura-Base","frontWheel":"Velune Arc 50/56","rearWheel":"Velune Arc 60/67",
                   "bars":"Gravel flare","frameLogo":KitDecal.openballern,"logoColor":"#B4FE42",
                   "hubColor":"#1FE1CC","rimDecalColor":"#76FFDE"],
        "Sunset": ["jerseyColor":"#862644","graphicColor":"#FF7449","accentColor":"#FFCF67","jerseyPattern":"Sunrise",
                   "sleeveColor":"#862644","cuffColor":"#FFCF67","cuffStyle":"Plain","jerseyLogo":"Sun",
                   "helmetColor":"#FFCF67","frameColor":"#FFCF67","frameAccent":"#D83455","framePattern":"Split",
                   "groupset":"Montelume Canto E","frontWheel":"Montelume Gale 55","rearWheel":"Montelume Gale 55",
                   "bars":"Compact","frameLogo":"Sun","logoColor":"#862644","hubColor":"#B73349","rimDecalColor":"#FFE8C5"]
    ]
}

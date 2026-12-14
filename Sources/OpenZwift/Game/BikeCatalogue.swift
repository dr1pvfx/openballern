import Foundation

/// The catalogue owns complete stock builds. A custom build uses the existing
/// frame builder and has no equipment level requirements.
enum CatalogueBike: String, CaseIterable, Identifiable, Codable {
    case ballern67, ballecernC420, kubeAttain, karkadiaBonanza, vanyonEndurance
    case orbezaTerra, bianziaInfinita, kubeCross, vayonGravelle, colnavaC64
    case sWerksAethos, kubeLitening, vanyonUltima, orbezaOrka, bianziaOltre
    case ironingBoard, sWerksTarmac, kubeAerium, cycling1991, vanyonAeroroad, orbezaOrkaAero
    case bianziaAquila, vanyonSpeedmax, sWerksShivver, colnavaV5, colnavaJ1RS

    enum Profile: Equatable {
        case classic, road, endurance, gravel, climbing, aero, timeTrial, cruiser, novelty

        var dragArea: Double {
            switch self {
            case .classic, .road, .endurance: 0.040
            case .gravel: 0.048
            case .climbing: 0.037
            case .aero: 0.030
            case .timeTrial: 0.025
            case .cruiser: 0.34
            case .novelty: 0.46
            }
        }
        var isNovelty: Bool { self == .cruiser || self == .novelty }
    }

    struct Spec {
        let name, detail: String
        let level: Int
        let base: ClubBike
        let profile: Profile
        let mass: Double
        let paint, accent: UInt32
        let drive: BikeGroupset.Model?
        let front, rear, tyre: String?
        let pattern: String

        init(_ name: String, _ detail: String, _ level: Int, _ base: ClubBike, _ profile: Profile,
             _ mass: Double, _ paint: UInt32, _ accent: UInt32, drive: BikeGroupset.Model? = nil,
             front: String? = nil, rear: String? = nil, tyre: String? = nil, pattern: String = "Split") {
            self.name = name
            self.detail = detail
            self.level = level
            self.base = base
            self.profile = profile
            self.mass = mass
            self.paint = paint
            self.accent = accent
            self.drive = drive
            self.front = front
            self.rear = rear ?? front
            self.tyre = tyre
            self.pattern = pattern
        }

        // These are reference road-ready builds, including pedals. Swapping
        // wheels, tyres and accessories applies the difference to this mass.
        var parts: [String: String] {
            var result = [
                "frameAccent": String(format: "#%06X", accent), "framePattern": pattern,
                "frameName": name, "bottles": "None", "bag": "None",
                "computer": "None", "guards": "None", "rimGraphics": "Blank"
            ]
            result["groupset"] = BikeGroupset.catalog.first { $0.model == drive }?.name
            result["frontWheel"] = front
            result["rearWheel"] = rear
            result["tyres"] = tyre
            switch profile {
            case .classic:
                result["brakes"] = "Rim caliper"
                result["fork"] = "Curved steel"
                result["stem"] = "Classic quill"
            case .aero, .timeTrial:
                result["fork"] = "Aero blade"
                result["seatpost"] = "Aero"
                result["stem"] = "Integrated"
                result["bars"] = profile == .timeTrial ? "TT extensions" : "Aero"
                result["brakes"] = "Disc 160"
            case .gravel:
                result["bars"] = "Gravel flare"
                result["brakes"] = "Disc 160"
            case .cruiser, .novelty:
                result["bars"] = "Flat"
            default:
                result["brakes"] = "Disc 160"
            }
            return result
        }
    }

    var id: String { rawValue }
    var name: String { spec.name }
    var level: Int { spec.level }
    private static let stock = Dictionary(uniqueKeysWithValues: allCases.map { bike in
        var parts = bike.spec.parts
        if bike == .cycling1991 {
            parts.merge([
                "frameName": "1991 CYCLING", "decalStyle": "Italic", "decalColor": "#39FF14",
                "topTubeName": "023", "topTubeColor": "#F4F6FA",
                "rimGraphics": "Bold", "rimName": "1991", "rimDecalColor": "#D6DAE1",
                "rimColor": "#191A20", "sidewallColor": "#111216",
                "spokes": "Carbon 16", "hubs": "Nightglass Silent", "hubColor": "#39FF14",
                "valveColor": "#39FF14", "chainColor": "#CED2D9", "crankColor": "#191A20",
                "pedals": "Nimvale Round Clip", "pedalColor": "#39FF14",
                "saddle": "Cervelle Slim", "tape": "Chevron", "tapeColor": "#191A20",
                "leverColor": "#CED2D9"
            ]) { _, finish in finish }
        }
        return (bike, parts)
    })
    var stockParts: [String: String] { Self.stock[self] ?? [:] }

    var spec: Spec {
        switch self {
        case .ballern67:
            .init("ballern67", "Steel team road · MiniShift 8 · rim brakes", 1, .retro, .classic,
                  9.7, 0x282731, 0xe83982, drive: .miniShift, pattern: "Split")
        case .ballecernC420:
            .init("ballecern-c420", "Carbon road · Tempo 105 mechanical · 28 mm", 10, .huso, .road,
                  8.6, 0x324565, 0xb9c7d7, drive: .tempo, tyre: "Veldran Road 28", pattern: "Dash")
        case .kubeAttain:
            .init("Kube Attayne AL", "Alloy endurance · tall front end", 15, .vanyon, .endurance,
                  9.5, 0x3c4651, 0xdb713d, drive: .tempo)
        case .karkadiaBonanza:
            .init("Karkadia Bonanza", "2.5 kg · banana seat · sails uphill slowly", 17, .muellrad, .cruiser,
                  2.5, 0xbd4730, 0xf3cb72, pattern: "Rings")
        case .vanyonEndurance:
            .init("Vanyon Endurans CF", "Carbon endurance · shallow all-road wheels", 19, .vanyon, .endurance,
                  8.4, 0x31343b, 0x79adb6, drive: .tempo, front: "Brinken Road 48", tyre: "Torven Road 32")
        case .orbezaTerra:
            .init("Orbeza Terral", "Carbon gravel · flared bar · 42 mm", 21, .terraRace, .gravel,
                  9.1, 0xa59564, 0x404c37, drive: .gravel, front: "Kivaro D40", tyre: "Torven Gravel 42")
        case .bianziaInfinita:
            .init("Bianzia Infinita", "Celeste endurance · curved stays", 24, .vanyon, .endurance,
                  8.3, 0x69c8b0, 0x24282c, drive: .current, front: "Velune Arc 39/43", tyre: "Veldran Road 28")
        case .kubeCross:
            .init("Kube Crossrace", "Cyclocross · high clearance · 38 mm", 27, .backroadAL, .gravel,
                  8.9, 0xd7d8d1, 0x3b5277, drive: .gravel, front: "Auvren Orbit 45", tyre: "Ravelle Gravel 38")
        case .vayonGravelle:
            .init("Vanyon Gravelle CFR", "Race gravel · deep down tube", 31, .brff, .gravel,
                  8.2, 0x343b32, 0xb7d77f, drive: .range, front: "Velune Arc 39/43", tyre: "Durvek Ridge 45")
        case .colnavaC64:
            .init("Colnava C64R", "Lugged carbon · classic Italian silhouette", 35, .ajcpt3, .classic,
                  8.1, 0x7d2637, 0xd9cdae, drive: .aria, front: "Montelume Drift 35/40", tyre: "Pavero Sprint 26")
        case .sWerksAethos:
            .init("S-Werks Aither", "Round carbon tubes · climbing build", 39, .huso, .climbing,
                  7.1, 0x655b55, 0xd7bba3, drive: .strata, front: "Orivane Ascent 34", tyre: "Cervelle Race 30")
        case .kubeLitening:
            .init("Kube Lytning AX", "Carbon aero · deep fork and stays", 43, .brff, .aero,
                  7.8, 0x252f35, 0xd8df68, drive: .strata, front: "Solvane Pace 60", tyre: "Veldran Road 28")
        case .vanyonUltima:
            .init("Vanyon Ultima CFR", "Low-stack climbing road · 30 mm", 47, .huso, .climbing,
                  7.0, 0x3d474e, 0xc3deed, drive: .pulse, front: "Velune Arc 39/43", tyre: "Cervelle Race 30")
        case .orbezaOrka:
            .init("Orbeza Orka OMX", "Compact climbing frame · slender stays", 51, .huso, .climbing,
                  6.9, 0x554160, 0xcaa7d8, drive: .pura, front: "Orivane Ascent 34", tyre: "Cervelle Race 30")
        case .bianziaOltre:
            .init("Bianzia Oltrex", "Deep head tube · sculpted aero road", 55, .brff, .aero,
                  7.6, 0x80cfbf, 0x293f47, drive: .aria, front: "Montelume Gale 55", tyre: "Veldran Road 28")
        case .ironingBoard:
            .init("Laundry Day Special", "Folding ironing board · upright drag", 58, .kubikes, .novelty,
                  16.8, 0xe5a25e, 0x804d3b, pattern: "Stripes")
        case .sWerksTarmac:
            .init("S-Werks Tarmak S8", "Dropped stays · tapered race front", 62, .huso, .aero,
                  7.1, 0xab3730, 0x25272a, drive: .blue, front: "Orivane Sprint 51/60", tyre: "Serevik Speed 30")
        case .kubeAerium:
            .init("Kube Aerion TT", "Wide fork stance · deep carbon wheels", 66, .brff, .timeTrial,
                  8.8, 0x44567b, 0x93d2de, drive: .strata, front: "Halvik Tri 55", rear: "Halvik Deep 60/90", tyre: "Pavero Sprint 26")
        case .cycling1991:
            .init("1991 Cycling", "Special edition · Halvik tri-spoke · Larm Blue", 67, .brff, .aero,
                  7.7, 0x202126, 0x39ff14, drive: .blue, front: "Halvik Tri 55", rear: "Halvik Deep 60/90",
                  tyre: "Serevik Speed 30", pattern: "Solid")
        case .vanyonAeroroad:
            .init("Vanyon Aeroroad CFR", "Broad tubes · integrated sprint cockpit", 70, .brff, .aero,
                  7.4, 0x303641, 0xd7dbe3, drive: .pura, front: "Tervik Aero 62/80", tyre: "Veldran Road 28")
        case .orbezaOrkaAero:
            .init("Orbeza Orka Air", "Kamm-tail carbon · deep fork", 74, .brff, .aero,
                  7.5, 0x813969, 0xfab29b, drive: .blue, front: "Islemere Tide 58/64", tyre: "Serevik Speed 30")
        case .bianziaAquila:
            .init("Bianzia Aquilone TT", "Seat-tube cutout · front tri-spoke", 79, .brff, .timeTrial,
                  8.5, 0x70cbb6, 0x172b32, drive: .canto, front: "Halvik Tri 55", rear: "Halvik Solid 77", tyre: "Pavero Sprint 26")
        case .vanyonSpeedmax:
            .init("Vanyon Speedmox TT", "Long reach · scalloped front · solid rear", 85, .brff, .timeTrial,
                  8.6, 0x353c47, 0xef9242, drive: .blue, front: "Kivaro Wave 85", rear: "Kivaro Solid", tyre: "Pavero Sprint 26")
        case .sWerksShivver:
            .init("S-Werks Shivver TT", "Deep beam · five-spoke front · solid rear", 90, .brff, .timeTrial,
                  9.0, 0x9a3449, 0xf0c4a5, drive: .blue, front: "Veyrik Five 60", rear: "Kivaro Solid", tyre: "Serevik Speed 30")
        case .colnavaV5:
            .init("Colnava V5R", "Light carbon race · slim drops", 95, .huso, .climbing,
                  6.9, 0xf0e9d8, 0xb5394e, drive: .canto, front: "Neralith Carbon 48", tyre: "Cervelle Race 30")
        case .colnavaJ1RS:
            .init("Colnava J1RS", "Flagship aero · split cockpit · dropped stays", 100, .brff, .aero,
                  7.3, 0x663760, 0xe5bd73, drive: .canto, front: "Islemere Tide 58/64", tyre: "Serevik Speed 30")
        }
    }
}

enum BikeCatalogue {
    enum Extra: CaseIterable {
        case aeroSocks, aeroBra, windbreak
        var name: String {
            switch self {
            case .aeroSocks: "Aero socks"
            case .aeroBra: "Aero bra"
            case .windbreak: "Windbreak"
            }
        }
        var level: Int {
            switch self {
            case .aeroSocks: 12
            case .aeroBra: 26
            case .windbreak: 32
            }
        }
    }

    static let extraFields: [DesignField] = [
        .choice("aeroSocks", "Aero socks", "Extras", ["Equipped"]),
        .choice("aeroBra", "Aero bra", "Extras", ["Equipped"]),
        .choice("windbreakDiameter", "Windbreak diameter (cm)", "Extras",
                Windbreak.diameters.dropFirst().map(String.init))
    ].map(assigningLevels)

    // The full-size wheels and premium electronic drivetrains are the late
    // rewards. Stock parts are bundled with each bike at its frame level.
    private static let wheels: [String: Int] = [
        "Kivaro D40": 23, "Kivaro D58": 38, "Kivaro Wave 85": 70,
        "Kivaro Solid": 82, "Velune Arc 39/43": 25, "Velune Arc 50/56": 36,
        "Velune Arc 60/67": 45, "Orivane Sprint 51/60": 54, "Orivane Ascent 34": 37,
        "Tervik Aero 62/80": 57, "Tervik Enduro 45": 28, "Montelume Gale 55": 50,
        "Montelume Drift 35/40": 24, "Halvik Deep 60/90": 61, "Halvik Tri 55": 64,
        "Halvik Solid 77": 76, "Baniyes Aero 50": 46, "Solvane Pace 60": 41,
        "Auvren Orbit 45": 14, "Auvren Track 30": 8, "Neralith Carbon 48": 83,
        "Cerivon Aero 65": 60, "Veyrik Five 60": 73, "Islemere Tide 58/64": 78,
        "Talvero Flux 52/63": 56, "Brinken Road 48": 20
    ]
    private static let tyres: [String: Int] = [
        "Veldran Road 28": 5, "Cervelle Race 30": 16, "Pavero Sprint 26": 11,
        "Torven Road 32": 6, "Mirevan Grip 28": 3, "Serevik Speed 30": 18,
        "Ravelle Gravel 38": 7, "Torven Gravel 42": 13, "Durvek Ridge 45": 18,
        "Tanvyr Trail 47": 22
    ]
    private static let driveLevels: [BikeGroupset.Model: Int] = [
        .pura: 48, .strata: 34, .tempo: 10,
        .gravel: 15, .blue: 59, .pulse: 40,
        .current: 20, .range: 29, .canto: 69,
        .aria: 33, .terra: 25, .five: 16,
        .track: 8, .miniShift: 1
    ]

    private static let drive = Dictionary(uniqueKeysWithValues: BikeGroupset.catalog.compactMap { part in
        driveLevels[part.model].map { (part.name, $0) }
    })

    static func assigningLevels(_ field: DesignField) -> DesignField {
        var item = field
        item.levels = levels(for: field.key, options: field.options)
        return item
    }

    private static func tiers(_ names: [String], _ values: [Int]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    static func levels(for key: String, options: [String]) -> [String: Int] {
        let levels: [Int]
        switch key {
        case "aeroSocks": return tiers(options, [Extra.aeroSocks.level])
        case "aeroBra": return tiers(options, [Extra.aeroBra.level])
        case "windbreakDiameter":
            return tiers(options, Array(repeating: Extra.windbreak.level, count: options.count))
        case "frontWheel", "rearWheel": return wheels.filter { options.contains($0.key) }
        case "tyres": return tyres
        case "groupset", "crankset", "derailleur": return drive
        case "fork": levels = [18, 4, 1, 21]
        case "seatpost": levels = [1, 13, 16, 19]
        case "spokes": levels = [1, 9, 12, 16, 42]
        case "hubs": levels = [34, 23, 29, 44, 13]
        case "cassette": levels = [2, 7, 15, 28]
        case "brakes": levels = [9, 6, 16, 1, 3]
        case "pedals": levels = [4, 11, 6, 23, 1]
        case "bars": levels = [1, 11, 5, 16, 27, 1, 55]
        case "stem": levels = [10, 1, 3, 12]
        case "tape": levels = [1, 2, 4, 6]
        case "saddle": levels = [3, 11, 16, 8, 6]
        case "computer": levels = [6, 13, 20, 1]
        case "bottles": levels = [1, 2, 1, 1]
        case "bag": levels = [1, 3, 4, 6, 1]
        case "lights": levels = [2, 1, 3, 1]
        case "guards": levels = [4, 2, 1]
        default: return [:]
        }
        return tiers(options, levels)
    }

    static func unlocks(at level: Int) -> [String] {
        let bikes = CatalogueBike.allCases.filter { $0.level == level }.map(\.name)
        let extras = Extra.allCases.filter { $0.level == level }.map(\.name)
        // The same wheel and drive choices appear in multiple positions.
        var seen = Set<String>()
        let parts = DesignCatalog.bikeFields.flatMap { field in
            field.options.filter { field.levels[$0] == level }.compactMap { option in
                let name: String
                switch field.key {
                case "frontWheel", "rearWheel", "groupset", "crankset", "derailleur", "tyres", "hubs":
                    name = option
                default:
                    name = "\(field.label) · \(option)"
                }
                return seen.insert(name).inserted ? name : nil
            }
        }
        return bikes + parts + extras
    }
}

struct Windbreak {
    /// Canopy diameter in metres, not its fabric surface area.
    static let diameters = [0, 15, 20, 25, 30, 35, 40, 45]
    let diameter: Int

    init(_ diameter: Int?) {
        let size = diameter ?? 0
        self.diameter = Self.diameters.contains(size) ? size : 0
    }

    var dragArea: Double {
        let radius = Double(diameter) / 200
        // Representative drag coefficient of a cup-like canopy.
        return 1.15 * .pi * radius * radius
    }
}

extension ClubBike {
    var builderName: String {
        switch self {
        case .terraRace: "Carbon gravel"
        case .stahlmaschine: "Utility steel"
        case .brff: "Aero gravel"
        case .backroadAL: "Alloy all-road"
        case .retro: "Classic steel road"
        case .wechsel: "Steel all-road"
        case .lavender: "Adventure steel"
        case .muellrad: "City single-speed"
        case .ajcpt3: "Lugged club road"
        case .vanyon: "Endurance road"
        case .huso: "Carbon race road"
        case .kubikes: "Compact step-through"
        case .zwiftRide: "Indoor frame"
        case .intec: "Steel randonneur"
        }
    }
}

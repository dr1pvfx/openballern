import Foundation

enum HubModel: String, CaseIterable, Sendable {
    case stock = "Stock"
    case chrisKing = "Crownline 72"
    case dtSwiss = "Tervik Star 36"
    case hope = "Echoforge 108"
    case onyx = "Nightglass Silent"
    case philWood = "Ironbark 40"
}

extension RiderKit {
    var hubModel: HubModel { designValue("hubs").flatMap(HubModel.init) ?? .stock }
}

/// Cosmetic component catalogue. Dimensions are for the game's stylized
/// silhouettes. Contact points and trainer behaviour always use the bike fit.
extension DesignCatalog {
    // Earlier kits stored component display names. Resolve them on read and
    // when applying a patch, so saved builds retain their parts.
    private static let legacyBikeOptions = [
        "Zipp 303": "Kivaro D40",
        "Zipp 404": "Kivaro D58",
        "Zipp 858": "Kivaro Wave 85",
        "Zipp Super-9": "Kivaro Solid",
        "ENVE SES 3.4": "Velune Arc 39/43",
        "ENVE SES 4.5": "Velune Arc 50/56",
        "ENVE SES 6.7": "Velune Arc 60/67",
        "Roval Rapide CLX II": "Orivane Sprint 51/60",
        "Roval Alpinist": "Orivane Ascent 34",
        "DT Swiss ARC 1100": "Tervik Aero 62/80",
        "DT Swiss ERC 1400": "Tervik Enduro 45",
        "Campagnolo Bora Ultra": "Montelume Gale 55",
        "Campagnolo Shamal": "Montelume Drift 35/40",
        "HED Jet": "Halvik Deep 60/90",
        "HED H3": "Halvik Tri 55",
        "HED Jet Disc": "Halvik Solid 77",
        "Shimano Dura-Ace C50": "Baniyes Aero 50",
        "Vision Metron 60": "Solvane Pace 60",
        "Mavic Cosmic": "Auvren Orbit 45",
        "Mavic Ellipse": "Auvren Track 30",
        "Lightweight Meilenstein": "Neralith Carbon 48",
        "Cadex Aero": "Cerivon Aero 65",
        "FFWD Five": "Veyrik Five 60",
        "Princeton Wake": "Islemere Tide 58/64",
        "Reserve 52/63": "Talvero Flux 52/63",
        "Hunt 48": "Brinken Road 48",
        "Continental GP 5000": "Veldran Road 28",
        "Vittoria Corsa": "Cervelle Race 30",
        "Pirelli P Zero": "Pavero Sprint 26",
        "Schwalbe Pro One": "Torven Road 32",
        "Michelin Power": "Mirevan Grip 28",
        "Specialized Turbo": "Serevik Speed 30",
        "Panaracer GravelKing": "Ravelle Gravel 38",
        "Schwalbe G-One": "Torven Gravel 42",
        "WTB Riddler": "Durvek Ridge 45",
        "Maxxis Rambler": "Tanvyr Trail 47",
        "Shimano Dura-Ace Di2": "Baniyes Pura-Base",
        "Shimano Ultegra Di2": "Baniyes Strata",
        "Shimano 105": "Baniyes Tempo 11",
        "Shimano GRX": "Baniyes Gravel 12",
        "SRAM RED AXS": "Larm Blue",
        "SRAM Force AXS": "Larm Pulse",
        "SRAM Rival AXS": "Larm Current",
        "SRAM XPLR": "Larm Range",
        "Campagnolo Super Record": "Montelume Canto E",
        "Campagnolo Record": "Montelume Aria",
        "Campagnolo Ekar": "Montelume Terra 13",
        "FSA K-Force": "Asterfold Five",
        "Sugino 75": "Norigra Track",
        "Chris King": "Crownline 72",
        "DT Swiss 240": "Tervik Star 36",
        "Hope Pro 5": "Echoforge 108",
        "Onyx Vesper": "Nightglass Silent",
        "Phil Wood": "Ironbark 40",
        "Look Keo": "Pavero Road Clip",
        "Shimano SPD-SL": "Baniyes Wide Clip",
        "Shimano SPD": "Baniyes Trail Clip",
        "Wahoo Speedplay": "Nimvale Round Clip",
        "Race Face Chester": "Ridgeform Flat",
        "Fizik Argo": "Faron Short",
        "Selle Italia SLR": "Cervelle Slim",
        "Specialized Power": "Serevik Wide",
        "Brooks B17": "Bracken Leather",
        "Prologo Dimension": "Solvane Compact",
        "Garmin Edge": "Navirun Tour",
        "Wahoo ELEMNT": "Nimvale Mono",
        "Hammerhead Karoo": "Cartovale Color",
    ]
    private static let renamedBikeFields: Set<String> = [
        "frontWheel", "rearWheel", "tyres", "groupset", "crankset", "derailleur",
        "hubs", "pedals", "saddle", "computer"
    ]

    static func bikeOption(_ value: String, for key: String) -> String {
        guard renamedBikeFields.contains(key) else { return value }
        return legacyBikeOptions[value] ?? value
    }

    static let bikeFields: [DesignField] = [
        .color("frameColor", "Frame paint", "Frame", 0x8246bf),
        .choice("framePattern", "Livery", "Frame", ["Solid", "Split", "Fade", "Stripes", "Dash", "Rings"]),
        .color("frameAccent", "Accent", "Frame", 0xff6441),
        .choice("fork", "Fork", "Frame", ["Aero blade", "Tapered", "Curved steel", "Suspension"]),
        .color("forkColor", "Fork paint", "Frame", 0x252c39),
        .choice("seatpost", "Seatpost", "Frame", ["Round", "Aero", "Dropper", "Suspension"]),
        .color("postColor", "Post finish", "Frame", 0x252c39),

        .text("frameName", "Down tube", "Decals"),
        .choice("decalStyle", "Type style", "Decals", ["Bold", "Italic", "Compact", "Blank"]),
        .color("decalColor", "Lettering", "Decals", 0xfff9e9),
        .logo("frameLogo", "Head badge", "Decals"),
        .color("logoColor", "Badge", "Decals", 0xffc234),
        .text("topTubeName", "Top tube", "Decals"),
        .color("topTubeColor", "Top text", "Decals", 0xfff9e9),

        .choice("frontWheel", "Front wheel", "Wheels", BikeRim.catalog.filter { !$0.disc }.map(\.name)),
        .choice("rearWheel", "Rear wheel", "Wheels", BikeRim.catalog.map(\.name)),
        .text("rimName", "Rim logo", "Wheels"),
        .text("frontRimName", "Front rim logo", "Wheels"),
        .text("rearRimName", "Rear rim logo", "Wheels"),
        .color("rimColor", "Rims", "Wheels", 0x202838),
        .color("rimDecalColor", "Rim logo color", "Wheels", 0xfff9e9),
        .choice("rimGraphics", "Graphics", "Wheels", ["Bold", "Stealth", "Twin rings", "Blank"]),
        .choice("tyres", "Tyres", "Wheels", BikeTyre.catalog.map(\.name)),
        .text("tyreName", "Tyre logo", "Wheels"),
        .color("sidewallColor", "Sidewalls", "Wheels", 0xd8ad6b),

        .choice("spokes", "Spokes", "Hubs", ["Classic 32", "Aero", "Radial 18", "Paired 24", "Carbon 16"]),
        .color("spokeColor", "Spoke finish", "Hubs", 0x65727c),
        .choice("hubs", "Hubs", "Hubs", HubModel.allCases.dropFirst().map(\.rawValue)),
        .text("hubName", "Hub logo", "Hubs"),
        .color("hubColor", "Hub shells", "Hubs", 0xde4638),
        .color("valveColor", "Valves", "Hubs", 0xffc234),

        .choice("groupset", "Groupset", "Drive", BikeGroupset.catalog.map(\.name)),
        .choice("crankset", "Crankset", "Drive", BikeGroupset.catalog.map(\.name)),
        .choice("derailleur", "Rear derailleur", "Drive", BikeGroupset.catalog.map(\.name)),
        .text("groupsetName", "Groupset logo", "Drive"),
        .text("crankName", "Crank logo", "Drive"),
        .text("derailleurName", "Derailleur logo", "Drive"),
        .choice("cassette", "Cassette", "Drive", ["11s · 11–30", "12s · 11–34", "12s · 10–44", "13s · 10–46"]),
        .color("cassetteColor", "Sprockets", "Drive", 0x8496a6),
        .color("crankColor", "Cranks", "Drive", 0x202838),
        .color("chainColor", "Chain", "Drive", 0xcfaf54),
        .choice("brakes", "Brakes", "Drive", ["Disc 140", "Disc 160", "Disc 180", "Rim caliper", "V-brake"]),
        .color("brakeColor", "Calipers", "Drive", 0xd03229),
        .choice("pedals", "Pedals", "Drive", ["Pavero Road Clip", "Baniyes Wide Clip", "Baniyes Trail Clip", "Nimvale Round Clip", "Ridgeform Flat"]),
        .color("pedalColor", "Pedal bodies", "Drive", 0xff6532),

        .choice("bars", "Handlebar", "Cockpit", ["Compact", "Aero", "Gravel flare", "Track", "Bullhorn", "Flat", "TT extensions"]),
        .choice("stem", "Stem", "Cockpit", ["Integrated", "Classic quill", "Forged", "Adjustable"]),
        .color("stemColor", "Bar and stem", "Cockpit", 0x252c39),
        .choice("tape", "Wrap", "Cockpit", ["Smooth", "Chevron", "Spiral", "Two tone"]),
        .color("hoodColor", "Hoods", "Cockpit", 0x12161f),
        .color("leverColor", "Levers", "Cockpit", 0x252c39),
        .color("tapeColor", "Bar tape", "Cockpit", 0x12161f),
        .choice("saddle", "Saddle", "Cockpit", ["Faron Short", "Cervelle Slim", "Serevik Wide", "Bracken Leather", "Solvane Compact"]),
        .color("saddleColor", "Saddle cover", "Cockpit", 0x181b24),

        .choice("computer", "Computer", "Gear", ["Navirun Tour", "Nimvale Mono", "Cartovale Color", "None"]),
        .choice("bottles", "Bottle cages", "Gear", ["Single", "Double", "Empty", "None"]),
        .color("bottleColor", "Bottles", "Gear", 0x4eedcf),
        .choice("bag", "Luggage", "Gear", ["Saddle roll", "Frame bag", "Bar bag", "Panniers", "None"]),
        .color("bagColor", "Bag fabric", "Gear", 0x374555),
        .choice("lights", "Lights", "Gear", ["Front", "Rear", "Front and rear", "None"]),
        .choice("guards", "Mudguards", "Gear", ["Full", "Clip-on", "None"]),

        .choice("underglow", "Underglow", "Cosmetics", BikeCosmetics.Glow.allCases.map(\.rawValue)),
        .choice("wirelessChain", "Wireless chain", "Cosmetics", ["Equipped"]),
        .choice("kidTrailer", "Kids’ bike trailer", "Cosmetics", ["Equipped"]),
        .choice("poolNoodle", "1.5 m pool noodle", "Cosmetics", ["Equipped"]),
        .choice("mudguardLook", "Mudguards", "Cosmetics", ["Full", "Clip-on", "Hidden"]),
        .choice("singleSpeedLook", "Single-speed look", "Cosmetics", ["Equipped"]),
        .choice("noBrakeLook", "Look Mum, No Brakes", "Cosmetics", ["Equipped"])
    ].map(BikeCatalogue.assigningLevels)
}

struct BikeRim {
    let name, word: String
    let front, rear, width, scallop: Float
    let blades: Int
    let disc: Bool
    let marks: Int
    let slant: Float
    let tint: UInt32

    init(_ name: String,_ word: String,_ front: Float,_ rear: Float,_ width: Float,
         marks: Int = 3, slant: Float = 0, scallop: Float = 0,
         blades: Int = 0, disc: Bool = false, tint: UInt32 = 0x202735) {
        self.name = name
        self.word = word
        self.front = front/1000
        self.rear = rear/1000
        self.width = width/2000
        self.marks = marks
        self.slant = slant
        self.scallop = scallop/1000
        self.blades = blades
        self.disc = disc
        self.tint = tint
    }

    static let catalog: [Self] = [
        .init("Kivaro D40","KIVARO",40,40,30,slant:0.18),
        .init("Kivaro D58","KIVARO",58,58,29,slant:0.18),
        .init("Kivaro Wave 85","KIVARO",82,85,31,slant:0.18,scallop:8),
        .init("Kivaro Solid","KIVARO",74,74,28,slant:0.18,disc:true),
        .init("Velune Arc 39/43","VELUNE",39,43,32,marks:4),
        .init("Velune Arc 50/56","VELUNE",50,56,32),
        .init("Velune Arc 60/67","VELUNE",60,67,30),
        .init("Orivane Sprint 51/60","ORIVANE",51,60,32,slant:0.23),
        .init("Orivane Ascent 34","ORIVANE",34,35,27,marks:4,slant:0.23),
        .init("Tervik Aero 62/80","TERVIK",62,80,27,marks:2,slant:0.16),
        .init("Tervik Enduro 45","TERVIK",45,45,29,marks:2,slant:0.16),
        .init("Montelume Gale 55","MONTELUME",55,55,28,marks:2,slant:0.22),
        .init("Montelume Drift 35/40","MONTELUME",35,40,30,slant:0.18),
        .init("Halvik Deep 60/90","HALVIK",60,90,27,slant:0.16),
        .init("Halvik Tri 55","HALVIK",55,55,27,slant:0.16,blades:3),
        .init("Halvik Solid 77","HALVIK",77,77,28,slant:0.16,disc:true),
        .init("Baniyes Aero 50","BANIYES",50,50,28,marks:2,slant:0.18),
        .init("Solvane Pace 60","SOLVANE",60,60,31,slant:0.24),
        .init("Auvren Orbit 45","AUVREN",45,45,26,slant:0.12),
        .init("Auvren Track 30","AUVREN",30,30,24,marks:4,tint:0x9ca5af),
        .init("Neralith Carbon 48","NERALITH",48,48,25,marks:2,slant:0.23),
        .init("Cerivon Aero 65","CERIVON",65,65,28,slant:0.23),
        .init("Veyrik Five 60","VEYRIK",60,60,29,marks:5,slant:0.19,blades:5),
        .init("Islemere Tide 58/64","ISLEMERE",58,64,30,marks:2,slant:0.15,scallop:11),
        .init("Talvero Flux 52/63","TALVERO",52,63,33,marks:2),
        .init("Brinken Road 48","BRINKEN",48,48,30,marks:4,slant:0.13)
    ]
}

struct BikeTyre {
    let name, word: String
    let width: Float
    let wall, logo: UInt32
    let knobby: Bool

    init(_ name: String,_ word: String,_ width: Float,_ wall: UInt32,_ logo: UInt32,_ knobby: Bool = false) {
        self.name = name
        self.word = word
        self.width = width/1000
        self.wall = wall
        self.logo = logo
        self.knobby = knobby
    }
    static let catalog: [Self] = [
        .init("Veldran Road 28","VELDRAN",28,0x262933,0xffbb39),
        .init("Cervelle Race 30","CERVELLE",30,0xe3bd81,0x181c25),
        .init("Pavero Sprint 26","PAVERO",26,0x191d24,0xffda28),
        .init("Torven Road 32","TORVEN",32,0xc08958,0x191d24),
        .init("Mirevan Grip 28","MIREVAN",28,0x243546,0xfff6d9),
        .init("Serevik Speed 30","SEREVIK",30,0x232433,0xf3513a),
        .init("Ravelle Gravel 38","RAVELLE",38,0xce8551,0x171719,true),
        .init("Torven Gravel 42","TORVEN",42,0x37302e,0xffdd94,true),
        .init("Durvek Ridge 45","DURVEK",45,0xc58a63,0x1e1b23,true),
        .init("Tanvyr Trail 47","TANVYR",47,0x26212c,0xff9a28,true)
    ]
}

struct BikeGroupset {
    enum Model: Hashable {
        case pura, strata, tempo, gravel, blue, pulse, current, range, canto, aria, terra, five, track, miniShift
    }

    enum Shift {
        case wired, wireless, thumb, thumbElectronic, mechanical

        var hasThumbPaddle: Bool { self == .thumb || self == .thumbElectronic }
        var hasMotor: Bool { self == .wired || self == .wireless || self == .thumbElectronic }
    }

    let model: Model
    let name, word: String
    let shift: Shift
    let arms, cogs: Int
    let color, spider: UInt32
    let wide: Bool
    let single: Bool

    init(_ model: Model,_ name: String,_ word: String, shift: Shift,
         _ arms: Int,_ cogs: Int,_ color: UInt32,_ spider: UInt32, wide: Bool = false, single: Bool = false) {
        self.model = model
        self.name = name
        self.word = word
        self.shift = shift
        self.arms = arms
        self.cogs = cogs
        self.color = color
        self.spider = spider
        self.wide = wide
        self.single = single
    }
    static let catalog: [Self] = [
        .init(.pura,"Baniyes Pura-Base","PURA-BASE",shift:.wired,4,12,0x151b26,0x233145,wide:true),
        .init(.strata,"Baniyes Strata","STRATA",shift:.wired,4,12,0x405169,0x637084,wide:true),
        .init(.tempo,"Baniyes Tempo 11","TEMPO",shift:.mechanical,4,11,0x202631,0x434d5b),
        .init(.gravel,"Baniyes Gravel 12","GRAVEL",shift:.mechanical,4,12,0x2d353b,0x141d2a,single:true),
        .init(.blue,"Larm Blue","LARM BLUE",shift:.wireless,8,12,0x303b4f,0xbbc5c6,wide:true),
        .init(.pulse,"Larm Pulse","LARM PULSE",shift:.wireless,8,12,0x342d4c,0x7d84a7),
        .init(.current,"Larm Current","LARM CURRENT",shift:.wireless,8,12,0x202635,0x323d48),
        .init(.range,"Larm Range","LARM RANGE",shift:.wireless,8,13,0x2e333f,0xb7c0c6,single:true),
        .init(.canto,"Montelume Canto E","CANTO E",shift:.thumbElectronic,4,13,0x141d2d,0x68585e),
        .init(.aria,"Montelume Aria","ARIA",shift:.thumb,5,12,0x1c2530,0x696b7c),
        .init(.terra,"Montelume Terra 13","TERRA 13",shift:.thumb,4,13,0x36404e,0x202934,single:true),
        .init(.five,"Asterfold Five","ASTERFOLD",shift:.mechanical,5,11,0x292c3b,0xbb3846,wide:true),
        .init(.track,"Norigra Track","NORIGRA",shift:.mechanical,5,10,0xc1cccf,0xdae2e1,single:true),
        .init(.miniShift,"MiniShift 8","MINISHIFT",shift:.mechanical,5,8,0x737781,0xc9cbd0)
    ]
}

extension RiderKit {
    var designerFlatBar: Bool {
        guard let bars = designValue("bars") else { return model.flatBar }
        return bars == "Flat"
    }

    func designerRim(rear: Bool) -> BikeRim? {
        guard let name = designValue(rear ? "rearWheel" : "frontWheel") else { return nil }
        return BikeRim.catalog.first { $0.name == name }
    }
    var designerTyre: BikeTyre? {
        let selected = designValue("tyres").flatMap { name in BikeTyre.catalog.first { $0.name == name } }
        guard let build = measuredBuild else { return selected }
        let width = build.tyreMM
        // The fit specifies casing width only. Use a smooth tread unless the
        // rider chooses a knobby tyre, for both rolling resistance and the mesh.
        return BikeTyre("Measured \(width) mm", selected?.word ?? "", Float(width),
                        selected?.wall ?? (model.tanWall ? 0xce9559 : 0x232b36), selected?.logo ?? 0xfff9e9,
                        selected?.knobby ?? false)
    }
    var designerGroupset: BikeGroupset? { drivePart("groupset") }
    func drivePart(_ key: String) -> BikeGroupset? {
        guard let name = designValue(key) ?? designValue("groupset") else { return nil }
        return BikeGroupset.catalog.first { $0.name == name }
    }
}

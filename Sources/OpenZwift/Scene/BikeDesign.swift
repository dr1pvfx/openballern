import Foundation

/// Cosmetic component catalogue. Dimensions are for the game's stylized
/// silhouettes. Contact points and trainer behaviour always use the bike fit.
extension DesignCatalog {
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
        .text("rimName", "Rim wordmark", "Wheels"),
        .color("rimColor", "Rims", "Wheels", 0x202838),
        .color("rimDecalColor", "Wheel logos", "Wheels", 0xfff9e9),
        .choice("rimGraphics", "Graphics", "Wheels", ["Bold", "Stealth", "Twin rings", "Blank"]),
        .choice("tyres", "Tyres", "Wheels", BikeTyre.catalog.map(\.name)),
        .color("sidewallColor", "Sidewalls", "Wheels", 0xd8ad6b),

        .choice("spokes", "Spokes", "Hubs", ["Classic 32", "Aero", "Radial 18", "Paired 24", "Carbon 16"]),
        .color("spokeColor", "Spoke finish", "Hubs", 0x65727c),
        .choice("hubs", "Hubs", "Hubs", ["Chris King", "DT Swiss 240", "Hope Pro 5", "Onyx Vesper", "Phil Wood"]),
        .color("hubColor", "Hub shells", "Hubs", 0xde4638),
        .color("valveColor", "Valves", "Hubs", 0xffc234),

        .choice("groupset", "Groupset", "Drive", BikeGroupset.catalog.map(\.name)),
        .choice("crankset", "Crankset", "Drive", BikeGroupset.catalog.map(\.name)),
        .choice("derailleur", "Rear derailleur", "Drive", BikeGroupset.catalog.map(\.name)),
        .choice("cassette", "Cassette", "Drive", ["11s · 11–30", "12s · 11–34", "12s · 10–44", "13s · 10–46"]),
        .color("cassetteColor", "Sprockets", "Drive", 0x8496a6),
        .color("crankColor", "Cranks", "Drive", 0x202838),
        .color("chainColor", "Chain", "Drive", 0xcfaf54),
        .choice("brakes", "Brakes", "Drive", ["Disc 140", "Disc 160", "Disc 180", "Rim caliper", "V-brake"]),
        .color("brakeColor", "Calipers", "Drive", 0xd03229),
        .choice("pedals", "Pedals", "Drive", ["Look Keo", "Shimano SPD-SL", "Shimano SPD", "Wahoo Speedplay", "Race Face Chester"]),
        .color("pedalColor", "Pedal bodies", "Drive", 0xff6532),

        .choice("bars", "Handlebar", "Cockpit", ["Compact", "Aero", "Gravel flare", "Track", "Bullhorn", "Flat"]),
        .choice("stem", "Stem", "Cockpit", ["Integrated", "Classic quill", "Forged", "Adjustable"]),
        .color("stemColor", "Bar and stem", "Cockpit", 0x252c39),
        .choice("tape", "Wrap", "Cockpit", ["Smooth", "Chevron", "Spiral", "Two tone"]),
        .color("hoodColor", "Hoods", "Cockpit", 0x12161f),
        .color("leverColor", "Levers", "Cockpit", 0x252c39),
        .color("tapeColor", "Bar tape", "Cockpit", 0x12161f),
        .choice("saddle", "Saddle", "Cockpit", ["Fizik Argo", "Selle Italia SLR", "Specialized Power", "Brooks B17", "Prologo Dimension"]),
        .color("saddleColor", "Saddle cover", "Cockpit", 0x181b24),

        .choice("computer", "Computer", "Gear", ["Garmin Edge", "Wahoo ELEMNT", "Hammerhead Karoo", "None"]),
        .choice("bottles", "Bottle cages", "Gear", ["Single", "Double", "Empty", "None"]),
        .color("bottleColor", "Bottles", "Gear", 0x4eedcf),
        .choice("bag", "Luggage", "Gear", ["Saddle roll", "Frame bag", "Bar bag", "Panniers", "None"]),
        .color("bagColor", "Bag fabric", "Gear", 0x374555),
        .choice("lights", "Lights", "Gear", ["Front", "Rear", "Front and rear", "None"]),
        .choice("guards", "Mudguards", "Gear", ["Full", "Clip-on", "None"])
    ]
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
        .init("Zipp 303","ZIPP",40,40,30,slant:0.18),
        .init("Zipp 404","ZIPP",58,58,29,slant:0.18),
        .init("Zipp 858","ZIPP",82,85,31,slant:0.18,scallop:8),
        .init("Zipp Super-9","ZIPP",74,74,28,slant:0.18,disc:true),
        .init("ENVE SES 3.4","ENVE",39,43,32,marks:4),
        .init("ENVE SES 4.5","ENVE",50,56,32),
        .init("ENVE SES 6.7","ENVE",60,67,30),
        .init("Roval Rapide CLX II","ROVAL",51,60,32,slant:0.23),
        .init("Roval Alpinist","ROVAL",34,35,27,marks:4,slant:0.23),
        .init("DT Swiss ARC 1100","DT SWISS",62,80,27,marks:2,slant:0.16),
        .init("DT Swiss ERC 1400","DT SWISS",45,45,29,marks:2,slant:0.16),
        .init("Campagnolo Bora Ultra","CAMPAGNOLO",55,55,28,marks:2,slant:0.22),
        .init("Campagnolo Shamal","SHAMAL",35,40,30,slant:0.18),
        .init("HED Jet","HED",60,90,27,slant:0.16),
        .init("HED H3","HED",55,55,27,slant:0.16,blades:3),
        .init("HED Jet Disc","HED",77,77,28,slant:0.16,disc:true),
        .init("Shimano Dura-Ace C50","DURA-ACE",50,50,28,marks:2,slant:0.18),
        .init("Vision Metron 60","VISION",60,60,31,slant:0.24),
        .init("Mavic Cosmic","MAVIC",45,45,26,slant:0.12),
        .init("Mavic Ellipse","MAVIC",30,30,24,marks:4,tint:0x9ca5af),
        .init("Lightweight Meilenstein","LIGHTWEIGHT",48,48,25,marks:2,slant:0.23),
        .init("Cadex Aero","CADEX",65,65,28,slant:0.23),
        .init("FFWD Five","FFWD",60,60,29,marks:5,slant:0.19,blades:5),
        .init("Princeton Wake","PRINCETON",58,64,30,marks:2,slant:0.15,scallop:11),
        .init("Reserve 52/63","RESERVE",52,63,33,marks:2),
        .init("Hunt 48","HUNT",48,48,30,marks:4,slant:0.13)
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
        .init("Continental GP 5000","CONTINENTAL",28,0x262933,0xffbb39),
        .init("Vittoria Corsa","VITTORIA",30,0xe3bd81,0x181c25),
        .init("Pirelli P Zero","PIRELLI",26,0x191d24,0xffda28),
        .init("Schwalbe Pro One","SCHWALBE",32,0xc08958,0x191d24),
        .init("Michelin Power","MICHELIN",28,0x243546,0xfff6d9),
        .init("Specialized Turbo","TURBO",30,0x232433,0xf3513a),
        .init("Panaracer GravelKing","GRAVELKING",38,0xce8551,0x171719,true),
        .init("Schwalbe G-One","SCHWALBE",42,0x37302e,0xffdd94,true),
        .init("WTB Riddler","WTB",45,0xc58a63,0x1e1b23,true),
        .init("Maxxis Rambler","MAXXIS",47,0x26212c,0xff9a28,true)
    ]
}

struct BikeGroupset {
    let name, word: String
    let arms, cogs: Int
    let color, spider: UInt32
    let wide: Bool
    let single: Bool

    init(_ name: String,_ word: String,_ arms: Int,_ cogs: Int,_ color: UInt32,_ spider: UInt32,
         wide: Bool = false, single: Bool = false) {
        self.name = name
        self.word = word
        self.arms = arms
        self.cogs = cogs
        self.color = color
        self.spider = spider
        self.wide = wide
        self.single = single
    }
    static let catalog: [Self] = [
        .init("Shimano Dura-Ace Di2","DURA-ACE",4,12,0x151b26,0x233145,wide:true),
        .init("Shimano Ultegra Di2","ULTEGRA",4,12,0x405169,0x637084,wide:true),
        .init("Shimano 105","105",4,11,0x202631,0x434d5b),
        .init("Shimano GRX","GRX",4,12,0x2d353b,0x141d2a,single:true),
        .init("SRAM RED AXS","RED",8,12,0x303b4f,0xbbc5c6,wide:true),
        .init("SRAM Force AXS","FORCE",8,12,0x342d4c,0x7d84a7),
        .init("SRAM Rival AXS","RIVAL",8,12,0x202635,0x323d48),
        .init("SRAM XPLR","XPLR",8,13,0x2e333f,0xb7c0c6,single:true),
        .init("Campagnolo Super Record","SUPER RECORD",4,13,0x141d2d,0x68585e),
        .init("Campagnolo Record","RECORD",5,12,0x1c2530,0x696b7c),
        .init("Campagnolo Ekar","EKAR",4,13,0x36404e,0x202934,single:true),
        .init("FSA K-Force","K-FORCE",5,11,0x292c3b,0xbb3846,wide:true),
        .init("Sugino 75","SUGINO",5,10,0xc1cccf,0xdae2e1,single:true)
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
        guard let name = designValue("tyres") else { return nil }
        return BikeTyre.catalog.first { $0.name == name }
    }
    var designerGroupset: BikeGroupset? { drivePart("groupset") }
    func drivePart(_ key: String) -> BikeGroupset? {
        guard let name = designValue(key) ?? designValue("groupset") else { return nil }
        return BikeGroupset.catalog.first { $0.name == name }
    }
}

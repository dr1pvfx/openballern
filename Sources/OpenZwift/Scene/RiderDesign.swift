import Foundation

extension DesignCatalog {
    static let jerseyFields: [DesignField] = [
        .color("jerseyColor", "Base fabric", "Colors", 0xff5322),
        .color("graphicColor", "Graphic", "Colors", 0xfff8ea),
        .color("accentColor", "Accent", "Colors", 0x4eedcf),
        .color("sleeveColor", "Sleeves", "Colors", 0xff5322),
        .color("cuffColor", "Cuffs", "Colors", 0xfff8ea),
        .color("collarColor", "Collar", "Colors", 0xfff8ea),

        .choice("jerseyPattern", "Graphic", "Cut", ["Divide", "Prism", "Pulse", "Raceway", "Sunrise", "Dots", "Plain"]),
        .choice("sleeveLength", "Sleeves", "Cut", ["Cap", "Race", "Elbow", "Long"]),
        .choice("cuffStyle", "Cuffs", "Cut", ["Plain", "Twin", "Tricolor"]),
        .choice("collarStyle", "Collar", "Cut", ["Crew", "High", "V-neck"]),
        .choice("sideStyle", "Side seams", "Cut", ["Piping", "Panels", "Ribs"]),

        .text("jerseyName", "Name", "Print"),
        .text("jerseyNumber", "Race number", "Print"),
        .text("chestName", "Chest name", "Print"),
        .logo("jerseyLogo", "Team logo", "Print"),
        .color("printColor", "Ink", "Print", 0xfffcf1),
        .choice("printPanel", "Backing", "Print", ["Light", "Dark", "None"]),
        .choice("printPlacement", "Placement", "Print", ["Back", "Chest", "Both"]),

        .choice("pocketStyle", "Pockets", "Details", ["Twin", "Single", "None"]),
        .color("pocketColor", "Pocket fabric", "Details", 0x152039),
        .choice("zipStyle", "Zipper", "Details", ["Half", "Quarter", "Hidden"]),
        .color("zipColor", "Zip tape", "Details", 0x101729),
        .color("hemColor", "Hem", "Details", 0x101729),
        .logo("sleeveLogo", "Sleeve logo", "Details")
    ]

    static let riderFields: [DesignField] = [
        .choice("physique", "Build", "Body", ["Slim", "Athletic", "Stocky", "Strong"]),
        .color("skinColor", "Skin tone", "Face", 0xd88755),
        .choice("faceShape", "Face", "Face", ["Round", "Angular", "Oval"]),
        .choice("nose", "Nose", "Face", ["Petite", "Broad", "Aquiline"]),
        .choice("expression", "Expression", "Face", ["Smile", "Focused", "Grin"]),
        .color("lipColor", "Lips", "Face", 0x73382d),
        .choice("freckles", "Freckles", "Face", ["Light", "Dense"]),
        .choice("cigarette", "Cigarette & ashtray", "Face", RiderCigarette.Style.allCases.map(\.rawValue)),

        .choice("hair", "Hair style", "Hair", ["Shaved", "Crop", "Curls", "Ponytail", "Braid", "Long", "Bun"]),
        .color("hairColor", "Hair", "Hair", 0x352331),
        .choice("beard", "Facial hair", "Hair", ["Stubble", "Moustache", "Goatee", "Full", "Long"]),
        .color("beardColor", "Facial hair color", "Hair", 0x352331),
        .choice("browStyle", "Brows", "Hair", ["Slim", "Thick", "Arched"]),
        .color("helmetColor", "Helmet", "Hair", 0xff5322),
        .logo("helmetLogo", "Helmet logo", "Hair"),
        .color("helmetTrim", "Helmet markings", "Hair", 0xfff8ea),

        .choice("glasses", "Glasses", "Eyewear", ["None", "Shield", "Round", "Sport"]),
        .color("lensColor", "Lenses", "Eyewear", 0x1465a5),
        .color("eyewearColor", "Eyeglass frames", "Eyewear", 0x101729),
        .color("eyeColor", "Eyes", "Eyewear", 0x47716a),
        .choice("eyeStyle", "Eye shape", "Eyewear", ["Open", "Narrow", "Upturned"]),
        .color("strapColor", "Helmet strap", "Eyewear", 0x101729),

        .color("shortsColor", "Shorts", "Kit", 0x152039),
        .color("socksColor", "Socks", "Kit", 0xfff8ea),
        .choice("sockHeight", "Sock height", "Kit", ["Ankle", "Mid", "Tall"]),
        .choice("gloveStyle", "Gloves", "Kit", ["Bare", "Half", "Full"]),
        .color("gloveColor", "Glove color", "Kit", 0x101729),
        .color("shoeColor", "Shoes", "Kit", 0xfffcf1),
        .choice("shoeStyle", "Closure", "Kit", ["Straps", "Laces"])
    ]
}

extension RiderMesh {
    func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
        func channel(_ shift: Int) -> UInt32 {
            let from = Float((a >> shift) & 255), to = Float((b >> shift) & 255)
            return UInt32(from + (to - from) * t) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    func contrast(_ rgb: UInt32) -> UInt32 {
        let red = (rgb >> 16) & 255, green = (rgb >> 8) & 255, blue = rgb & 255
        return red * 299 + green * 587 + blue * 114 > 144000 ? ink : pearl
    }
}

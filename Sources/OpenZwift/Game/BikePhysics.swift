enum RoadSurface: String, CaseIterable, Codable, Sendable {
    case paved, hardpack, loose
}

/// Estimates for a complete in-game build, independent of paint, logos and price.
/// Stock masses include the original wheels, so only wheel *differences* change mass.
struct BikePhysics: Equatable, Sendable {
    let mass: Double          // kg, without rider
    let rotatingMass: Double  // extra kg equivalent for acceleration only
    let efficiency: Double    // crank to rear hub, applied only to pedal power
    let dragArea: Double
    private let tyres: Tyres
    private let novelty: Bool

    init(kit: RiderKit) {
        let model = kit.model
        let catalogue = kit.catalogueBike?.spec
        var stockKit = kit
        stockKit.design = nil
        stockKit.factoryWheels = true
        let stock = Tyres(model: model, custom: stockKit.designerTyre)
        let fitted = Tyres(model: model, custom: kit.designerTyre)
        var delta = 0.0, inertia = 0.0, aero = 0.0
        for rear in [false, true] {
            let original = Wheel(model: model, kit: stockKit, tyre: stock, rear: rear)
            let wheel = Wheel(model: model, kit: kit, tyre: fitted, rear: rear)
            delta += wheel.mass - original.mass
            inertia += wheel.equivalent
            aero += wheel.dragArea - original.dragArea
        }
        mass = kit.measuredBuild?.kg ?? ((catalogue?.mass ?? Self.dryMass(model)) + Self.accessories(kit) + delta)
        rotatingMass = inertia
        tyres = fitted
        novelty = catalogue?.profile.isNovelty == true
        dragArea = (catalogue?.profile.dragArea ?? 0.040) + aero
            - (kit.wears(.aeroSocks) ? 0.0015 : 0) - (kit.wears(.aeroBra) ? 0.001 : 0)
        // Dahmen et al. use 0.975 for chain transmission. Allow slightly less
        // loss with a straight single-speed chain and no derailleur pulleys.
        // https://www.uni-konstanz.de/mmsp/pubsys/publishedFiles/DaBySa09.pdf
        efficiency = model.singleSpeed ? 0.98 : 0.975
    }

    func rolling(on surface: RoadSurface) -> Double {
        if novelty { return 0.060 }
        switch surface {
        case .paved: return tyres.paved
        case .hardpack: return tyres.hardpack
        case .loose: return tyres.loose
        }
    }

    // Representative complete builds with pedals, before detachable gear.
    // Both special adaptations assume rideable outdoor equivalents.
    private static func dryMass(_ model: ClubBike) -> Double {
        switch model {
        case .terraRace: return 8.5
        case .stahlmaschine: return 10.1
        case .brff: return 8.4
        case .backroadAL: return 9.8
        case .retro: return 10.4
        case .wechsel: return 9.5
        case .lavender: return 10.9
        case .muellrad: return 12.5
        case .ajcpt3: return 8.8
        case .vanyon: return 8.8
        case .huso: return 8.1
        case .kubikes: return 9.0
        case .zwiftRide: return 10.5
        case .intec: return 13.0
        }
    }

    // Match the stock loadouts in BikeEquipment. Half-litre bottles, a
    // basic repair kit in small bags and a light touring load in panniers.
    private static func accessories(_ kit: RiderKit) -> Double {
        let model = kit.model
        var kg = 0.0
        switch kit.designValue("bottles") {
        case "Single": kg += 0.55
        case "Double": kg += 1.10
        case nil where !model.flatBar && ![.ajcpt3, .retro, .zwiftRide].contains(model):
            kg += model == .huso || model == .vanyon ? 0.55 : 1.10
        default: break
        }
        switch kit.designValue("bag") {
        case "Panniers": kg += 2.5
        case "Frame bag", "Bar bag": kg += 0.5
        case "Saddle roll": kg += 0.35
        case nil where model == .terraRace: kg += 0.35
        case nil where model == .intec: kg += 2.5
        case nil where model == .stahlmaschine: kg += 0.5
        default: break
        }
        let guards = kit.designValue("guards")
        if guards == "Full" || (guards == nil && [.intec, .stahlmaschine, .muellrad].contains(model)) {
            kg += 0.45
        } else if guards == "Clip-on" { kg += 0.2 }
        let computer = kit.designValue("computer")
        let stockComputer = [.brff, .terraRace, .ajcpt3, .wechsel, .vanyon].contains(model)
        if computer == nil ? stockComputer : computer != "None" { kg += 0.1 }
        if let lights = kit.designValue("lights"), lights != "None" {
            kg += lights == "Front and rear" ? 0.2 : 0.1
        }
        if kit.designValue("fork") == "Suspension" { kg += 0.8 }
        return kg
    }

    private struct Tyres: Equatable, Sendable {
        let width, mass, paved, hardpack, loose: Double

        init(model: ClubBike, custom: BikeTyre?) {
            let mm = Int(((custom?.width ?? model.tyre) * 1000).rounded())
            width = Double(mm) / 1000
            let tread = custom?.knobby ?? (mm >= 38)
            // Per tyre incl. tube or sealant. Crr presets assume sensible pressure
            // for each surface. Loose ground adds deformation and sinkage losses.
            // Broad reference range, Steyn & Warnich, Table 2
            // https://repository.up.ac.za/bitstream/handle/2263/42518/Steyn_Comparison_2014.pdf
            switch (tread, mm) {
            case (false, ...28): (mass, paved, hardpack, loose) = (0.32, 0.0040, 0.0100, 0.026)
            case (false, ...32): (mass, paved, hardpack, loose) = (0.36, 0.0040, 0.0085, 0.022)
            case (false, _):     (mass, paved, hardpack, loose) = (0.44, 0.0050, 0.0080, 0.019)
            case (true, ...42):  (mass, paved, hardpack, loose) = (0.52, 0.0055, 0.0070, 0.016)
            case (true, ...48):  (mass, paved, hardpack, loose) = (0.63, 0.0065, 0.0070, 0.013)
            default:             (mass, paved, hardpack, loose) = (0.85, 0.0080, 0.0090, 0.012)
            }
        }
    }

    private struct Wheel {
        let mass, equivalent, dragArea: Double

        init(model: ClubBike, kit: RiderKit?, tyre: Tyres, rear: Bool) {
            let rim = kit?.designerRim(rear: rear)
            let style = kit?.customWheels
            let stock = rim == nil && style == nil
            let alloy = stock && [.retro, .stahlmaschine, .muellrad, .kubikes, .intec].contains(model)
            let disc = rear && (rim?.disc ?? (style == .disc || (stock && model == .zwiftRide)))
            let bladed = rim.map { $0.blades > 0 } ?? (style == .tri || style == .disc)
            let depth: Double
            if let rim {
                depth = Double(rear ? rim.rear : rim.front)
            } else {
                switch style {
                case .light: depth = 0.023
                case .deep: depth = 0.061
                case .tri, .disc: depth = 0.052
                case nil: depth = Double(model.rimDepth)
                }
            }
            // Small axial adjustments for deep rims and a filled rear wheel.
            // Stock frame CdA includes its own wheels. Crosswind stability is
            // outside this adjustment and a deeper wheel is usually heavier.
            dragArea = -min(0.005, depth * 0.057) - (disc ? 0.003 : 0)
            let spokes: Double
            switch kit?.designValue("spokes") {
            case "Classic 32": spokes = 32
            case "Aero": spokes = 20
            case "Radial 18": spokes = 18
            case "Paired 24": spokes = 24
            case "Carbon 16": spokes = 16
            default: spokes = alloy ? 32 : (rear || model.discBrakes ? 24 : 20)
            }
            // Approximate rim and tyre as hoops, spokes as radial rods and
            // a filled wheel as a uniform disc. Hub hardware stays in dryMass.
            let radius = Double(model.fit.wheelRadius)
            let scale = model == .kubikes ? 0.7 : 1.0
            let rimKg = alloy ? 0.52 : 0.30 + 3 * depth
            let innerKg = disc ? 0.35 : (bladed ? 0.24 : spokes * 0.005)
            mass = scale * (rimKg + tyre.mass + innerKg)
            let bead = radius - 0.9 * tyre.width
            let tyreRadius = radius - 0.45 * tyre.width
            let rimRadius = bead - 0.5 * depth
            let innerRadius = bead - depth
            let innerI = innerKg * innerRadius * innerRadius / (disc ? 2 : 3)
            let moment = tyre.mass * tyreRadius * tyreRadius + rimKg * rimRadius * rimRadius + innerI
            // Translational equivalent of rotational energy (Martin et al.)
            // https://collections.lib.utah.edu/dl_files/b4/8e/b48ef26086091662c561e673d7bd990d77868437.pdf
            equivalent = scale * moment / (radius * radius)
        }
    }
}

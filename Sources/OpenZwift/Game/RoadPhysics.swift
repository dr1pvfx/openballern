import Foundation

enum SpeedPreset: String, CaseIterable, Codable {
    case virtualRacing, realistic

    var name: String {
        switch self {
        case .virtualRacing: "Virtual Racing"
        case .realistic: "Realistic"
        }
    }
}

/// Local calibration. Nil numeric values follow the equipped bike and rider.
/// Road surface is a rider selection since a GPX alone doesn't specify it.
struct SpeedSettings: Codable, Equatable {
    enum Position: String, CaseIterable, Codable {
        case automatic = "Auto", upright = "Upright", hoods = "Hoods", drops = "Drops", aero = "Aero"

        // Combined rider + bike area in m² for the reference 178 cm / 75 kg fit.
        fileprivate var reference: Double {
            switch self {
            case .automatic, .hoods: return 0.32
            case .upright: return 0.40
            case .drops: return 0.29
            case .aero: return 0.25
            }
        }
    }

    enum PowerMeter: String, CaseIterable, Codable {
        case hub = "Trainer / hub", crank = "Pedals / crank"
    }

    var position = Position.automatic
    var surface = RoadSurface.paved
    var meter = PowerMeter.hub
    var bikeKg: Double?
    var cda: Double?
    var crr: Double?

    static let bikeRange = 4.0...60.0
    static let dragRange = 0.12...1.20
    static let rollingRange = 0.001...0.080

    var valid: Bool {
        (bikeKg.map(Self.bikeRange.contains) ?? true) &&
        (cda.map(Self.dragRange.contains) ?? true) &&
        (crr.map(Self.rollingRange.contains) ?? true)
    }
}

/// Frozen when the ride starts. Swapping kit in the middle of a recorded
/// effort cannot change its mass, kinetic energy, drag or power reference.
struct SpeedModel {
    let mass, bikeKg, rotatingMass, cda, crr, efficiency: Double
    let preset: SpeedPreset
    let usesRacingTyres: Bool
    let position: SpeedSettings.Position
    let meter: SpeedSettings.PowerMeter
    let surface: RoadSurface
    let tyre: String
    let windbreak: Windbreak
    private let noveltyDrag: Double

    init(rider: Rider, source: RideInput) {
        let kit = rider.kit ?? .standard
        let equipment = BikePhysics(kit:kit)
        let settings = rider.speedSettings ?? SpeedSettings()
        preset = rider.speedPreset ?? .virtualRacing
        let profile = kit.catalogueBike?.spec.profile
        let automatic: SpeedSettings.Position = if kit.designValue("bars") == "TT extensions" {
            .aero
        } else {
            kit.designerFlatBar ? .upright : .hoods
        }
        position = settings.position == .automatic ? automatic : settings.position
        surface = settings.surface
        tyre = kit.designerTyre?.name ?? "Stock \(Int((kit.model.tyre * 1000).rounded())) mm"
        bikeKg = settings.bikeKg ?? equipment.mass
        mass = rider.weight + bikeKg
        rotatingMass = equipment.rotatingMass
        // A measured CdA already includes the bicycle, position and rider.
        // Only the rider portion of an automatic estimate scales with shape.
        let bicycleArea = 0.04
        let size = position.riderAreaScale(rider)
        // Fit the solo road benchmarks with a gentler size curve around the
        // same reference rider. Leave gravity, wheel inertia and watts alone.
        // https://zwiftinsider.com/wkg-tests/
        let racing = preset == .virtualRacing && profile?.isNovelty != true
        let scale = racing ? sqrt(size) : size
        let estimated = equipment.dragArea + (position.reference - bicycleArea) * scale
        // A common road tyre on virtual tarmac. Unpaved surfaces still
        // use the fitted tyres. Explicit calibration wins in either mode.
        usesRacingTyres = racing && surface == .paved && settings.crr == nil
        let rolling = usesRacingTyres ? 0.004 : equipment.rolling(on: surface)
        if profile?.isNovelty == true {
            cda = max(settings.cda ?? estimated, estimated)
            crr = max(settings.crr ?? rolling, rolling)
            // Exaggerated bodywork is a challenge modifier, even on a
            // tailwind descent where signed drag can otherwise add speed.
            noveltyDrag = max(0, cda - 0.25)
        } else {
            cda = settings.cda ?? estimated
            crr = settings.crr ?? rolling
            noveltyDrag = 0
        }
        windbreak = kit.windbreak
        // The demo generates pedal power. A KICKR measures downstream of
        // the chain, so its reported watts must not lose chain power again.
        meter = source == .demo ? .crank : settings.meter
        efficiency = meter == .hub ? 1 : equipment.efficiency
    }

    func load(grade: Double, air: RoadAir = .standard, draftReduction: Double = 0) -> RoadLoad {
        RoadLoad(mass:mass, rotatingMass:rotatingMass, grade:grade, cda:cda-noveltyDrag,
                 crr:crr, air:air, draftReduction:draftReduction, windbreakCda:windbreak.dragArea, noveltyCda:noveltyDrag)
    }

    /// The positive equilibrium on a uniform road. Used for the settings
    /// comparison only. Live rides integrate speed, including coasting.
    func steadySpeed(watts: Double, grade: Double, air: RoadAir = .standard) -> Double {
        let road = load(grade:grade,air:air)
        let wheel = max(0, watts) * efficiency
        if road.total(at:0) >= road.traction { return 0 }
        var lo = 0.0, hi = 128.0
        for _ in 0..<45 {
            let v = (lo + hi) / 2
            if road.total(at:v)*v < wheel { lo = v } else { hi = v }
        }
        return (lo + hi) / 2
    }
}

extension RoadAir {
    init(elevation: Double, weather: RideWeather?, heading: Double) {
        if let weather {
            // Local surface pressure already reflects elevation. Forecast
            // winds are at 10 m. Approximate exposure at 2 m on open ground.
            let vector = weather.components(heading:heading)
            self.init(density:weather.density, head:vector.head * 0.75, cross:vector.cross * 0.75,
                      wetCrr:weather.wetRollingResistance)
        } else {
            // ISA troposphere, dry air at 15 °C at sea level.
            let altitude = min(9000,max(-500,elevation))
            self.init(density:1.225 * pow(1 - 0.0065*altitude / 288.15, 4.25588))
        }
    }
}

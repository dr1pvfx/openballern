import Foundation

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
    let position: SpeedSettings.Position
    let meter: SpeedSettings.PowerMeter
    let surface: RoadSurface
    let tyre: String

    init(rider: Rider, source: RideInput) {
        let kit = rider.kit ?? .standard
        let equipment = BikePhysics(kit:kit)
        let settings = rider.speedSettings ?? SpeedSettings()
        position = settings.position == .automatic ? (kit.designerFlatBar ? .upright : .hoods) : settings.position
        surface = settings.surface
        tyre = kit.designerTyre?.name ?? "Stock \(Int((kit.model.tyre * 1000).rounded())) mm"
        bikeKg = settings.bikeKg ?? equipment.mass
        mass = rider.weight + bikeKg
        rotatingMass = equipment.rotatingMass
        // Du Bois area proportions as a bounded size proxy. A measured CdA
        // already includes the bicycle, clothing, position and rider size.
        let height = Double(rider.bodyProfile?.height ?? 178)
        let scale = pow(rider.weight / 75, 0.425) * pow(height / 178, 0.725)
        cda = settings.cda ?? (0.04 + (position.reference - 0.04) * min(1.85, max(0.55, scale)))
        crr = settings.crr ?? equipment.rolling(on:surface)
        // The demo generates pedal power. A KICKR measures downstream of
        // the chain, so its reported watts must not lose chain power again.
        meter = source == .demo ? .crank : settings.meter
        efficiency = meter == .hub ? 1 : equipment.efficiency
    }

    func load(grade: Double, air: RoadAir = .standard, drafting: Bool = false) -> RoadLoad {
        RoadLoad(mass:mass, rotatingMass:rotatingMass, grade:grade, cda:cda,
                 crr:crr, air:air, drafting:drafting)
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

struct RoadAir {
    let density, head, cross, wetCrr: Double
    static let standard = RoadAir(density:1.225)

    init(density: Double, head: Double = 0, cross: Double = 0, wetCrr: Double = 0) {
        self.density = density
        self.head = head
        self.cross = cross
        self.wetCrr = wetCrr
    }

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

/// SI units throughout. Positive forces oppose travel. Based on the road
/// cycling power balance of Martin et al. (1998), with signed vector drag.
struct RoadLoad {
    let gravity, rolling, traction, inertialMass: Double
    let air: RoadAir
    private let dragFactor, alongWind, otherWindSquared: Double

    init(mass: Double, rotatingMass: Double, grade: Double, cda: Double, crr: Double,
         air: RoadAir, drafting: Bool = false) {
        self.air = air
        let slope = grade / 100
        let cosine = 1 / hypot(1, slope)
        let normal = mass * 9.80665 * cosine
        gravity = normal * slope
        rolling = normal * (crr + air.wetCrr)
        inertialMass = mass + rotatingMass
        // Limit the wheel force only at launch and very low speed, where
        // P/v is singular. Scale with available normal load and conditions.
        traction = normal * (air.wetCrr > 0 ? 0.35 : 0.5)
        dragFactor = 0.5 * air.density * cda * (drafting ? 0.78 : 1)
        alongWind = air.head * cosine
        let vertical = alongWind * slope
        otherWindSquared = air.cross*air.cross + vertical*vertical
    }

    func drag(at speed: Double) -> Double {
        let axial = speed + alongWind
        return dragFactor * axial * sqrt(axial*axial + otherWindSquared)
    }

    func bearings(at speed: Double) -> Double { 0.091 + 0.0087*speed }
    func total(at speed: Double) -> Double { gravity + rolling + drag(at:speed) + bearings(at:speed) }

    struct Step {
        let speed, meters: Double
        var brakeWatts = 0.0
    }

    /// Implicit midpoint work balance. With u = (v0 + v1) / 2, the kinetic
    /// energy change is M*(v1-v0)*u. Solve the power term analytically, then
    /// iterate only the smooth velocity-dependent drag and bearing forces.
    func step(speed v: Double, wheelWatts power: Double, seconds dt: Double) -> Step {
        guard dt > 0 else { return Step(speed:v, meters:0) }
        // A gust cannot start an idle rider. Gravity can still start a descent.
        if v == 0, power <= 0, gravity + rolling + bearings(at:0) >= 0 {
            return Step(speed:0, meters:0)
        }
        let k = dt / (2 * inertialMass)
        func advance(_ at: Double, _ scale: Double) -> Double {
            let b = v - scale * total(at:at)
            if power <= 0 { return b }
            let root = sqrt(b*b + 4*scale*power)
            let powered = b < 0 ? (2*scale*power) / (root-b) : (b+root)*0.5
            return min(powered, b + scale*traction)
        }
        var u = v
        for _ in 0..<5 {
            let next = advance(u,k)
            if abs(next-u) < 1e-10 { u = next; break }
            u = max(0,next)
        }
        // At a crawl on a steep climb the P/v response time can fall
        // below half a step. Backward Euler then approaches equilibrium
        // monotonically instead of oscillating across it on every tick.
        if power > 0 && u*u < k*power && u*traction > power {
            var end = u
            for _ in 0..<3 { end = max(0,advance(end,2*k)) }
            return Step(speed:end, meters:0.5*(v+end)*dt)
        }
        if 2*u <= v {
            // Resolve a stop partway through this interval.
            let net = total(at:v*0.5) - (power > 0 ? traction : 0)
            let stop = net > 0 ? min(dt,inertialMass * v / net) : dt
            return Step(speed:0, meters:0.5 * v * stop)
        }
        return Step(speed:2*u-v, meters:u*dt)
    }
}

#if os(WASI)
import WASILibc
#else
import Foundation
#endif

struct RoadAir {
    let density, head, cross, wetCrr: Double
    static let standard = RoadAir(density:1.225)

    init(density: Double, head: Double = 0, cross: Double = 0, wetCrr: Double = 0) {
        self.density = density
        self.head = head
        self.cross = cross
        self.wetCrr = wetCrr
    }
}

/// SI units throughout. Positive forces oppose travel. Based on the road
/// cycling power balance of Martin et al. (1998), with signed vector drag.
struct RoadLoad {
    let gravity, rolling, wetRolling, traction, inertialMass: Double
    let air: RoadAir
    private let dragFactor, windbreakFactor, rearwardDragFactor, alongWind, otherWindSquared: Double

    init(mass: Double, rotatingMass: Double, grade: Double, cda: Double, crr: Double,
         air: RoadAir, draftReduction: Double = 0, windbreakCda: Double = 0, noveltyCda: Double = 0) {
        self.air = air
        let slope = grade / 100
        let cosine = 1 / hypot(1, slope)
        let normal = mass * 9.80665 * cosine
        gravity = normal * slope
        wetRolling = normal * air.wetCrr
        rolling = normal * crr + wetRolling
        inertialMass = mass + rotatingMass
        // Limit the wheel force only at launch and very low speed, where
        // P/v is singular. Scale with available normal load and conditions.
        traction = normal * (air.wetCrr > 0 ? 0.35 : 0.5)
        dragFactor = 0.5 * air.density * cda * (1 - min(1, max(0, draftReduction)))
        windbreakFactor = 0.5 * air.density * windbreakCda
        rearwardDragFactor = windbreakFactor + 0.5 * air.density * noveltyCda
        alongWind = air.head * cosine
        let vertical = alongWind * slope
        otherWindSquared = air.cross*air.cross + vertical*vertical
    }

    func effectiveCdA(at speed: Double) -> Double {
        2 * (dragFactor + (speed + alongWind > 0 ? rearwardDragFactor : 0)) / air.density
    }

    func drag(at speed: Double) -> Double {
        let axial = speed + alongWind
        // The tether only pulls backward. Once the apparent wind reverses,
        // the trailing canopy collapses and cannot push the bicycle.
        let factor = dragFactor + (axial > 0 ? rearwardDragFactor : 0)
        return factor * axial * sqrt(axial*axial + otherWindSquared)
    }

    /// Extra mechanical watts at the wheel at the same ground speed and wind.
    func windbreakWatts(at speed: Double) -> Double {
        let axial = speed + alongWind
        guard speed > 0, axial > 0 else { return 0 }
        return speed * windbreakFactor * axial * sqrt(axial*axial + otherWindSquared)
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

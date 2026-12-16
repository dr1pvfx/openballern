import Foundation
import simd

/// GPX cornering. Fit horizontal bends over two 8 m chords, rather than
/// reacting to single noisy heading samples. No curvature means no braking.
/// The grip budgets are game parameters, not measured tyre limits.
struct RoadBends {
    private static let spacing = 8.0
    private var center = -Double.infinity
    private var lateral = 0.0
    private var local = Double.infinity
    private var upcoming = Double.infinity
    private var turnaround: Double?

    mutating func update(track: RealTrack, at distance: Double, surface: RoadSurface, wet: Double) {
        let step = Self.spacing
        let station = (distance / step).rounded() * step
        let grip: Double
        switch surface {
        case .paved: grip = 0.45
        case .hardpack: grip = 0.33
        case .loose: grip = 0.23
        }
        let acceleration = 9.80665 * grip * (wet >= 0.003 ? 0.4 : wet > 0 ? 0.7 : 1)
        guard station != center || lateral != acceleration else { return }
        turnaround = track.outbound?.length
        center = station
        lateral = acceleration
        local = .infinity
        upcoming = .infinity

        var before = track.roadXY(at:station-step)
        var here = track.roadXY(at:station)
        // v² <= lateral acceleration * radius. Work back from the bend at
        // a comfortable deceleration using v₀² = v₁² + 2aΔs.
        for i in 0...32 {
            let at = station + Double(i)*step
            if at >= track.length { break }
            let after = track.roadXY(at:at+step)
            let a = here-before, b = after-here
            let angle = atan2(abs(a.x*b.y - a.y*b.x), dot(a,b))
            if angle > 0.001 {
                let radius = max(1.0, 0.5*(length(a)+length(b)) / angle)
                let square = lateral * radius
                if i == 0 { local = square }
                else { upcoming = min(upcoming, square + 2*deceleration*(at - center - step*0.5)) }
            }
            before = here
            here = after
        }
    }

    private var deceleration: Double { lateral * 0.55 }

    func apply(_ step: RoadLoad.Step, from speed: Double, at distance: Double,
               seconds dt: Double, inertia: Double) -> RoadLoad.Step {
        guard lateral > 0, dt > 0 else { return step }
        let offset = min(Self.spacing*0.5, distance + step.meters - center)
        var limit = min(local,upcoming - 2*deceleration*offset)
        // The short lane-to-lane arc can fall entirely between bend probes.
        if let gate = turnaround, distance <= gate + RealTrack.turnLength {
            let approach = max(0, gate - distance - step.meters)
            limit = min(limit, lateral * Drafting.lane + 2 * deceleration * approach)
        }
        guard step.speed*step.speed > limit else { return step }
        // Even when joining mid-bend, brake progressively. Preserve the
        // sampled power and account for energy lost in the virtual brakes.
        let end = max(sqrt(max(0,limit)), step.speed - 0.85*lateral*dt)
        let mean = (speed + end)*0.5
        let braking = inertia * (step.speed-end) * mean / dt
        return .init(speed:end,meters:mean*dt,brakeWatts:braking)
    }
}

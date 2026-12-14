import Foundation
import simd

/// A deliberate virtual start. This is independent of the Mac’s location.
struct RoamStart: Codable, Equatable, Sendable {
    let name: String
    let latitude, longitude, bearing: Double
    var atFriend = false
    var valid: Bool {
        (-85...85).contains(latitude) && (-180...180).contains(longitude) &&
        (0...360).contains(bearing) && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.count <= 80 && name.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

/// East/north in the anchor's metre projection. Compass angles turn clockwise.
struct RoamPose: Codable, Sendable {
    var xy: SIMD2<Double>
    var elevation: Double
    var bearing: Double
    var grade: Double
    var curvature: Double

    var forward: SIMD2<Double> { .init(sin(bearing), cos(bearing)) }
}

struct RoamState {
    let start: RoamStart
    private(set) var pose: RoamPose
    private(set) var trail = [SIMD2<Double>]()
    private(set) var status = "Loading streets…"
    private(set) var steer = 0.0
    private(set) var brake = 0.0
    private(set) var ready = false
    private(set) var startFix: GeoPoint?
    private(set) var fixes = [GeoPoint]()
    private var ground: RoamSurface?
    private var revision: Int?
    private var steeringInput = 0.0
    private var obstructed = false
    private var assistIn = 0.0
    private var assist = 0.0
    private var smoothHeight = 0.0
    private var lastClimbHeight = 0.0

    init(start: RoamStart) {
        self.start = start
        pose = RoamPose(xy: .zero, elevation: 0, bearing: start.bearing * .pi / 180, grade: 0, curvature: 0)
    }

    struct Recovery: Codable {
        let pose: RoamPose
        let startFix: GeoPoint
    }

    var recovery: Recovery? {
        startFix.map { Recovery(pose: pose, startFix: $0) }
    }

    mutating func restore(_ recovery: Recovery, fixes: [GeoPoint]) {
        pose = recovery.pose
        startFix = recovery.startFix
        self.fixes = fixes
        trail = [pose.xy]
        resetInput()
        // The current location is retained while fresh map coverage loads.
    }

    mutating func install(_ scene: RealScenerySnapshot?, track: RealTrack) {
        guard let scene, scene.trackID == track.id, let land = scene.roamSurface else {
            ground = nil
            revision = nil
            ready = false
            status = "Loading streets…"
            return
        }
        guard revision != scene.revision else { return }
        revision = scene.revision
        ground = land
        // The host may be between streets or turning at a junction. Start
        // at the actual shared fix with its bearing when the spot is clear.
        if startFix == nil && (!start.atFriend || land.blocked(at: .zero)) {
            guard let street = land.nearestRoad(to: .zero, within: 260) else {
                status = "No nearby street · Choose another start"
                return
            }
            pose.xy = street.point
            let f = dot(street.direction, pose.forward) < 0 ? -street.direction : street.direction
            pose.bearing = atan2(f.x, f.y)
        }
        guard land.contains(pose.xy + pose.forward * 0.84), let level = land.height(at: pose.xy) else {
            ready = false
            status = "Waiting for map coverage"
            return
        }
        // Updating the terrain under a stationary bike is never an ascent.
        pose.elevation = level
        smoothHeight = level
        lastClimbHeight = level
        if startFix == nil {
            startFix = track.map.unproject(pose.xy, elevation: level)
            trail = [pose.xy]
        }
        ready = true
        status = "Free roam"
        pose.grade = slope(on: land)
    }

    mutating func input(steer: Double, brake: Double) {
        steeringInput = steer.isFinite ? min(1, max(-1, steer)) : 0
        self.brake = brake.isFinite ? min(1, max(0, brake)) : 0
    }

    mutating func resetInput() {
        input(steer: 0, brake: 0)
        steer = 0
        assist = 0
        pose.curvature = 0
    }

    mutating func record(_ point: GeoPoint) { fixes.append(point) }

    private func slope(on land: RoamSurface) -> Double {
        let run = pose.forward * 6
        let ahead = land.height(at: pose.xy + run) ?? pose.elevation
        let behind = land.height(at: pose.xy - run) ?? pose.elevation
        return min(18, max(-18, (ahead - behind) * 100 / 12))
    }

    /// Gentle alignment when already travelling along a street. It never
    /// transports the bike to the centreline, or overrides a steering input.
    private mutating func alignment(_ land: RoamSurface, dt: Double) -> Double {
        assistIn -= dt
        if steeringInput != 0 || abs(steer) > 0.04 {
            assistIn = 0.25
            assist = 0
        } else if assistIn <= 0 {
            assistIn = 0.08
            assist = 0
            if let road = land.nearestRoad(to: pose.xy, within: 2.8) {
                let f = pose.forward
                let dir = dot(f,road.direction) >= 0 ? road.direction : -road.direction
                if dot(dir,f) > 0.92 {
                    let right = SIMD2(f.y,-f.x)
                    let course = dot(dir,right)
                    let offset = dot(road.point-pose.xy,right)
                    assist = min(0.055,max(-0.055,course * 0.33 + offset * 0.022))
                }
            }
        }
        return assist
    }

    /// Apply the rider's wheel power through the normal road model. Braking
    /// removes virtual kinetic energy and never writes to the trainer.
    mutating func step(road: RoadLoad, speed: Double, power: Double,
                       dt: Double, ascent: inout Double) -> RoadLoad.Step {
        guard ready, let land = ground, dt > 0 else { return .init(speed: 0, meters: 0) }
        steer += (steeringInput - steer) * (1 - exp(-dt * 10))
        let rolling = road.step(speed: speed, wheelWatts: power * (1 - brake), seconds: dt)
        let deceleration = brake * (road.air.wetCrr > 0 ? 3.8 : 5.5)
        let nextSpeed = max(0, rolling.speed - deceleration * dt)
        let mean = (speed + nextSpeed) * 0.5
        let meters = brake > 0 ? mean * dt : rolling.meters
        let braking = road.inertialMass * mean * (rolling.speed - nextSpeed) / dt
        // Cap yaw rate and lateral acceleration at speed. Near a wall,
        // turn the stationary bike in place so the rider can back out.
        let turnLimit = min(0.40, 1.3 / max(0.1, mean), (road.air.wetCrr > 0 ? 3.4 : 5.3) / max(0.1, mean * mean))
        let correction = alignment(land, dt: dt)
        let curvature = min(turnLimit,max(-turnLimit,steer * turnLimit + correction))
        let pivot = obstructed || (brake > 0.4 && mean < 0.5)
        let angle = pivot ? steer * dt * 1.6 : curvature * meters
        let half = pose.bearing + angle * 0.5
        pose.bearing = (pose.bearing + angle).remainder(dividingBy: 2 * .pi)
        let heading = SIMD2(sin(half),cos(half))
        let horizontal = meters / hypot(1, pose.grade / 100)
        let next = pose.xy + heading * horizontal
        let front = next + pose.forward * 0.84
        guard land.contains(front), let level = land.height(at: next) else {
            status = "Waiting for the next map tile"
            ready = false
            resetInput()
            return .init(speed: 0, meters: 0)
        }
        if land.blocked(at: next) || land.blocked(at: front) {
            status = "Blocked · Steer to turn around"
            obstructed = true
            pose.curvature = 0
            return .init(speed: 0, meters: 0)
        }
        obstructed = false
        pose.xy = next
        pose.elevation = level
        pose.curvature = pivot ? 0 : curvature
        pose.grade += (slope(on: land) - pose.grade) * (1 - exp(-dt * 2.5))
        smoothHeight += (level - smoothHeight) * (1 - exp(-meters / 2))
        if abs(smoothHeight - lastClimbHeight) >= 0.4 {
            ascent += max(0, smoothHeight - lastClimbHeight)
            lastClimbHeight = smoothHeight
        }
        if let last = trail.last, length_squared(next-last) >= 4 {
            trail.append(next)
            if trail.count > 1200 { trail.removeFirst(200) }
        }
        status = brake > 0.08 ? "Braking" : "Free roam"
        return .init(speed: nextSpeed, meters: meters, brakeWatts: braking)
    }
}

/// Retained only for the current ride. The coordinate-free CSV and history
/// contain no breadcrumbs. The mapped FIT stores the actual travelled path.
struct RoamTrace {
    let trackID: String
    let start: GeoPoint
    let points: [GeoPoint]
    let end: GeoPoint
}

extension Ride {
    var roamTrace: RoamTrace? {
        guard let roam, let first = roam.startFix, let id = world.track?.id, let last = location else { return nil }
        return RoamTrace(trackID: id, start: first, points: roam.fixes, end: last)
    }
}

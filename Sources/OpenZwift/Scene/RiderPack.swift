import Foundation
import simd

/// Interpolate the bounded nearby list on the display clock. Remote cyclists
/// only affect presentation. Raw network data is never used for joint indices.
struct PackPose: Equatable {
    let id, name: String
    let model: ClubBike
    let color: UInt32
    let kit: RiderKit?
    let green: Bool
    let gap, lane, phase, roll, activity, effort, speed: Float

    func joints(world: RideWorld, meters: Float, time: Float = 0) -> [simd_float4x4] {
        let r = world.sample(meters+gap)
        let normal = normalize(cross(r.right,r.forward))
        let bend = dot(world.sample(meters+gap+5).forward,r.right)/5
        let lean = min(0.23,max(-0.23,bend * speed * speed / 9.81))
        let bike = pose(r.point(lane), x:r.right, y:normal, z:-r.forward) * spin(-lean,south)
        return Array(repeating: matrix_identity_float4x4, count: 4)
            + Cyclist.skeleton(bike, phase:phase, roll:roll, activity:activity, model:model, effort:effort,
                               time:time, ashTap:kit.flatMap(AshTap.init))
    }
}

struct RiderPack {
    static let jersey: UInt32 = 0x11df63
    private struct Track {
        var stamp, reading, position, phase: Double
        var lane: Float
    }
    private var tracks = [String:Track]()
    private var lastTime: Double?

    mutating func update(_ riders: [OnlineRider], distance: Double, world: RideWorld, now: Double) -> [PackPose] {
        let dt = min(0.15,max(0,now-(lastTime ?? now)))
        lastTime = now
        guard !riders.isEmpty else { tracks.removeAll(keepingCapacity:true); return [] }
        var active = [String:Track]()
        var poses = [PackPose]()
        let lanes: [Float] = [0.42,-0.65,2.52,-1.7,-2.68]
        for rider in riders where rider.valid {
            let gap = rider.gap(from:distance,world:world)
            guard (-8...120).contains(gap), active[rider.id] == nil else { continue }
            let model = ClubBike(rawValue:rider.bike) ?? .terraRace
            var t = tracks[rider.id] ?? Track(stamp:now,reading:rider.distance,position:rider.distance,
                                               phase:Double(poses.count)*1.76,lane:lanes[poses.count % lanes.count])
            if rider.distance != t.reading {
                t.reading = rider.distance
                t.stamp = now
            }
            let target = rider.distance + rider.speed * min(0.33,now-t.stamp)
            if abs(target - t.position) > 5 { t.position = target }
            else {
                t.position += dt * (now-t.stamp < 0.33 ? rider.speed : 0)
                t.position += (target-t.position) * (1-exp(-dt*9))
            }
            t.phase = (t.phase+dt*Double(rider.rpm)*Double.pi/30).truncatingRemainder(dividingBy: 2 * .pi)
            let relative = Float(gap+t.position-rider.distance)
            // Prefer a stable lane. Avoid overlap when entering in a bunch.
            let occupied = poses.filter { abs($0.gap-relative) < 1.94 }.map(\.lane)
            if occupied.contains(t.lane) {
                guard let lane = lanes.first(where: { !occupied.contains($0) }) else { continue }
                t.lane = lane
            }
            active[rider.id] = t
            let roll = (t.position / Double(model.fit.wheelRadius)).truncatingRemainder(dividingBy:2 * .pi)
            poses.append(PackPose(id:rider.id, name:rider.name, model:model, color:rider.green ? Self.jersey : rider.color,
                                  kit:rider.sharedKit, green:rider.green, gap:relative, lane:t.lane, phase:Float(t.phase), roll:Float(roll),
                                  activity:min(1.6,Float(rider.rpm)/90), effort:Float(rider.watts)/245,
                                  speed:Float(rider.speed)))
            if poses.count == 12 { break }
        }
        tracks = active
        return poses
    }
}

import Foundation
import simd

/// Interpolate the bounded nearby list on the display clock. Use these same
/// lane and distance estimates for the local rider’s slipstream.
struct PackPose: Equatable {
    let id, name: String
    let model: ClubBike
    let color: UInt32
    let kit: RiderKit?
    let green, demo, isBot: Bool
    let gap, lane, phase, roll, activity, effort, speed: Float

    func draftReduction(demo localDemo: Bool) -> Double {
        guard !isBot, demo == localDemo, speed > 1 else { return 0 }
        return Drafting.rider(gap:Double(gap),offset:Double(lane)-Drafting.lane)
    }

    func joints(world: RideWorld, meters: Float, time: Float = 0) -> [simd_float4x4] {
        let (r, bend) = world.riderTurn(at: meters + gap)
        let normal = normalize(cross(r.right,r.forward))
        let lean = world.riderLean(bend: bend, speed: speed)
        let bike = pose(world.riderPosition(r, lane: lane), x:r.right, y:normal, z:-r.forward) * spin(-lean,south)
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
        let lanes: [Float] = world == .glenmore ? [2.53,3.58,4.63,5.68,6.73] : [0.42,-0.65,2.52,-1.7,-2.68]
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
            // Line up behind the first moving rider in each group. Peel
            // sideways before wheels overlap. Keep the others side by side.
            func available(_ lane: Float) -> Bool { !occupied.contains { abs($0 - lane) < 0.9 } }
            // Bots hold a side lane so they can be passed without offering a tow.
            let blend = !rider.isBot && rider.speed > 1 ? min(1,max(0,(relative-1.4)/0.6)) : 0
            var lane = t.lane + (Float(Drafting.lane) - t.lane) * blend
            if !available(lane) {
                guard let side = available(t.lane) ? t.lane : lanes.first(where:available) else { continue }
                t.lane = side
                lane = side
            }
            active[rider.id] = t
            let roll = (t.position / Double(model.fit.wheelRadius)).truncatingRemainder(dividingBy:2 * .pi)
            poses.append(PackPose(id:rider.id, name:rider.name, model:model, color:rider.green ? Self.jersey : rider.color,
                                  kit:rider.sharedKit, green:rider.green, demo:rider.demo, isBot:rider.isBot,
                                  gap:relative, lane:lane, phase:Float(t.phase), roll:Float(roll),
                                  activity:min(1.6,Float(rider.rpm)/90), effort:Float(rider.watts)/245,
                                  speed:Float(rider.speed)))
            if poses.count == 12 { break }
        }
        tracks = active
        return poses
    }
}

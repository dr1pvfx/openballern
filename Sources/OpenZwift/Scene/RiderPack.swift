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
    var gap: Float
    let lane, phase, roll, activity, effort, speed: Float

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

/// The Metal pass and the HUD share a single articulated pose per rider.
struct RenderedRider {
    let pose: PackPose
    let joints: [simd_float4x4]

    init(_ pose: PackPose, world: RideWorld, meters: Float, time: Float) {
        self.pose = pose
        joints = pose.joints(world: world, meters: meters, time: time)
    }
}

struct RiderPack {
    static let jersey: UInt32 = 0x11df63
    private struct Track {
        var stamp, reading, position, phase: Double
        var lane: Float

        mutating func advance(_ rider: OnlineRider, now: Double, dt: Double) {
            // Bots broadcast every 250 ms. Bridge one missed update plus jitter
            // without extending the prediction window for real riders.
            let horizon = rider.isBot ? 0.65 : 0.33
            let age = max(0, now - stamp)
            let movingTime = min(age, horizon) - min(max(0, age - dt), horizon)
            position += movingTime * rider.speed
            if rider.distance != reading {
                reading = rider.distance
                stamp = now
            }
            let target = reading + rider.speed * min(horizon, max(0, now - stamp))
            let error = target - position
            if abs(error) > 5 {
                position = target
            } else if rider.isBot {
                // Packet arrival time varies. Ease out timing error without a
                // burst of acceleration (or backwards wheel roll) on receipt.
                let limit = min(1.2, rider.speed * 0.15) * movingTime
                position += min(limit, max(-limit, error * (1 - exp(-dt * 1.6))))
            } else {
                position += error * (1 - exp(-dt * 9))
            }
        }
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
            guard active[rider.id] == nil else { continue }
            let model = ClubBike(rawValue:rider.bike) ?? .terraRace
            var t = tracks[rider.id] ?? Track(stamp:now,reading:rider.distance,position:rider.distance,
                                               phase:Double(poses.count)*1.76,lane:lanes[poses.count % lanes.count])
            t.advance(rider, now: now, dt: dt)
            let relative = Float(rider.gap(from: distance, world: world) + (t.position - rider.distance))
            guard (-8...120).contains(relative) else { continue }
            t.phase = (t.phase+dt*Double(rider.rpm)*Double.pi/30).truncatingRemainder(dividingBy: 2 * .pi)
            // Prefer a stable lane. Avoid overlap when entering in a bunch.
            // Line up behind the first moving rider in each group. Peel
            // sideways before wheels overlap. Keep the others side by side.
            func available(_ lane: Float) -> Bool {
                !poses.contains { abs($0.gap - relative) < 1.94 && abs($0.lane - lane) < 0.9 }
            }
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

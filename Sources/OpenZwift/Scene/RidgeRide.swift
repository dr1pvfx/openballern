#if DEBUG && os(macOS)
import Foundation
import simd

/// One local 3-D centreline drives both Ride and the Unreal road builder.
/// The radius is always positive so the closed path cannot cross itself.
enum ValSerra {
    static func track() throws -> RealTrack {
        typealias XY = SIMD2<Double>
        let turns = 8192
        let circle = Double.pi * 2
        var path = [XY](), horizontal = [0.0]
        for i in 0...turns {
            let t = circle * Double(i) / Double(turns)
            let r = 460 + 79*sin(3*t-0.5) + 32*cos(5*t+0.9) + 20*sin(7*t-1.6)
            let point = XY(r*sin(t)*1.13, -r*cos(t)*0.84)
            if let last = path.last { horizontal.append(horizontal.last! + distance(last, point)) }
            path.append(point)
        }

        // Author the climb in horizontal metres, then measure the sloping
        // road. Even the shortest-radius bend gets the same grade budget.
        var centre = [SIMD3<Double>](), arc = [0.0]
        for (i,p) in path.enumerated() {
            let t = circle * horizontal[i] / horizontal[turns]
            let h = 38 - 20*cos(t-0.05) + 3.4*sin(2*t+0.45) + 1.4*cos(4*t)
                + 0.85*sin(6*t+1.3) + 0.8*sin(9*t+1)
            let v = SIMD3(p.y, h, -p.x)
            if let last = centre.last { arc.append(arc.last! + distance(last, v)) }
            centre.append(v)
        }

        let length = arc[turns]
        let count = Int(ceil(length / 4))
        var samples = [SIMD3<Double>]()
        var index = 0
        for i in 0..<count {
            let s = length * Double(i) / Double(count)
            while arc[index+1] <= s { index += 1 }
            let t = (s - arc[index]) / (arc[index+1] - arc[index])
            samples.append(centre[index] + (centre[index+1] - centre[index]) * t)
        }
        // RealTrack uses one-sided tangents at each end. Make the chords
        // there symmetric to avoid a grade or steering step on a new lap.
        let tangent = (samples[1] - samples[count-1]) * 0.5
        samples[1] = samples[0] + tangent
        samples[count-1] = samples[0] - tangent
        samples.append(samples[0])
        // Projection and identifiers stay local. The fictional circuit is
        // never added to the user's GPX library or sent to scenery services.
        return try RealTrack(name: "Val Serra", note: "Original circuit",
                             map: TrackMap(latitude: 0, longitude: 0), ids: ("ridge", "ridge-reverse"),
                             length: length, samples: samples)
    }

    static func course(_ track: RealTrack) -> Data {
        // Double the physics sampling density using its own interpolation.
        // Leave closure implicit so the renderer can wrap modulo count.
        let count = 2 * (track.samples.count - 1)
        var data = Data("RTE1".utf8)
        [UInt32(count), Float(track.length).bitPattern].withUnsafeBytes { data.append(contentsOf: $0) }
        for i in 0..<count {
            let point = track.sample(Float(track.length * Double(i) / Double(count))).p
            [-point.z, point.x, point.y].withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }

    static let kit = RidgeBike.kit

    static func rig() throws -> Data {
        var mesh = WorldMesh()
        mesh.closeUp = true
        let body = Rider(kit: kit).body
        RidgeBike.append(to: &mesh, body: body)
        let bike = mesh.vertices.count
        RiderMesh(kit: kit, body: body).append(to: &mesh)
        let count = mesh.vertices.count
        guard MemoryLayout<WorldVertex>.stride == 20, count <= 3_000_000, count.isMultiple(of: 3),
              mesh.vertices.allSatisfy({ (4...35).contains($0.normal.w) }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var data = Data("RIG1".utf8)
        [UInt32(count), UInt32(bike)].withUnsafeBytes { data.append(contentsOf: $0) }
        mesh.vertices.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

/// A free ride on a looping RealTrack. The same Ride, PedalClock and
/// inverse kinematics as the Mac view own all state on the host side.
struct RidgeRide {
    private(set) var ride: Ride
    private(set) var paused = false
    private(set) var coasting = false
    private(set) var effort = 0
    private(set) var laps = 0
    private(set) var waiting: Bool
    private var pedals = PedalClock()
    private var sequence: UInt32 = 0
    var distance: Double { Double(laps) * ride.world.length + ride.distance }
    var sensors: Bool { ride.source == .bluetooth }

    init(track: RealTrack, sensors: Bool) {
        ride = Ride(rider: Rider(kit: ValSerra.kit), source: sensors ? .bluetooth : .demo,
                    mode: .free, world: .real(track))
        waiting = sensors
    }

    mutating func command(_ action: UInt8) {
        switch action {
        case 2...3 where !sensors:
            effort = min(800, max(-150, effort + (action == 2 ? 25 : -25)))
            coasting = false
        case 4: paused.toggle()
        case 5 where !sensors: coasting.toggle()
        case 6:
            if let track = ride.world.track { self = Self(track: track, sensors: sensors) }
        default: break
        }
    }

    // The movie renderer acknowledges each frame before asking for the next.
    // GPU stalls and repeated datagrams never change the bike's trajectory.
    mutating func nextFilmFrame() {
        let step = 1.0 / 30
        advance(seconds: step, now: ride.elapsed + step)
        sequence += 1
    }

    mutating func advance(seconds: Double, now: Double, sample: SensorSample = SensorSample(),
                          animationRPM: Double? = nil, cadenceAt: Double? = nil) {
        waiting = sensors && sample.watts == nil
        let moving = !paused && !waiting && seconds > 0
        if moving {
            ride.effort = coasting ? -2_000 : effort
            let end = ride.elapsed + seconds
            ride.advance(seconds: seconds, sample: sample, trafficVisible: false)
            // RealTrack stops at the finish to the exact crossing time.
            // Carry momentum, ride metrics and any fractional time across it.
            if ride.routeComplete {
                laps += 1
                ride.distance = 0
                ride.advance(seconds: end - ride.elapsed, sample: sample, trafficVisible: false)
            }
            pedals.update(now: now, rpm: animationRPM ?? ride.rpm.map(Double.init),
                          sampledAt: cadenceAt ?? now, moving: true)
        }
    }

    /// RID1 is a fixed 488-byte little-endian datagram. Each frame is
    /// independent so dropping a stale frame never breaks later animation.
    func frame() throws -> Data {
        var data = Data("RID1".utf8)
        let moving = !paused && !waiting
        let speed = Float(ride.speed)
        let watts = Float(ride.watts)
        let rpm = Float(pedals.rpm)
        let header = [Float(distance), moving ? speed : 0, Float(ride.grade / 100),
                      moving ? watts : 0, moving ? rpm : 0,
                      Float(ride.elapsed), Float(ride.heart ?? 0), Float(ride.ascent)]
        guard header.allSatisfy(\.isFinite) else { throw CocoaError(.fileWriteUnknown) }
        header.withUnsafeBytes { data.append(contentsOf: $0) }
        let flags: UInt32 = (paused ? 1 : 0) | (sensors ? 2 : 0) | (waiting ? 4 : 0) | (sequence << 8)
        withUnsafeBytes(of: flags) { data.append(contentsOf: $0) }

        let kit = ValSerra.kit
        let bend = ride.world.riderTurn(at: Float(ride.distance)).bend
        let lean = ride.world.riderLean(bend: bend, speed: speed)
        let joints = Cyclist.skeleton(spin(-lean, south), phase: Float(pedals.phase),
            roll: Float(distance / Double(kit.model.fit.wheelRadius)),
            activity: min(1.6, rpm / 90), model: kit.model, crankLength: kit.crankLength,
            effort: watts / Float(ride.rider.ftp), body: ride.rider.body,
            time: Float(ride.elapsed), gaze: -min(0.19, max(-0.19, bend * speed * 0.7)))
        guard joints.count == 32 else { throw CocoaError(.fileWriteUnknown) }
        var packed = [Int16]()
        packed.reserveCapacity(224)
        for joint in joints {
            let p = joint.columns.3 * 10_000
            let q = simd_normalize(simd_quatf(joint)).vector * 32_767
            // Reflected axes from Swift east/up/south to UE north/east/up.
            // Translation in tenths of a millimetre, quaternion in Q15.
            for n in [-p.z, p.x, p.y, q.z, -q.x, -q.y, q.w] {
                guard n.isFinite, abs(n) <= 32_767.5 else { throw CocoaError(.fileWriteUnknown) }
                packed.append(Int16(clamping: Int(n.rounded())))
            }
        }
        packed.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
#endif

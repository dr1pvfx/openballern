import Foundation
import simd

/// Built-in courses repeat by translation. Imported GPX tracks have a
/// geographic start and finish and retain their original direction.
enum RideWorld: RawRepresentable, Hashable, Codable, CaseIterable, Identifiable {
    case azure, dunes, fjord, alpine, blossom, canyon, ember, midnight

    case real(RealTrack)

    static let allCases: [RideWorld] = [.azure,.dunes,.fjord,.alpine,.blossom,.canyon,.ember,.midnight]
    var track: RealTrack? { if case let .real(t) = self { return t }; return nil }
    var id: String { rawValue }
    var rawValue: String {
        switch self {
        case .azure: return "azure"
        case .dunes: return "dunes"
        case .fjord: return "fjord"
        case .alpine: return "alpine"
        case .blossom: return "blossom"
        case .canyon: return "canyon"
        case .ember: return "ember"
        case .midnight: return "midnight"
        case .real(let route): return "gpx-" + route.id
        }
    }

    init?(rawValue: String) {
        if let stock = Self.allCases.first(where: { $0.rawValue == rawValue }) { self = stock }
        else if rawValue.hasPrefix("gpx-"), let track = RealTrack.load(id:String(rawValue.dropFirst(4))) { self = .real(track) }
        else { return nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let id = try c.decode(String.self)
        if let world = Self(rawValue:id) { self = world }
        else if id.hasPrefix("gpx-") { self = .azure } // Deleted preferred track
        else { throw DecodingError.dataCorruptedError(in:c,debugDescription:"Unknown course") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var distanceLabel: String {
        if track?.isRoaming == true { return "Free roam" }
        if track == nil { return "\(Int(length/1000)) km" }
        return length < 1000 ? "\(Int(length.rounded())) m" : String(format:"%.2f km",length/1000)
    }

    var name: String {
        switch self {
        case .real(let t): return t.name
        case .azure: return "Azure Coast"
        case .dunes: return "Suncrest Dunes"
        case .fjord: return "Glacier Fjord"
        case .alpine: return "Alpine Divide"
        case .blossom: return "Blossom Valley"
        case .canyon: return "Copper Canyon"
        case .ember: return "Ember Ridge"
        case .midnight: return "Midnight Circuit"
        }
    }

    var accent: UInt32 {
        switch self {
        case .real: return 0x41e6bc
        case .azure: return 0x4bd4ff
        case .dunes: return 0xffc257
        case .fjord: return 0x73f2e7
        case .alpine: return 0xb9ccff
        case .blossom: return 0xff92bd
        case .canyon: return 0xff8754
        case .ember: return 0xff5441
        case .midnight: return 0xb88bff
        }
    }

    var length: Double {
        switch self {
        case .real(let t): return t.length
        case .azure: return 8_000
        case .dunes: return 4_000
        case .fjord: return 12_000
        case .alpine: return 24_000
        case .blossom: return 6_000
        case .canyon: return 16_000
        case .ember: return 20_000
        case .midnight: return 10_000
        }
    }

    var sprintStart: Double { 250 }
    var sprintEnd: Double { 450 }
    var ascent: Int { track?.ascent ?? path.ascent }
    var minElevation: Double { track?.minElevation ?? path.minimum }
    var maxElevation: Double { track?.maxElevation ?? path.maximum }

    private typealias Wave = (height: Double, cycles: Double, offset: Double)
    private struct Shape {
        let base: Double
        let hills, bends: [Wave]
    }

    /// The shorter courses have shallower rollers. The two highland
    /// courses alternate sustained climbs with short, steeper pitches.
    private var shape: Shape {
        switch self {
        case .real: preconditionFailure("GPX routes use a measured path")
        case .azure: return Shape(base:53,
            hills:[(24,2,-0.30),(-7,4,0.6 + .pi/2),(-3.5,7,0.2),(1.15,14,2.45)],
            bends:[(0.34,13,1.32),(0.16,20,2.48),(0.18,6,-0.88)])
        case .dunes: return Shape(base:22,
            hills:[(4,2,-1.7),(1.7,4,1.4),(0.65,7,1.47)],
            bends:[(0.18,6,-1.4),(0.11,9,0.1),(0.08,15,2.7)])
        case .fjord: return Shape(base:58,
            hills:[(21,3,1.9),(10.5,6,-1.3),(3.8,11,0.2),(1.75,17,2.1)],
            bends:[(0.44,20,1.1),(0.20,32,1.75),(0.2,11,0.3)])
        case .alpine: return Shape(base:264,
            hills:[(142,1,-1.25),(54,2,1.74),(21,5,2.26),(6.5,13,-1.15),(2.3,25,0.23)],
            bends:[(0.48,43,-0.95),(0.27,62,1.5),(0.34,22,-0.55)])
        case .blossom: return Shape(base:30,
            hills:[(9.8,2,1.2),(4.5,4,-1.7),(1.1,9,1.1)],
            bends:[(0.30,11,0.9),(0.23,16,2.15),(0.19,4,1.21)])
        case .canyon: return Shape(base:139,
            hills:[(53,2,-0.65),(21,4,2.58),(8.3,9,-1.65),(3.2,19,1.8)],
            bends:[(0.48,27,-1.24),(0.24,47,0.13),(0.2,11,2.76)])
        case .ember: return Shape(base:197,
            hills:[(82,2,-1.8),(43,3,0.07),(10.4,8,2.5),(3.8,17,1.1)],
            bends:[(0.40,35,0.8),(0.2,58,1.06),(0.34,17,-2.55)])
        case .midnight: return Shape(base:18,
            hills:[(4.5,3,-0.6),(2.1,6,2.64),(1.2,12,-2.16)],
            bends:[(0.22,13,1.08),(0.34,7,-0.64),(0.16,29,1.9)])
        }
    }

    private struct Path {
        let shape: Shape
        let frequency: Double
        let points: [SIMD3<Double>]
        let minimum, maximum: Double
        let ascent: Int

        static func tangent(_ shape: Shape, _ omega: Double, _ t: Double) -> SIMD3<Double> {
            let heading = shape.bends.reduce(0.0) { $0 + $1.height*sin($1.cycles*t+$1.offset) }
            let rise = shape.hills.reduce(0.0) {
                $0 + $1.height * $1.cycles * cos($1.cycles*t+$1.offset)
            } * omega
            let flat = sqrt(1-rise*rise)
            return SIMD3(flat*sin(heading),rise,-flat*cos(heading))
        }

        init(_ world: RideWorld) {
            let spec = world.shape
            let omega = 2 * .pi / world.length
            var p = SIMD3<Double>(0,spec.hills.reduce(spec.base) { $0 + $1.height*sin($1.offset) },0)
            var low = p.y, high = p.y, gain = 0.0
            var samples = [p]
            samples.reserveCapacity(Int(world.length)+1)
            for i in 0..<Int(world.length) {
                let step = Self.tangent(spec,omega,(Double(i)+0.5)*omega)
                p += step
                low = min(low,p.y)
                high = max(high,p.y)
                gain += max(step.y,0)
                samples.append(p)
            }
            shape = spec
            frequency = omega
            minimum = low
            maximum = high
            ascent = Int(gain.rounded())
            points = samples
        }
    }

    // Lazy per-course caches avoid constructing 100 km of path on startup.
    private var path: Path {
        struct Cache {
            static let azure = Path(.azure), dunes = Path(.dunes), fjord = Path(.fjord)
            static let alpine = Path(.alpine), blossom = Path(.blossom), canyon = Path(.canyon)
            static let ember = Path(.ember), midnight = Path(.midnight)
        }
        switch self {
        case .real: preconditionFailure("GPX routes use a measured path")
        case .azure: return Cache.azure
        case .dunes: return Cache.dunes
        case .fjord: return Cache.fjord
        case .alpine: return Cache.alpine
        case .blossom: return Cache.blossom
        case .canyon: return Cache.canyon
        case .ember: return Cache.ember
        case .midnight: return Cache.midnight
        }
    }

    func elevation(at distance: Double) -> Double {
        if let track { return track.elevation(at:distance) }
        let course = path
        let t = course.frequency*distance
        return course.shape.hills.reduce(course.shape.base) {
            $0 + $1.height*sin($1.cycles*t+$1.offset)
        }
    }

    func grade(at distance: Double) -> Double {
        if let track { return track.grade(at:distance) }
        let course = path
        let rise = Path.tangent(course.shape,course.frequency,course.frequency*distance).y
        return rise * 100 / sqrt(1-rise*rise)
    }

    /// Physics samples distance along the 3D centreline. Grade is rise per
    /// horizontal metre in percent, so grade / hypot(100, grade) is the
    /// component of the unit road tangent pointing up. Authored heights use
    /// the world's y=0 datum as sea level. GPX retains file or DEM heights
    /// in metres, with zero used when no elevation was available.
    func roadProfile(at distance: Double) -> (grade: Double, elevation: Double) {
        let d = distance.isFinite ? distance : 0
        if let track { return track.roadProfile(at:d) }
        return (grade(at:d), elevation(at:d))
    }

    /// Smooth the rider and chase camera in road metres, independent of frame
    /// rate. Keep the centreline and grade exact, including at a lap seam.
    func riderTurn(at distance: Float) -> (road: RoadPoint, bend: Float) {
        let center = sample(distance)
        let behind = sample(distance - 4.5).right + sample(distance - 3).right + sample(distance - 1.5).right
        let ahead = sample(distance + 1.5).right + sample(distance + 3).right + sample(distance + 4.5).right
        // Average axes instead of angles so a turn through north stays continuous.
        let axis = behind + center.right * 2 + ahead
        // Keep a forward component even if the samples straddle a hairpin.
        var right = normalize(axis + center.right * max(0, 0.1 - dot(axis, center.right)))
        if let leg = track?.outbound {
            // Use the exact lane arc at the gate. The normal heading filter
            // would cut across it and turn the bike before reaching the line.
            let gap = max(Float(leg.length) - distance, distance - Float(leg.length + RealTrack.turnLength))
            let weight = max(0, min(1, gap / 4.5))
            right = normalize(center.right * (1 - weight) + right * weight)
        }
        let heading = cross(up, right)
        let forward = heading * hypot(center.forward.x, center.forward.z) + up * center.forward.y
        let road = RoadPoint(p: center.p, forward: forward, right: right, phase: center.phase)
        // The differences span 3, 6 and 9 m. A centred estimate rolls
        // into and out of a bend instead of dropping lean at the apex.
        return (road, dot(behind - ahead, heading) / 18)
    }

    func sample(_ distance: Float) -> RoadPoint {
        if let track { return track.sample(distance) }
        let value = Double(distance)
        let lap = floor(value/length)
        let local = value-lap*length
        let i = min(Int(local),Int(length)-1)
        let course = path, points = course.points
        let offset = lap*(points[Int(length)]-points[0])
        let p = points[i] + (points[i+1]-points[i])*(local-Double(i)) + offset
        let t = local*course.frequency
        let f = SIMD3<Float>(Path.tangent(course.shape,course.frequency,t))
        return RoadPoint(p:SIMD3<Float>(p),forward:f,right:normalize(cross(f,up)),phase:Float(t))
    }
}

/// Existing saves, routes and lap records default to the original coast.
enum RideRoute {
    static let length = RideWorld.azure.length
    static func elevation(at distance: Double) -> Double { RideWorld.azure.elevation(at:distance) }
    static func grade(at distance: Double) -> Double { RideWorld.azure.grade(at:distance) }
    static func sample(_ distance: Float) -> RoadPoint { RideWorld.azure.sample(distance) }
}

struct RoadPoint {
    let p, forward, right: SIMD3<Float>
    let phase: Float

    func point(_ x: Float, _ y: Float = 0) -> SIMD3<Float> {
        p + x * right + SIMD3(0, y, 0)
    }
}

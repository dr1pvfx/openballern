import Foundation
import simd

/// Flat roads, the velodrome and circuits close in place. Hilly roads repeat by translation. GPX tracks have a
/// geographic start and finish and retain their original direction.
enum RideWorld: RawRepresentable, Hashable, Codable, CaseIterable, Identifiable {
    case azure, dunes, fjord, alpine
    case blossom, canyon, ember, midnight
    case neonStraight, polarStraight, coastStraight, desertStraight
    case petalPath, snowline, lavaFlow, copperFlats
    case neonSprint, cinderKick, oasisRollers, orchardHills
    case mesaSteps, glacierRise, beaconRoad, summitPass
    case glenmore
    case grandPrix(GrandPrix)
    case real(RealTrack)

    // Preserve the original eight indices in the portable asset catalog.
    private static let originals: [RideWorld] = [
        .azure, .dunes, .fjord, .alpine, .blossom, .canyon, .ember, .midnight
    ]
    static let allCases = originals + RouteGroup.flat.routes + RouteGroup.hills.routes + RouteGroup.track.routes + RouteGroup.grandPrix.routes

    enum RouteGroup: String, CaseIterable {
        case flat = "Flat · 0%"
        case originals = "Original routes"
        case hills = "Rollers & climbs"
        case track = "Track"
        case grandPrix = "Grand Prix"

        var routes: [RideWorld] {
            switch self {
            case .track: return [.glenmore]
            case .grandPrix: return GrandPrix.circuits.sorted { a,b in
                    // Append non-championship additions after the stable portable indices.
                    if (a.year == 0) != (b.year == 0) { return b.year == 0 }
                    if (a.year == 2026) != (b.year == 2026) { return a.year == 2026 }
                    return a.venue == b.venue ? a.year > b.year : a.venue < b.venue
                }.map(RideWorld.grandPrix)
            case .flat:
                return [.neonStraight, .polarStraight, .coastStraight, .desertStraight,
                        .petalPath, .snowline, .lavaFlow, .copperFlats]
            case .originals:
                return RideWorld.originals.sorted { $0.length < $1.length }
            case .hills:
                return [.neonSprint, .cinderKick, .oasisRollers, .orchardHills,
                        .mesaSteps, .glacierRise, .beaconRoad, .summitPass]
            }
        }
    }

    var routeGroup: RouteGroup {
        if circuit != nil { return .grandPrix }
        if self == .glenmore { return .track }
        if isFlat { return .flat }
        if track != nil || Self.originals.contains(self) { return .originals }
        return .hills
    }

    var circuit: GrandPrix? { if case let .grandPrix(c) = self { return c }; return nil }
    var track: RealTrack? { if case let .real(t) = self { return t }; return nil }
    var id: String { rawValue }
    var rawValue: String { circuit?.layout.id ?? track.map { "gpx-" + $0.id } ?? course.id }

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
        if circuit != nil { return String(format:"%.3f km",length/1000) }
        if track?.isRoaming == true { return "Free roam" }
        if track == nil && length >= 1000 { return "\(Int(length/1000)) km" }
        return length < 1000 ? "\(Int(length.rounded())) m" : String(format:"%.2f km",length/1000)
    }

    var name: String { circuit?.name ?? track?.name ?? course.name }
    var accent: UInt32 { circuit?.accent ?? (track == nil ? course.accent : 0x41e6bc) }
    var length: Double { circuit.map { Double($0.length) } ?? track?.length ?? course.length }
    var scenery: Scenery { circuit != nil ? .grandPrix : (track == nil ? course.scenery : .real) }
    var isFlat: Bool { circuit != nil ? minElevation == maxElevation : track == nil && course.hills.isEmpty }
    var isStraight: Bool { self != .glenmore && circuit == nil && track == nil && course.bends.isEmpty }

    var sprintStart: Double { self == .glenmore ? 200 : 250 }
    var sprintEnd: Double { sprintStart + 200 }
    var ascent: Int { circuit?.line.gain ?? track?.ascent ?? path.ascent }
    var minElevation: Double { circuit?.line.low ?? track?.minElevation ?? path.minimum }
    var maxElevation: Double { circuit?.line.high ?? track?.maxElevation ?? path.maximum }

    enum Scenery: String {
        case azure, dunes, fjord, alpine, blossom, canyon, ember, midnight, glenmore, grandPrix, real
    }

    private typealias Wave = (height: Double, cycles: Double, offset: Double)
    private struct Course {
        let id, name: String
        let scenery: Scenery
        let length: Double
        let accent: UInt32
        let base: Double
        let hills, bends: [Wave]

        static let glenmore = Course(id:"glenmore", name:"Glenmore Velodrome", scenery:.glenmore,
            length:400, accent:0x55d6ff, base:4, hills:[], bends:[])
        static let azure = Course(id:"azure", name:"Azure Coast", scenery:.azure,
            length:8_000, accent:0x4bd4ff, base:53,
            hills:[(24,2,-0.30),(-7,4,0.6 + .pi/2),(-3.5,7,0.2),(1.15,14,2.45)],
            bends:[(0.34,13,1.32),(0.16,20,2.48),(0.18,6,-0.88)])
        static let dunes = Course(id:"dunes", name:"Suncrest Dunes", scenery:.dunes,
            length:4_000, accent:0xffc257, base:22,
            hills:[(4,2,-1.7),(1.7,4,1.4),(0.65,7,1.47)],
            bends:[(0.18,6,-1.4),(0.11,9,0.1),(0.08,15,2.7)])
        static let fjord = Course(id:"fjord", name:"Glacier Fjord", scenery:.fjord,
            length:12_000, accent:0x73f2e7, base:58,
            hills:[(21,3,1.9),(10.5,6,-1.3),(3.8,11,0.2),(1.75,17,2.1)],
            bends:[(0.44,20,1.1),(0.20,32,1.75),(0.2,11,0.3)])
        static let alpine = Course(id:"alpine", name:"Alpine Divide", scenery:.alpine,
            length:24_000, accent:0xb9ccff, base:264,
            hills:[(142,1,-1.25),(54,2,1.74),(21,5,2.26),(6.5,13,-1.15),(2.3,25,0.23)],
            bends:[(0.48,43,-0.95),(0.27,62,1.5),(0.34,22,-0.55)])
        static let blossom = Course(id:"blossom", name:"Blossom Valley", scenery:.blossom,
            length:6_000, accent:0xff92bd, base:30,
            hills:[(9.8,2,1.2),(4.5,4,-1.7),(1.1,9,1.1)],
            bends:[(0.30,11,0.9),(0.23,16,2.15),(0.19,4,1.21)])
        static let canyon = Course(id:"canyon", name:"Copper Canyon", scenery:.canyon,
            length:16_000, accent:0xff8754, base:139,
            hills:[(53,2,-0.65),(21,4,2.58),(8.3,9,-1.65),(3.2,19,1.8)],
            bends:[(0.48,27,-1.24),(0.24,47,0.13),(0.2,11,2.76)])
        static let ember = Course(id:"ember", name:"Ember Ridge", scenery:.ember,
            length:20_000, accent:0xff5441, base:197,
            hills:[(82,2,-1.8),(43,3,0.07),(10.4,8,2.5),(3.8,17,1.1)],
            bends:[(0.40,35,0.8),(0.2,58,1.06),(0.34,17,-2.55)])
        static let midnight = Course(id:"midnight", name:"Midnight Circuit", scenery:.midnight,
            length:10_000, accent:0xb88bff, base:18,
            hills:[(4.5,3,-0.6),(2.1,6,2.64),(1.2,12,-2.16)],
            bends:[(0.22,13,1.08),(0.34,7,-0.64),(0.16,29,1.9)])

        // A full turn per lap closes each flat road. Broad turns shape the
        // outline and shorter waves add local bends along its perimeter.
        static let neonStraight = Course(id:"neonstraight", name:"Neon Weave", scenery:.midnight,
            length:5_000, accent:0xd591ff, base:16,
            hills:[],
            bends:[(0.52,4,0.3),(0.32,2,-1.0),(0.37,15,0.1),(0.19,26,-0.65),(0.25,7,1.35)])
        static let polarStraight = Course(id:"polarstraight", name:"Polar Sweep", scenery:.fjord,
            length:10_000, accent:0x76e3ff, base:24,
            hills:[],
            bends:[(-0.74,2,-0.65),(0.44,5,0.9),(-0.48,22,-0.65),(-0.16,39,0.32),(-0.27,9,0.3)])
        static let coastStraight = Course(id:"coaststraight", name:"Coast Curves", scenery:.azure,
            length:20_000, accent:0x40e3fa, base:27,
            hills:[],
            bends:[(0.61,3,0.85),(0.48,5,-0.5),(0.34,11,0.1),(0.49,49,0.25),(0.17,81,-0.9),(0.26,19,1.7)])
        static let desertStraight = Course(id:"desertstraight", name:"Desert Drift", scenery:.dunes,
            length:40_000, accent:0xffd674, base:17,
            hills:[],
            bends:[(-0.57,2,-0.5),(0.52,7,1.2),(0.37,13,0.7),(-0.45,111,-0.1),(-0.16,173,-1.1),(-0.32,53,-0.82)])
        static let petalPath = Course(id:"petalpath", name:"Petal Path", scenery:.blossom,
            length:3_000, accent:0xffb1d6, base:28,
            hills:[],
            bends:[(-0.52,3,0.75),(0.21,2,-0.82),(-0.39,8,0.48),(-0.15,14,0.52)])
        static let snowline = Course(id:"snowline", name:"Snowline", scenery:.alpine,
            length:8_000, accent:0xcae6ff, base:236,
            hills:[],
            bends:[(0.45,2,-0.25),(-0.38,3,0.8),(0.53,18,-0.52),(0.16,29,0.7),(0.31,7,0.9)])
        static let lavaFlow = Course(id:"lavaflow", name:"Lava Flow", scenery:.ember,
            length:15_000, accent:0xff7765, base:119,
            hills:[],
            bends:[(-0.59,5,-1.1),(0.34,8,2.1),(0.45,43,0.3),(0.21,71,-0.73),(0.24,19,2.3)])
        static let copperFlats = Course(id:"copperflats", name:"Copper Flats", scenery:.canyon,
            length:25_000, accent:0xffac70, base:88,
            hills:[],
            bends:[(0.83,2,1.7),(-0.4,4,0.3),(0.51,9,-0.6),(-0.54,61,-1.15),(-0.16,101,0.97),(-0.25,22,1.6)])

        // Short sprints, rollers and longer climbing routes.
        static let neonSprint = Course(id:"neonsprint", name:"Neon Sprint", scenery:.midnight,
            length:2_000, accent:0xa994ff, base:18,
            hills:[(2.4,1,-1.7),(0.8,3,0.8)],
            bends:[(0.25,4,-0.66),(0.12,8,0.35),(0.18,3,1.9)])
        static let cinderKick = Course(id:"cinderkick", name:"Cinder Kick", scenery:.ember,
            length:5_000, accent:0xff5831, base:147,
            hills:[(18,2,-1.25),(6,4,0.65),(1.8,8,1.55)],
            bends:[(0.37,9,-1.3),(0.22,14,1.84),(0.19,3,-0.56)])
        static let oasisRollers = Course(id:"oasisrollers", name:"Oasis Rollers", scenery:.dunes,
            length:7_000, accent:0xffb346, base:24,
            hills:[(4.8,4,-0.92),(1.6,7,1.45),(0.8,13,-1.7)],
            bends:[(0.28,7,-0.85),(0.17,13,1.52),(0.1,19,0.3)])
        static let orchardHills = Course(id:"orchardhills", name:"Orchard Hills", scenery:.blossom,
            length:9_000, accent:0xff83ae, base:44,
            hills:[(14,3,-0.48),(6,5,-1.72),(2,11,0.83)],
            bends:[(0.33,16,-0.5),(0.21,24,1.4),(0.16,7,-1.5)])
        static let mesaSteps = Course(id:"mesasteps", name:"Mesa Steps", scenery:.canyon,
            length:10_000, accent:0xff9562, base:124,
            hills:[(43,2,-1.56),(12,6,1.45),(4,10,-1.32)],
            bends:[(0.39,17,0.15),(0.27,26,-1.67),(0.2,8,2.26)])
        static let glacierRise = Course(id:"glacierrise", name:"Glacier Rise", scenery:.fjord,
            length:11_000, accent:0x57dddb, base:62,
            hills:[(42,1,-1.48),(8,3,0.97),(2,7,-0.4)],
            bends:[(0.29,11,0.62),(0.16,24,-0.78),(0.22,5,-1.84)])
        static let beaconRoad = Course(id:"beaconroad", name:"Beacon Road", scenery:.azure,
            length:13_000, accent:0x48baff, base:49,
            hills:[(17,2,1.12),(4.5,5,-1.25),(2,8,0.35)],
            bends:[(0.33,18,0.66),(0.19,29,-1.54),(0.16,6,0.83)])
        static let summitPass = Course(id:"summitpass", name:"Summit Pass", scenery:.alpine,
            length:17_000, accent:0x9fb5ff, base:302,
            hills:[(244,1,-1.52),(23,2,1.21),(6,7,-0.8)],
            bends:[(0.46,31,-1.6),(0.26,43,0.4),(0.26,16,-0.92)])
    }

    private var course: Course {
        switch self {
        case .real, .grandPrix: preconditionFailure("These routes use a measured path")
        case .glenmore: return .glenmore
        case .azure: return .azure
        case .dunes: return .dunes
        case .fjord: return .fjord
        case .alpine: return .alpine
        case .blossom: return .blossom
        case .canyon: return .canyon
        case .ember: return .ember
        case .midnight: return .midnight
        case .neonStraight: return .neonStraight
        case .polarStraight: return .polarStraight
        case .coastStraight: return .coastStraight
        case .desertStraight: return .desertStraight
        case .petalPath: return .petalPath
        case .snowline: return .snowline
        case .lavaFlow: return .lavaFlow
        case .copperFlats: return .copperFlats
        case .neonSprint: return .neonSprint
        case .cinderKick: return .cinderKick
        case .oasisRollers: return .oasisRollers
        case .orchardHills: return .orchardHills
        case .mesaSteps: return .mesaSteps
        case .glacierRise: return .glacierRise
        case .beaconRoad: return .beaconRoad
        case .summitPass: return .summitPass
        }
    }

    private struct Path {
        let shape: Course
        let frequency: Double
        let points: [SIMD3<Double>]
        let minimum, maximum: Double
        let ascent: Int

        static func tangent(_ shape: Course, _ omega: Double, _ t: Double) -> SIMD3<Double> {
            if shape.scenery == .glenmore {
                let yaw = Velodrome.heading(t / omega)
                return SIMD3(sin(yaw), 0, -cos(yaw))
            }
            let heading = shape.bends.reduce(shape.hills.isEmpty ? -t : 0) { $0 + $1.height*sin($1.cycles*t+$1.offset) }
            let rise = shape.hills.reduce(0.0) {
                $0 + $1.height * $1.cycles * cos($1.cycles*t+$1.offset)
            } * omega
            let flat = sqrt(1-rise*rise)
            return SIMD3(flat*sin(heading),rise,-flat*cos(heading))
        }

        // Remove the net displacement of the asymmetric bends, then
        // resample by arc length. Every station is still one road metre
        // and no stretch or jump is left for the last metre of the lap.
        private static func closeLoop(_ points: inout [SIMD3<Double>]) {
            let count = points.count - 1
            let drift = (points[count] - points[0]) / Double(count)
            var stations = [0.0]
            stations.reserveCapacity(points.count)
            for i in 1...count {
                points[i] -= drift * Double(i)
                stations.append(stations[i-1] + distance(points[i-1], points[i]))
            }
            let scale = Double(count) / stations[count]
            let source = points
            var end = 1
            for i in 1..<count {
                let d = Double(i) / scale
                while stations[end] < d { end += 1 }
                let f = (d - stations[end-1]) / (stations[end] - stations[end-1])
                let p = source[end-1] + (source[end] - source[end-1]) * f
                points[i] = source[0] + (p - source[0]) * scale
            }
            points[count] = points[0]
        }

        func forward(_ i: Int, _ fraction: Double, _ t: Double) -> V3 {
            if !shape.hills.isEmpty || shape.scenery == .glenmore {
                return V3(Self.tangent(shape, frequency, t))
            }
            // Centred differences follow the resampled loop through station zero.
            let count = points.count - 1
            let a = points[i+1] - points[i == 0 ? count-1 : i-1]
            let b = points[i+2 > count ? 1 : i+2] - points[i]
            return V3(normalize(a + (b-a) * fraction))
        }

        init(_ world: RideWorld) {
            let spec = world.course
            let omega = 2 * .pi / spec.length
            var p = SIMD3<Double>(0,spec.hills.reduce(spec.base) { $0 + $1.height*sin($1.offset) },0)
            var low = p.y, high = p.y, gain = 0.0
            var samples = [p]
            samples.reserveCapacity(Int(spec.length)+1)
            for i in 0..<Int(spec.length) {
                let step = Self.tangent(spec,omega,(Double(i)+0.5)*omega)
                p += step
                low = min(low,p.y)
                high = max(high,p.y)
                gain += max(step.y,0)
                samples.append(p)
            }
            // The second half of the oval mirrors the first. Remove any
            // floating-point residue so even distant laps share one origin.
            if world == .glenmore { samples[samples.count - 1] = samples[0] }
            else if spec.hills.isEmpty { Self.closeLoop(&samples) }
            shape = spec
            frequency = omega
            minimum = low
            maximum = high
            ascent = Int(gain.rounded())
            points = samples
        }
    }

    // Lazy per-course caches avoid constructing 300 km of path on startup.
    private var path: Path {
        struct Cache {
            static let glenmore = Path(.glenmore)
            static let azure = Path(.azure), dunes = Path(.dunes), fjord = Path(.fjord)
            static let alpine = Path(.alpine), blossom = Path(.blossom), canyon = Path(.canyon)
            static let ember = Path(.ember), midnight = Path(.midnight), neonStraight = Path(.neonStraight)
            static let polarStraight = Path(.polarStraight), coastStraight = Path(.coastStraight), desertStraight = Path(.desertStraight)
            static let petalPath = Path(.petalPath), snowline = Path(.snowline), lavaFlow = Path(.lavaFlow)
            static let copperFlats = Path(.copperFlats), neonSprint = Path(.neonSprint), cinderKick = Path(.cinderKick)
            static let oasisRollers = Path(.oasisRollers), orchardHills = Path(.orchardHills), mesaSteps = Path(.mesaSteps)
            static let glacierRise = Path(.glacierRise), beaconRoad = Path(.beaconRoad), summitPass = Path(.summitPass)
        }
        switch self {
        case .real, .grandPrix: preconditionFailure("These routes use a measured path")
        case .glenmore: return Cache.glenmore
        case .azure: return Cache.azure
        case .dunes: return Cache.dunes
        case .fjord: return Cache.fjord
        case .alpine: return Cache.alpine
        case .blossom: return Cache.blossom
        case .canyon: return Cache.canyon
        case .ember: return Cache.ember
        case .midnight: return Cache.midnight
        case .neonStraight: return Cache.neonStraight
        case .polarStraight: return Cache.polarStraight
        case .coastStraight: return Cache.coastStraight
        case .desertStraight: return Cache.desertStraight
        case .petalPath: return Cache.petalPath
        case .snowline: return Cache.snowline
        case .lavaFlow: return Cache.lavaFlow
        case .copperFlats: return Cache.copperFlats
        case .neonSprint: return Cache.neonSprint
        case .cinderKick: return Cache.cinderKick
        case .oasisRollers: return Cache.oasisRollers
        case .orchardHills: return Cache.orchardHills
        case .mesaSteps: return Cache.mesaSteps
        case .glacierRise: return Cache.glacierRise
        case .beaconRoad: return Cache.beaconRoad
        case .summitPass: return Cache.summitPass
        }
    }

    func elevation(at distance: Double) -> Double {
        if let circuit { return circuit.line.profile(distance).elevation }
        if let track { return track.elevation(at:distance) }
        let course = path
        let t = course.frequency*distance
        return course.shape.hills.reduce(course.shape.base) {
            $0 + $1.height*sin($1.cycles*t+$1.offset)
        }
    }

    func grade(at distance: Double) -> Double {
        if let circuit { return circuit.line.profile(distance).grade }
        if let track { return track.grade(at:distance) }
        // Flat routes only turn in the scene. The trainer and road load see a level line.
        let course = path
        if course.shape.hills.isEmpty { return 0 }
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
        if let circuit { return circuit.line.profile(d) }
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

    func riderLean(bend: Float, speed: Float) -> Float {
        let load = bend * speed * speed / 9.81
        if self == .glenmore || circuit != nil || track?.isRoaming == true { return min(0.43,max(-0.43,atan(load))) }
        return min(0.23,max(-0.23,load))
    }

    // Road samples are on the centre stripe. The oval is measured on its
    // black line, with passing riders on the banking to the right.
    func riderPosition(_ road: RoadPoint, lane: Float = Float(Drafting.lane)) -> V3 {
        if self == .glenmore {
            return Velodrome.surface(road, lane - Float(Drafting.lane))
        }
        if let circuit {
            let x = lane-Float(Drafting.lane)
            let meters = road.phase*(Float(circuit.length)/(2 * .pi))
            let y = circuit.ring?.lift(at:meters,across:x) ?? (x*circuit.crossSlope(at:meters))
            return road.point(x,y)
        }
        return road.point(lane)
    }

    func sample(_ distance: Float) -> RoadPoint {
        if let circuit { return circuit.line.sample(distance) }
        if let track { return track.sample(distance) }
        let course = path, length = course.shape.length
        let value = Double(distance)
        let lap = floor(value/length)
        let local = value-lap*length
        let i = min(Int(local),Int(length)-1)
        let points = course.points
        let offset = lap*(points[Int(length)]-points[0])
        let p = points[i] + (points[i+1]-points[i])*(local-Double(i)) + offset
        let t = local*course.frequency
        let f = course.forward(i, local-Double(i), t)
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

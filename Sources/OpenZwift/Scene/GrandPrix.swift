import Foundation
import simd

/// One Grand Prix collection layout, in local east/south metres. The timing
/// distance is the published lap length, independent of digitisation error.
final class GrandPrix: Hashable {
    struct Layout: Decodable {
        let id, venue, name, country, seasons: String
        let lat, lon: Double
        let mapped: Bool
        let length: Int
        let points: [[Double]]
    }
    struct Feature: Decodable {
        let kind: String
        let height: Float
        let points: [[Float]]
    }
    struct Surroundings: Decodable {
        let elevation: [Double]
        let features: [Feature]
    }

    private static func read<T: Decodable>(_ file: String, as type: T.Type) -> T? {
        let url = RealResources.url(file, in: "GrandPrix")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static let nordschleife = read("Nordschleife.json", as: Nordschleife.self)
    static let circuits: [GrandPrix] = {
        var lines = read("layouts.json", as: [Layout].self) ?? []
        if let ring = nordschleife { lines.append(ring.layout) }
        return lines.enumerated().map { GrandPrix($0.element, ordinal: $0.offset) }
    }()
    private static let scenery = read("surroundings.json", as: [String:Surroundings].self) ?? [:]
    // Shared north-up projection for the ride HUD, portable catalogue
    // and course picker. Units are pixels in the 360 × 162 route artwork.
    struct Diagram {
        let midX, midZ, scale: Double
        init(_ layout: Layout) {
            let x = layout.points.map { $0[0] }, z = layout.points.map { $0[1] }
            midX = (x.max()!+x.min()!)/2
            midZ = (z.max()!+z.min()!)/2
            scale = min(320/max(1,x.max()!-x.min()!),132/max(1,z.max()!-z.min()!))
        }
        func project(_ x: Double,_ z: Double) -> CGPoint {
            CGPoint(x:180+(x-midX)*scale,y:81+(z-midZ)*scale)
        }
    }

    // Cross slope, positive when the right edge is high. A smooth entry
    // and exit leave the centreline elevation and trainer grade unchanged.
    struct Banking: Encodable {
        let start, end, ramp, slope: Float
        init(_ start: Float,_ end: Float,_ ramp: Float,_ degrees: Float) {
            self.start = start
            self.end = end
            self.ramp = ramp
            slope = tan(degrees * .pi / 180)
        }

        func crossSlope(at d: Float) -> Float {
            let t = min(1,max(0,min(d-start,end-d)/ramp))
            return slope*t*t*(3-2*t)
        }
    }

    private static func banks(_ id: String) -> [Banking] {
        switch id {
        case "gpnordschleife": return Nordschleife.banks
        // The historical line reaches the bowls later, after the old
        // start/finish loop. Use an average cross slope for this era.
        case "gpnurburgring1": return [Banking(13578,13738,27,11),Banking(18600,18704,22,9.5)]
        case "gpavus1": return [Banking(7470,8080,120,43)]
        case "gpmonza2": return [Banking(6080,7380,265,-38.66),Banking(8190,9460,265,-38.66)]
        case "gpindianapolis1":
            return [Float(300),925,2325,2925].map { Banking($0-45,$0+435,72,9.2) }
        case "gpindianapolis2": return [Banking(3455,3945,72,-9.2)]
        case "gpzandvoort5": return [Banking(814,1044,71,19),Banking(3710,4020,90,-18)]
        default: return []
        }
    }

    let banks: [Banking]
    func crossSlope(at d: Float) -> Float {
        if let ring { return ring.crossSlope(at:d) }
        for bank in banks where d >= bank.start && d <= bank.end { return bank.crossSlope(at:d) }
        return 0
    }

    let diagram: Diagram
    let layout: Layout
    let year: Int
    let accent: UInt32
    let name: String
    var venue: String { layout.venue }
    var length: Int { layout.length }
    var sections: Int { (length + Coast.block - 1) / Coast.block }
    var ring: Nordschleife? { layout.id == "gpnordschleife" ? Self.nordschleife : nil }
    var surroundings: Surroundings? { ring?.surroundings ?? Self.scenery[layout.id] }
    var subtitle: String { ring == nil ? layout.seasons : "Full lap · T13" }
    var credit: String { ring == nil ? "© OpenStreetMap contributors · Mapzen · F1DB" : Nordschleife.credit }
    var night: Bool { ["marina-bay","las-vegas","jeddah","lusail","yas-marina"].contains(venue) || (venue == "bahrain" && year >= 2014) }

    private init(_ layout: Layout, ordinal: Int) {
        self.layout = layout
        diagram = Diagram(layout)
        banks = Self.banks(layout.id)
        year = layout.seasons.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.max() ?? 0
        name = layout.name + (layout.seasons.isEmpty ? " · Full lap" : " · " + String(year))
        let palette: [UInt32] = [0xff6740,0x68dca0,0x54bbef,0xffcb49,0xaaa1fa,0xfd7eaf]
        accent = layout.seasons.isEmpty ? 0x62e6ab : palette[ordinal % palette.count] + UInt32(ordinal / palette.count) * 0x100
    }
    static func == (lhs: GrandPrix, rhs: GrandPrix) -> Bool { lhs.layout.id == rhs.layout.id }
    func hash(into hasher: inout Hasher) { hasher.combine(layout.id) }

    // Only build the metre table for courses that are sampled. Do not retain
    // meshes for unselected venues. The online map can also request a line.
    private let lock = NSLock()
    private var cached: Line?
    private var catalogue: GrandPrixScene.Sites?
    var sites: GrandPrixScene.Sites {
        let path = line
        lock.lock()
        defer { lock.unlock() }
        if let catalogue { return catalogue }
        let result = GrandPrixScene.Sites(self,path)
        catalogue = result
        return result
    }
    var line: Line {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let result = Line(self)
        cached = result
        return result
    }

    struct Line {
        let points: [V3]
        let heights: [Double]
        let low, high: Double
        let gain: Int
        let bridges: [Int]
        let cells: [SIMD2<Int>: [Int]]

        // Hermite interpolation in arc length keeps the short radius of a
        // hairpin even when its neighbours are long, sparse straights.
        private static func resample(_ data: [[Double]], length: Int) -> [SIMD2<Double>] {
            typealias XY = SIMD2<Double>
            var knots = [XY]()
            for xy in data {
                let p = XY(xy[0],xy[1])
                if let q = knots.last, distance(q,p) < 0.1 { continue }
                knots.append(p)
            }
            if distance(knots[0],knots.last!) < 0.1 { knots.removeLast() }
            let n = knots.count
            var path = [knots[0]], arc = [0.0]
            for i in 0..<n {
                let a = knots[(i+n-1)%n], b = knots[i], c = knots[(i+1)%n], d = knots[(i+2)%n]
                let span = distance(c,b)
                let v0 = (c-a) * (min(span,1.8*distance(a,b)) / (span+distance(a,b)))
                let v1 = (d-b) * (min(span,1.8*distance(c,d)) / (span+distance(c,d)))
                let count = max(3,Int(ceil(span/2)))
                for j in 1...count {
                    let t = Double(j)/Double(count), u = 1-t
                    let p = b + (c-b)*(t*t*(3-2*t)) + (v0*u - v1*t)*(t*u)
                    arc.append(arc.last! + distance(p,path.last!))
                    path.append(p)
                }
            }
            var segment = 0
            return (0..<length).map { i in
                let s = Double(i)*arc.last!/Double(length)
                while arc[segment+1] <= s { segment += 1 }
                let f = (s-arc[segment]) / (arc[segment+1]-arc[segment])
                return path[segment] + (path[segment+1]-path[segment])*f
            }
        }

        static func key(_ x: Float, _ z: Float) -> SIMD2<Int> {
            SIMD2(Int(floor(x/32)),Int(floor(z/32)))
        }

        init(_ circuit: GrandPrix) {
            let n = circuit.length
            let xy = Self.resample(circuit.layout.points, length:n)
            var heights = GrandPrixTerrain.profile(circuit)
            var grid = [SIMD2<Int>:[Int]]()
            for i in stride(from:0,to:n,by:2) {
                let key = Self.key(Float(xy[i].x),Float(xy[i].y))
                grid[key,default:[]].append(i)
            }
            // Surface DEMs collapse both roads into one. The identified
            // overpasses have known ordering, including the old Monza oval.
            let crossing: (under: Int, over: Int)?
            switch circuit.layout.id {
            case "gpsuzuka1": crossing = (2313,4690)
            case "gpsuzuka2": crossing = (2321,4690)
            case "gpmonza2": crossing = (3240,6958)
            default: crossing = nil
            }
            if let crossing {
                // Refine after spline interpolation so the deck is centred
                // on the actual intersection, even for sparse historical data.
                var gap = Double.infinity, upper = crossing.over, lower = crossing.under
                for i in (crossing.over-80)...(crossing.over+80) {
                    for j in (crossing.under-80)...(crossing.under+80) {
                        let d = distance_squared(xy[i],xy[j])
                        if d < gap { gap = d; upper = i; lower = j }
                    }
                }
                let lift = max(0,9.0 - (heights[upper]-heights[lower]))
                for delta in -150...150 {
                    let rise = lift*(0.5+0.5*cos(Double(delta)*Double.pi/150))
                    heights[upper+delta] += rise/2
                    heights[lower+delta] -= rise/2
                }
                bridges = [upper]
            } else {
                bridges = []
            }
            cells = grid
            points = (0..<n).map { V3(Float(xy[$0].x), Float(heights[$0]), Float(xy[$0].y)) }
            low = heights.min()!
            high = heights.max()!
            var climb = 0.0
            for i in 0..<n { climb += max(0,heights[(i+1)%n]-heights[i]) }
            gain = Int(climb.rounded())
            self.heights = heights
        }

        // Search outward in the same 32 m cells used for clearance checks.
        // Pescara alone has thousands of façades on a 25 km lap.
        func nearest(_ p: V3) -> Int {
            let origin = Self.key(p.x,p.z)
            var best = Float.infinity, closest = 0
            func visit(_ key: SIMD2<Int>) {
                guard let ids = cells[key] else { return }
                for i in ids {
                    let d = p-points[i], r = d.x*d.x+d.z*d.z
                    if r < best { closest = i; best = r }
                }
            }
            visit(origin)
            for radius in 1...12 {
                for j in -radius..<radius {
                    visit(SIMD2(origin.x+j,origin.y-radius))
                    visit(SIMD2(origin.x-j,origin.y+radius))
                    visit(SIMD2(origin.x-radius,origin.y-j))
                    visit(SIMD2(origin.x+radius,origin.y+j))
                }
                if best <= Float(radius*radius*32*32) { return closest }
            }
            if !best.isFinite {
                for key in cells.keys { visit(key) }
            }
            return closest
        }

        func clear(_ p: V3, radius: Float) -> Bool {
            let a = Self.key(p.x-radius,p.z-radius), b = Self.key(p.x+radius,p.z+radius)
            for x in a.x...b.x {
                for z in a.y...b.y {
                    guard let ids = cells[SIMD2(x,z)] else { continue }
                    for i in ids {
                        let d = points[i] - p
                        if d.x*d.x + d.z*d.z < radius*radius { return false }
                    }
                }
            }
            return true
        }

        func profile(_ meters: Double) -> (grade: Double, elevation: Double) {
            let n = heights.count
            let d = meters - floor(meters / Double(n))*Double(n)
            let i = min(Int(d),n-1)
            let rise = heights[(i+1)%n]-heights[i]
            return (100*rise / sqrt(max(0.01,1-rise*rise)), heights[i]+rise*(d-Double(i)))
        }

        func sample(_ meters: Float) -> RoadPoint {
            let n = points.count
            let d = meters - floor(meters / Float(n))*Float(n)
            let i = min(Int(d),n-1), f = d-Float(i)
            let p = points[i], q = points[(i+1)%n]
            let a = q - points[(i+n-1)%n], b = points[(i+2)%n] - p
            let frame = a + (b-a)*f
            let right = normalize(V3(-frame.z,0,frame.x))
            let rise = Float(heights[(i+1)%n]-heights[i])
            let forward = cross(up,right)*sqrt(max(0,1-rise*rise)) + up*rise
            return RoadPoint(p:p+(q-p)*f,forward:forward,right:right,phase:d*(2 * .pi / Float(n)))
        }
    }
}

extension GrandPrix {
    var aliases: String {
        if let ring { return "Nuerburgring Green Hell Grüne Hölle Full lap T13 20.832 km " + ring.sections.map(\.name).joined(separator:" ") }
        switch venue {
        case "nurburgring": return "Nuerburgring"
        case "austin": return "Circuit of the Americas"
        case "bahrain": return "Sakhir Bahrain International Circuit"
        case "catalunya": return "Montmeló Barcelona"
        case "clermont-ferrand": return "Charade"
        case "imola": return "Enzo e Dino Ferrari"
        case "interlagos": return "São Paulo José Carlos Pace"
        case "jacarepagua": return "Rio de Janeiro Nelson Piquet"
        case "madring": return "Madrid"
        case "mexico-city": return "Hermanos Rodríguez"
        case "monaco": return "Monte Carlo"
        case "montreal": return "Gilles Villeneuve"
        case "monza": return "Autodromo Nazionale"
        case "paul-ricard": return "Le Castellet"
        case "portimao": return "Algarve"
        case "spielberg": return year < 1997 ? "Österreichring" : "Red Bull Ring A1-Ring"
        case "yas-marina": return "Abu Dhabi"
        default: return ""
        }
    }

    func matches(_ term: String) -> Bool {
        if let year = Int(term), year > 1900 {
            return layout.seasons.split(separator:",").contains { range in
                let years = range.split(separator:"-").compactMap { Int($0) }
                return year >= (years.first ?? 0) && year <= (years.last ?? 0)
            }
        }
        return term.isEmpty || [layout.name,venue,layout.seasons,layout.country,aliases]
            .contains(where: { $0.localizedStandardContains(term) })
    }

    var street: Bool {
        ["adelaide","ain-diab","baku","caesars-palace","dallas","detroit","jeddah","las-vegas","long-beach","madring",
         "marina-bay","monaco","montjuic","pedralbes","phoenix","porto","valencia"].contains(venue)
    }
    var desert: Bool { ["bahrain","lusail","yas-marina","jeddah","riverside","las-vegas","caesars-palace"].contains(venue) }
    var ground: UInt32 { street ? 0x92908a : desert ? 0xd1ae79 : 0x76974c }

    func visibleBlocks(_ block: Int) -> [Int] {
        let samples = line.points
        let here = samples[min(length-1,max(0,block*Coast.block+50))]
        return (0..<sections).filter { i in
            let d = samples[min(length-1,i*Coast.block+50)] - here
            return d.x*d.x + d.z*d.z <= 500*500
        }
    }
}

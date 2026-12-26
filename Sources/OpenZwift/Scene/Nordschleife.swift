import Foundation
import simd

/// Today's self-contained T13 loop. It has no championship season or GP pit
/// straight and must never take over the 22,835 m course's records.
struct Nordschleife: Decodable {
    let layout: GrandPrix.Layout
    let surroundings: GrandPrix.Surroundings
    let sections: [Section]
    let terrain: [[Int]]
    let crossfall: [Float]

    struct Section: Codable {
        let start: Int
        let name: String
        let width: Float
    }

    static let credit = "© OpenStreetMap contributors · ©GeoBasis-DE / LVermGeoRP2026"

    func section(at station: Int) -> Section {
        let d = (station % layout.length + layout.length) % layout.length
        return sections.last(where:{ $0.start <= d }) ?? sections[0]
    }

    // Measured across the road at 12,120 and 17,045 metres. The steepest
    // part is the inner concrete. The asphalt bypass keeps a gentler slope.
    static let banks = [
        GrandPrix.Banking(12030,12210,42,17.2),
        GrandPrix.Banking(16992,17086,27,14.6)
    ]
    static let concrete: ClosedRange<Float> = -4.25...0.8

    func crossSlope(at d: Float) -> Float {
        let n = crossfall.count-1
        let f = max(0,min(Float(n),d*Float(n)/Float(layout.length)))
        let i = min(Int(f),n-1)
        let slope = crossfall[i]+(crossfall[i+1]-crossfall[i])*(f-Float(i))
        for bank in Self.banks where bank.start <= d && d <= bank.end {
            let blend = bank.crossSlope(at:d)/bank.slope
            return slope+(0.138-slope)*blend
        }
        return slope
    }

    func lift(at d: Float, across x: Float) -> Float {
        let outer = crossSlope(at:d)
        if x < -1.5 {
            for bank in Self.banks where bank.start <= d && d <= bank.end {
                let blend = bank.crossSlope(at:d)/bank.slope
                return outer*x+(max(-4.25,x)+1.5)*(bank.slope-outer)*blend
            }
        }
        return x*outer
    }

    static func deck(_ i: Int) -> Bool {
        (1898..<1962).contains(i) || (8028..<8046).contains(i) || (17918..<17946).contains(i)
    }

    static func apron(_ i: Int, _ side: Float) -> Bool {
        side > 0 && (i >= 20710 || i < 210 || (19200..<19450).contains(i))
    }

    /// Convert geographic data once per venue. Both sides of the pavement,
    /// its rail and the catch fence share cross-sections at the block seams.
    struct Survey {
        typealias Key = SIMD2<Int>
        let width: [Float]
        let rails, fences: [SIMD2<Float>]
        let ground: [Key:Float]
        let woodland: Set<Key>

        init(_ ring: Nordschleife, _ line: GrandPrix.Line) {
            let count = ring.layout.length
            var widths = [Float]()
            widths.reserveCapacity(count)
            for i in 0..<count {
                widths.append(ring.section(at:i).width/2)
            }
            // Width changes in the map are stepped. Feather them into a
            // 30 m taper, including the last few metres before T13.
            width = (0..<count).map { d in
                var sum: Float = 0
                for j in -15...15 { sum += widths[(d+j+count)%count] }
                return sum/31
            }
            rails = Self.offsets(ring,line,"barrier")
            fences = Self.offsets(ring,line,"fence")
            let datum = Float(ring.surroundings.elevation[0])-line.points[0].y
            var grid = [Key:Float](minimumCapacity:ring.terrain.count)
            for node in ring.terrain {
                grid[Key(node[0],node[1])] = Float(node[2])/10-datum
            }
            ground = grid
            woodland = Self.forest(ring)
        }

        // Scan-convert forest boundaries at the same spacing as the height
        // grid. A clearing remains open even on densely wooded parts of the lap.
        private static func forest(_ ring: Nordschleife) -> Set<Key> {
            var cells = Set<Key>()
            for wood in ring.surroundings.features where wood.kind == "wood" {
                let pts = wood.points
                guard pts.count >= 3 else { continue }
                let rows = pts.map { Int(floor($0[1]/10)) }
                for row in rows.min()!...rows.max()! {
                    let z = Float(row)*10+5
                    var cuts = [Int]()
                    var a = pts.last!
                    for b in pts {
                        if (a[1] > z) != (b[1] > z) {
                            let x = a[0]+(b[0]-a[0])*((z-a[1])/(b[1]-a[1]))
                            cuts.append(Int(ceil(x/10-0.5)))
                        }
                        a = b
                    }
                    cuts.sort()
                    for i in stride(from:1,to:cuts.count,by:2) {
                        for col in cuts[i-1]..<cuts[i] { cells.insert(Key(col,row)) }
                    }
                }
            }
            return cells
        }

        // Project each guardrail into lap coordinates. Prefer the near edge
        // when there are two rows. Discard paths crossing or leading away
        // from the circuit. Zero denotes an opening in the survey.
        private static func offsets(_ ring: Nordschleife,_ line: GrandPrix.Line,_ kind: String) -> [SIMD2<Float>] {
            let count = ring.layout.length
            var values = Array(repeating:SIMD2<Float>.zero,count:count)
            for item in ring.surroundings.features where item.kind == kind {
                for (a,b) in zip(item.points,item.points.dropFirst()) {
                    let p = V3(a[0],0,a[1]), v = V3(b[0],0,b[1])-p
                    let steps = max(1,Int(ceil(length(v)/1.8)))
                    for j in 0...steps {
                        let q = p+v*(Float(j)/Float(steps))
                        let i = line.nearest(q)
                        let road = line.sample(Float(i))
                        let lateral = dot(q-road.p,road.right)
                        let side = lateral < 0 ? 0 : 1
                        let span = abs(lateral)
                        guard span >= 2.5, span < (kind == "fence" ? 48 : 34) else { continue }
                        if values[i][side] == 0 || values[i][side] > span {
                            values[i][side] = span
                        }
                    }
                }
            }
            // The nearest-point index samples every second metre. Suppress
            // small survey kinks and fill gaps between adjacent map ways.
            return stride(from:0,to:count,by:2).map { i in
                var result = SIMD2<Float>.zero
                for side in 0...1 {
                    var total: Float = 0, weight: Float = 0
                    for j in stride(from:-8,through:8,by:2) {
                        let sample = values[(count+i+j)%count][side]
                        if sample == 0 { continue }
                        let w = Float(10-abs(j))
                        total += sample*w
                        weight += w
                    }
                    if weight > 0 { result[side] = total/weight }
                }
                return result
            }
        }

        func height(_ p: V3) -> Float {
            let x = p.x/10, z = p.z/10
            let a = Int(floor(x)), b = Int(floor(z))
            let u = x-Float(a), v = z-Float(b)
            guard let h00 = ground[Key(a,b)], let h10 = ground[Key(a+1,b)],
                  let h01 = ground[Key(a,b+1)], let h11 = ground[Key(a+1,b+1)] else { return p.y }
            return (h00*(1-u)+h10*u)*(1-v)+(h01*(1-u)+h11*u)*v
        }

        /// Preserve the Eifel hills all the way up to the verge. Depress all
        /// corners of any 10 m tile touching the carriageway, even where an
        /// adjacent switchback is higher, or the terrain includes a bridge.
        func tiles(_ c: GrandPrix,_ line: GrandPrix.Line,
                   _ marks: [(center: V3, radius: Float)]) -> [[GrandPrixTerrain.Tile]] {
            var heights = ground
            // Clear the stepped pads beneath the camps, T13 pit lane and
            // tourist entrance. Leave the castle on its own elevated hill.
            for (p,radius) in marks where radius < 80 {
                let x = Int((p.x/10).rounded()), z = Int((p.z/10).rounded())
                let r = Int(ceil(radius/10))+1
                for u in (x-r)...(x+r) {
                    for v in (z-r)...(z+r) {
                        let key = Key(u,v)
                        guard let y = heights[key], y > p.y-0.3 else { continue }
                        let dx = Float(u)*10-p.x, dz = Float(v)*10-p.z
                        if dx*dx+dz*dz < (radius+7)*(radius+7) {
                            heights[key] = p.y-0.3
                        }
                    }
                }
            }
            for i in stride(from:0,to:c.length,by:4) {
                let p = line.points[i]
                let x = Int((p.x/10).rounded()), z = Int((p.z/10).rounded())
                let bed = p.y-abs(c.crossSlope(at:Float(i)))*6.5-0.55
                let ceiling = Nordschleife.deck(i) ? p.y-7.5 : bed
                for u in (x-2)...(x+2) {
                    for v in (z-2)...(z+2) {
                        let key = Key(u,v)
                        guard let y = heights[key], y > ceiling else { continue }
                        let dx = Float(u)*10-p.x, dz = Float(v)*10-p.z
                        if dx*dx+dz*dz < 21*21 { heights[key] = ceiling }
                    }
                }
            }
            var blocks = Array(repeating:[GrandPrixTerrain.Tile](),count:c.sections)
            for key in heights.keys.sorted(by:{ $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }) {
                let x = Float(key.x)*10, z = Float(key.y)*10
                guard let h0 = heights[key],let h1 = heights[key &+ Key(1,0)],
                      let h2 = heights[key &+ Key(1,1)],let h3 = heights[key &+ Key(0,1)] else { continue }
                let index = line.nearest(V3(x+5,h0,z+5))/Coast.block
                blocks[index].append(.init(a:V3(x,h0,z),b:V3(x+10,h1,z),
                                           c:V3(x+10,h2,z+10),d:V3(x,h3,z+10)))
            }
            return blocks
        }
    }
}

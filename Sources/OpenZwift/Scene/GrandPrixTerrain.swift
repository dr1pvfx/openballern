import Foundation

enum GrandPrixTerrain {
    /// Cyclic linear interpolation followed by a pair of rolling windows.
    /// Radar heights include buildings, grandstands and trees. Filter those
    /// short spikes before converting metre deltas to trainer resistance.
    static func profile(_ circuit: GrandPrix) -> [Double] {
        let n = circuit.length
        let dem = circuit.surroundings?.elevation ?? []
        let samples = dem.count >= 4 ? dem : reconstruction(circuit)
        let last = samples.count-1
        var h = (0..<n).map { i -> Double in
            let x = Double(i*last)/Double(n)
            let j = Int(x)
            return samples[j] + (x-Double(j))*(samples[j+1]-samples[j])
        }
        // The 1 m laser survey has no canopy returns. Keep crests and compressions.
        let radius = circuit.ring != nil ? 5 : dem.isEmpty ? 16 : 42
        for _ in 0..<2 {
            var total = (-radius...radius).reduce(0.0) { $0 + h[($1+n)%n] }
            var smooth = [Double]()
            smooth.reserveCapacity(n)
            for i in 0..<n {
                smooth.append(total/Double(radius*2+1))
                total += h[(i+radius+1)%n]-h[(i+n-radius)%n]
            }
            h = smooth
        }
        // A periodic grade envelope clips residual cliffs at bridges and
        // embankments without changing the level on the other side of a lap.
        for i in 1...2*n { h[i%n] = min(h[i%n], h[(i-1)%n]+0.17) }
        for i in (0..<2*n).reversed() { h[i%n] = min(h[i%n], h[(i+1)%n]+0.17) }
        let base = h.min()!
        return h.map { $0-base+8 }
    }

    /// Approximate undulations on historical layouts without a registered
    /// height source. Heights are relative to the lowest point on the ride.
    private static func reconstruction(_ c: GrandPrix) -> [Double] {
        switch c.venue {
        case "nurburgring" where c.length > 10000:
            return [300,282,260,272,216,239,197,125,94,34,0,9,65,112,127,164,203,220,236,262,299,280,290,300]
        case "spa-francorchamps": return [28,14,0,37,48,74,89,101,93,76,45,33,24,12,17,28]
        case "monaco": return [2,15,37,42,30,18,8,7,10,3,0,2,2,0,1,2]
        case "clermont-ferrand","rouen","mont-tremblant","pescara","mosport","monsanto":
            return [32,12,0,15,52,84,65,80,54,24,32]
        case "fuji","montjuic","bremgarten","spielberg","istanbul","brands-hatch","aida","kyalami","watkins-glen",
             "portimao","mugello","suzuka","interlagos","nurburgring","donington","dijon","jarama","imola","austin":
            return [12,27,18,0,8,31,43,32,38,21,12]
        case "baku","bahrain","jerez","hungaroring","estoril","zolder","catalunya","zandvoort","riverside","nivelles",
             "east-london","reims","porto","sepang","buddh","paul-ricard","pedralbes","magny-cours":
            return [4,9,12,7,13,22,18,5,0,4]
        case "silverstone","monza","bugatti","hockenheimring","valencia","madring","shanghai":
            return [4,6,9,5,3,0,4]
        default: return [0,0]
        }
    }
}

extension GrandPrixTerrain {
    struct Tile {
        let a, b, c, d: V3
    }

    /// Build a single continuous ground surface for the whole venue. A
    /// shoulder swept 90 m out from an elevated bend can otherwise cut
    /// straight through an adjacent valley or the road below a bridge.
    static func tiles(_ circuit: GrandPrix,_ line: GrandPrix.Line) -> [[Tile]] {
        struct Node {
            var limit = Float.infinity
            var nearest = Float.infinity
            var height: Float = 0
            var owner = 0
        }
        let step: Float = 20
        var nodes = [SIMD2<Int>:Node]()
        for i in stride(from:0,to:circuit.length,by:8) {
            let p = line.points[i]
            let floorY = p.y-abs(circuit.crossSlope(at:Float(i)))*6.5
            let x = Int((p.x/step).rounded()), z = Int((p.z/step).rounded())
            for u in (x-4)...(x+4) {
                for v in (z-4)...(z+4) {
                    let dx = Float(u)*step-p.x, dz = Float(v)*step-p.z
                    let d2 = dx*dx+dz*dz
                    let key = SIMD2(u,v)
                    var node = nodes[key] ?? Node()
                    // All corners of any cell containing a road point must
                    // stay below that road, including its lower banked edge.
                    if d2 < 34*34 { node.limit = min(node.limit,floorY-1.1) }
                    if d2 < node.nearest {
                        node.nearest = d2
                        node.owner = i/Coast.block
                        node.height = floorY-1.1-d2*0.0007
                    }
                    nodes[key] = node
                }
            }
        }
        func point(_ key: SIMD2<Int>) -> V3 {
            let n = nodes[key]!
            return V3(Float(key.x)*step,min(n.limit,n.height),Float(key.y)*step)
        }
        var result = Array(repeating:[Tile](),count:circuit.sections)
        for key in nodes.keys.sorted(by:{ $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }) {
            let b = SIMD2(key.x+1,key.y), c = SIMD2(key.x+1,key.y+1), d = SIMD2(key.x,key.y+1)
            guard nodes[b] != nil, nodes[c] != nil, nodes[d] != nil else { continue }
            let tile = Tile(a:point(key),b:point(b),c:point(c),d:point(d))
            result[nodes[key]!.owner].append(tile)
        }
        return result
    }
}

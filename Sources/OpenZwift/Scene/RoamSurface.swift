import Foundation
import simd

/// The simulation and the renderer share a single local east/north frame.
/// The 3D scene uses negative Z for north and positive Y for elevation.
extension RoamPose {
    var roadPoint: RoadPoint {
        let x = Float(sin(bearing)), z = -Float(cos(bearing))
        return RoadPoint(p: V3(Float(xy.x), Float(elevation), -Float(xy.y)),
                         forward: normalize(V3(x, Float(grade / 100), z)),
                         right: V3(-z, 0, x), phase: 0)
    }
}

/// A read-only physics view of one streamed mesh. Built on the scenery actor,
/// then published with the corresponding triangles in one snapshot. Bins
/// reference only the footprints and road faces actually drawn in this patch.
struct RoamSurface: Sendable {
    private typealias Bin = SIMD2<Int>
    private static let width = 24.0
    private static let radius = 390.0

    private struct Deck: Sendable {
        let a, b, c, d: SceneryPoint
        let heights: SIMD4<Double>
        let water, bridge: Bool

        // Interpolate the same two triangles as WorldMesh.quad. Sampling the
        // DEM directly here would miss deck thickness and cambers on hills.
        func height(_ p: SceneryPoint) -> Double? {
            let r = p - a
            func triangle(_ v: SceneryPoint, _ w: SceneryPoint, _ h: Double, _ k: Double) -> Double? {
                let area = v.x*w.y - v.y*w.x
                guard abs(area) > 1e-10 else { return nil }
                let s = (r.x*w.y - r.y*w.x) / area
                let t = (v.x*r.y - v.y*r.x) / area
                guard s >= -1e-7, t >= -1e-7, s+t <= 1.0000001 else { return nil }
                return heights.x + s*(h-heights.x) + t*(k-heights.x)
            }
            return triangle(b-a,c-a,heights.y,heights.z) ?? triangle(c-a,d-a,heights.z,heights.w)
        }
    }

    private let land: RealSceneryTerrain
    private let coverage: Set<RealTileID>?
    private var decks = [Deck]()
    private var streets = [Bin:[Int]]()
    private var obstacles = [RealMapFeature]()
    private var footprints = [Bin:[Int]]()
    private(set) var hasRoads = false

    init(land: RealSceneryTerrain, coverage: Set<RealTileID>? = nil) {
        self.land = land
        self.coverage = coverage
    }

    private static func bin(_ point: SceneryPoint) -> Bin {
        Bin(Int(floor(point.x / width)), Int(floor(point.y / width)))
    }

    private static func index(_ id: Int, low: SceneryPoint, high: SceneryPoint, into bins: inout [Bin:[Int]]) {
        let a = bin(low), b = bin(high)
        guard a.x <= b.x, a.y <= b.y else { return }
        for y in a.y...b.y {
            for x in a.x...b.x { bins[Bin(x,y),default:[]].append(id) }
        }
    }

    mutating func addDeck(_ edge: (SceneryPoint,SceneryPoint), _ next: (SceneryPoint,SceneryPoint),
                          heights: SIMD4<Double>, water: Bool, bridge: Bool) {
        let deck = Deck(a:edge.0,b:edge.1,c:next.1,d:next.0,heights:heights,water:water,bridge:bridge)
        let low = simd_min(simd_min(deck.a,deck.b),simd_min(deck.c,deck.d))
        let high = simd_max(simd_max(deck.a,deck.b),simd_max(deck.c,deck.d))
        Self.index(decks.count,low:simd_max(low,land.center-520),high:simd_min(high,land.center+520),into:&streets)
        decks.append(deck)
        if !water { hasRoads = true }
    }

    mutating func addObstacle(_ shape: RealMapFeature) {
        // Arcades, elevated floors and overhangs leave room for a cyclist.
        if shape.layer == "building", (Double(shape.tags["render_min_height"] ?? "") ?? 0) >= 2.1 { return }
        Self.index(obstacles.count,low:simd_max(shape.lo,land.center-520),
                   high:simd_min(shape.hi,land.center+520),into:&footprints)
        obstacles.append(shape)
    }

    func contains(_ xy: SceneryPoint) -> Bool {
        guard length_squared(xy-land.center) <= Self.radius*Self.radius else { return false }
        guard let coverage else { return true }
        let fix = land.track.map.unproject(xy,elevation:0)
        let uv = RealTileID.position(fix,zoom:14)
        return coverage.contains(RealTileID(z:14,x:Int(floor(uv.x)) & 16383,y:Int(floor(uv.y))))
    }

    func height(at xy: SceneryPoint) -> Double? {
        guard contains(xy) else { return nil }
        var result = land.ground(xy)
        if let candidates = streets[Self.bin(xy)] {
            for i in candidates where !decks[i].water {
                if let h = decks[i].height(xy) { result = max(result,h) }
            }
        }
        return result
    }

    /// Footprint parity preserves courtyards, islands and concave banks.
    private func intersects(_ xy: SceneryPoint, layer: String) -> Bool {
        guard let candidates = footprints[Self.bin(xy)] else { return false }
        for i in candidates {
            let shape = obstacles[i]
            guard shape.layer == layer, xy.x >= shape.lo.x, xy.y >= shape.lo.y,
                  xy.x <= shape.hi.x, xy.y <= shape.hi.y else { continue }
            var inside = false
            for ring in shape.paths {
                guard var a = ring.last else { continue }
                for b in ring {
                    if (a.y > xy.y) != (b.y > xy.y),
                       xy.x < a.x + (b.x-a.x)*(xy.y-a.y)/(b.y-a.y) {
                        inside.toggle()
                    }
                    a = b
                }
            }
            if inside { return true }
        }
        return false
    }

    func insideBuilding(_ xy: SceneryPoint) -> Bool {
        length_squared(xy-land.center) <= 520*520 && intersects(xy,layer:"building")
    }

    func blocked(at xy: SceneryPoint) -> Bool {
        guard contains(xy), !insideBuilding(xy) else { return true }
        var waterway = false
        if let candidates = streets[Self.bin(xy)] {
            for i in candidates {
                let deck = decks[i]
                guard deck.bridge || deck.water, deck.height(xy) != nil else { continue }
                if deck.bridge && !deck.water { return false }
                waterway = true
            }
        }
        return waterway || intersects(xy,layer:"water")
    }

    func nearestRoad(to xy: SceneryPoint, within: Double) -> (point: SceneryPoint, direction: SceneryPoint)? {
        guard within.isFinite, within >= 0, length_squared(xy-land.center) <= 520*520 else { return nil }
        let radius = min(1024,within)
        let low = Self.bin(simd_max(land.center-520,xy-radius))
        let high = Self.bin(simd_min(land.center+520,xy+radius))
        var nearest: (SceneryPoint,SceneryPoint)?
        var best = radius*radius
        for y in low.y...high.y {
            for x in low.x...high.x {
                guard let candidates = streets[Bin(x,y)] else { continue }
                for i in candidates {
                    let deck = decks[i]
                    if deck.water { continue }
                    let a = (deck.a+deck.b)*0.5
                    let line = (deck.c+deck.d)*0.5 - a
                    let squared = length_squared(line)
                    guard squared > 1e-8 else { continue }
                    let p = a + line * min(1,max(0,dot(xy-a,line) / squared))
                    let d = length_squared(p-xy)
                    guard d <= best, !blocked(at:p) else { continue }
                    nearest = (p,line / sqrt(squared))
                    best = d
                }
            }
        }
        return nearest
    }
}

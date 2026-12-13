import Foundation
import simd

/// East and north in the GPX track's tangent plane.
typealias SceneryPoint = SIMD2<Double>

/// Sample across tile boundaries. Terrarium pixels are cell centres, so the
/// two half pixels along any shared border use neighbours from both tiles.
struct RealTerrainSource {
    let tiles: [RealTileID:RealHeightTile]

    func elevation(_ p: GeoPoint) -> Double? {
        guard !tiles.isEmpty else { return nil }
        let uv = RealTileID.position(p,zoom:12)*256-0.5
        let x = Int(floor(uv.x)), y = Int(floor(uv.y))
        let dx = uv.x-Double(x), dy = uv.y-Double(y)
        func pixel(_ i: Int,_ j: Int) -> Double? {
            let key = RealTileID(z:12,x:(i>>8)&4095,y:j>>8)
            guard let tile = tiles[key] else { return nil }
            let value = Double(tile.heights[(j&255)*256+(i&255)])
            return (-600...9200).contains(value) ? value : nil
        }
        guard let a = pixel(x,y), let b = pixel(x+1,y),
              let c = pixel(x,y+1), let d = pixel(x+1,y+1) else { return nil }
        return (a+(b-a)*dx)*(1-dy)+(c+(d-c)*dx)*dy
    }
}

/// A spatial index keeps GPX queries local, even on a 500 km route.
/// Only the narrow verge is fitted to the track. Heights further out come
/// directly from the DEM, including on folded and winding routes.
struct RealRoadbed {
    private struct Span {
        let start, delta: SceneryPoint
        let y, rise, scale: Double
    }
    private var bins = [SIMD2<Int>:[Span]]()
    private static let width = 64.0

    init(_ track: RealTrack, distance: Double) {
        let lo = Int(floor((distance-320)/6))*6
        let hi = Int(min(track.length+180,distance+880))
        var previous = track.sample(Float(lo)).p
        for meter in stride(from:lo+6,through:hi,by:6) {
            let q = track.sample(Float(meter)).p
            let a = SceneryPoint(Double(previous.x),-Double(previous.z))
            let b = SceneryPoint(Double(q.x),-Double(q.z))
            let line = b-a
            let span = Span(start:a,delta:line,y:Double(previous.y),rise:Double(q.y-previous.y),
                            scale:1/max(length_squared(line),1e-8))
            let lower = simd_min(a,b)/Self.width-1
            let upper = simd_max(a,b)/Self.width+1
            for i in Int(floor(lower.x))...Int(floor(upper.x)) {
                for j in Int(floor(lower.y))...Int(floor(upper.y)) {
                    bins[SIMD2(i,j),default:[]].append(span)
                }
            }
            previous = q
        }
    }

    func nearest(_ p: SceneryPoint) -> (distance: Double,height: Double) {
        let key = SIMD2(Int(floor(p.x/Self.width)),Int(floor(p.y/Self.width)))
        guard let spans = bins[key] else { return (.infinity,0) }
        var best = Double.infinity, y = 0.0
        for line in spans {
            let d = p-line.start
            let t = min(1,max(0,dot(d,line.delta)*line.scale))
            let error = length_squared(d-line.delta*t)
            if error < best {
                best = error
                y = line.y+t*line.rise
            }
        }
        return (sqrt(best),y)
    }
}

/// A shared six-metre grid for map polygons and relief. Sampling a road or
/// a wall uses the same triangle diagonal as the corresponding terrain cell.
struct RealSceneryTerrain {
    static let step = 6.5
    static let cells = 160
    let origin: SceneryPoint
    let center: SceneryPoint
    let source: RealTerrainSource
    let road: RealRoadbed
    let track: RealTrack
    let fallback: Double
    private var heights = [Double]()
    private var cover = [Cover](repeating:.open,count:cells*cells)

    enum Cover: Int {
        case open, city, farm, sand, rock, grass, park, woodland, water
        var rgb: UInt32 {
            switch self {
            case .open: return 0x9bad78
            case .city: return 0xb9b5a7
            case .farm: return 0xc3bb5a
            case .sand: return 0xe9cb92
            case .rock: return 0x9b9792
            case .grass: return 0x8dbf5e
            case .park: return 0x81b958
            case .woodland: return 0x467c4b
            case .water: return 0x08249ac0
            }
        }
    }

    init(track: RealTrack,distance: Double,at center: SceneryPoint,tiles: [RealTileID:RealHeightTile],
         areas: [RealMapFeature]) {
        self.center = center
        self.track = track
        source = RealTerrainSource(tiles:tiles)
        road = RealRoadbed(track,distance:distance)
        fallback = track.elevation(at:distance)
        let grid = center/Self.step
        origin = (SceneryPoint(floor(grid.x),floor(grid.y))-Double(Self.cells/2))*Self.step
        for shape in areas where shape.kind == 3 {
            if let material = Self.land(shape) { rasterize(shape,material) }
        }
        heights.reserveCapacity((Self.cells+1)*(Self.cells+1))
        for j in 0...Self.cells {
            for i in 0...Self.cells {
                let p = origin+SceneryPoint(Double(i),Double(j))*Self.step
                let base = source.elevation(track.map.unproject(p,elevation:0)) ?? fallback
                let nearest = road.nearest(p)
                let blend = min(1,max(0,(nearest.distance-12)/46))
                let t = blend*blend*(3-2*blend)
                let apron = nearest.height-0.39
                let level = apron+(base-apron)*t
                let cell = min(Self.cells-1,j)*Self.cells+min(Self.cells-1,i)
                heights.append(cover[cell] == .water ? min(level,base) : level)
            }
        }
    }

    private static func land(_ shape: RealMapFeature) -> Cover? {
        switch shape.layer {
        case "water": return .water
        case "park": return .park
        case "landuse","landcover":
            switch shape.category {
            case "wood","forest","orchard": return .woodland
            case "wetland","grass","grassland","meadow","pitch","cemetery","park":
                return shape.tags["subclass"] == "park" || shape.category == "park" ? .park : .grass
            case "sand","beach": return .sand
            case "rock","bare_rock","scree": return .rock
            case "farmland","vineyard","farm": return .farm
            case "residential","industrial","commercial","retail","school","university","hospital","railway": return .city
            default: return nil
            }
        default: return nil
        }
    }

    private mutating func rasterize(_ feature: RealMapFeature,_ kind: Cover) {
        let first = max(0,Int(floor((feature.lo.y-origin.y)/Self.step)))
        let last = min(Self.cells,Int(ceil((feature.hi.y-origin.y)/Self.step)))
        guard first < last else { return }
        var scan = [[Double]](repeating:[],count:last-first)
        for ring in feature.paths {
            for index in ring.indices {
                let a = (ring[index]-origin)/Self.step-0.5
                let b = (ring[(index+1)%ring.count]-origin)/Self.step-0.5
                let lo = max(first,Int(ceil(min(a.y,b.y)))), hi = min(last,Int(ceil(max(a.y,b.y))))
                guard lo < hi else { continue }
                let slope = (b.x-a.x)/(b.y-a.y)
                for j in lo..<hi {
                    scan[j-first].append(a.x+(Double(j)-a.y)*slope)
                }
            }
        }
        for j in first..<last {
            let row = scan[j-first].sorted()
            for k in stride(from:1,to:row.count,by:2) {
                let lo = max(0,Int(ceil(row[k-1]))), hi = min(Self.cells,Int(ceil(row[k])))
                guard lo < hi else { continue }
                for i in lo..<hi where cover[j*Self.cells+i].rawValue < kind.rawValue {
                    cover[j*Self.cells+i] = kind
                }
            }
        }
    }

    func material(_ p: SceneryPoint) -> Cover {
        let v = (p-origin)/Self.step
        guard v.x >= 0,v.y >= 0,v.x < Double(Self.cells),v.y < Double(Self.cells) else { return .open }
        return cover[Int(v.y)*Self.cells+Int(v.x)]
    }

    func ground(_ p: SceneryPoint) -> Double {
        let v = (p-origin)/Self.step
        let i = min(Self.cells-1,max(0,Int(floor(v.x))))
        let j = min(Self.cells-1,max(0,Int(floor(v.y))))
        let a = min(1,max(0,v.x-Double(i))), b = min(1,max(0,v.y-Double(j)))
        let k = j*(Self.cells+1)+i
        let h0 = heights[k], h1 = heights[k+1], h2 = heights[k+Self.cells+1], h3 = heights[k+Self.cells+2]
        if a >= b { return h0+a*(h1-h0)+b*(h3-h1) }
        return h0+b*(h2-h0)+a*(h3-h2)
    }

    func point(_ p: SceneryPoint,_ lift: Double = 0) -> V3 {
        V3(Float(p.x),Float(ground(p)+lift),-Float(p.y))
    }

    func draw(_ m: inout WorldMesh) {
        var row = [V3]()
        for j in 0...Self.cells {
            var next = [V3]()
            next.reserveCapacity(Self.cells+1)
            for i in 0...Self.cells {
                let xy = origin+SceneryPoint(Double(i),Double(j))*Self.step
                next.append(V3(Float(xy.x),Float(heights[j*(Self.cells+1)+i]),-Float(xy.y)))
                guard i>0,j>0 else { continue }
                let kind = cover[(j-1)*Self.cells+(i-1)]
                let tint = kind.rgb
                m.quad(row[i-1],row[i],next[i],next[i-1],tint)
            }
            row = next
        }
        guard !source.tiles.isEmpty else { return }
        // Low resolution terrain beyond the road, from the same resident
        // tiles. Unavailable corners stay open instead of inventing hills.
        let stride = Self.step*8
        var prior = [V3?]()
        for j in -39...39 {
            var now = [V3?]()
            for i in -39...39 {
                let p = origin+Double(Self.cells/2)*Self.step+SceneryPoint(Double(i),Double(j))*stride
                let h = source.elevation(track.map.unproject(p,elevation:0))
                now.append(h.map { V3(Float(p.x),Float($0)-0.25,-Float(p.y)) })
                let k = i+39
                if i == -39 || j == -39 || ((-9...10).contains(i) && (-9...10).contains(j)) { continue }
                if let a = prior[k-1], let b = prior[k], let c = now[k], let d = now[k-1] {
                    m.quad(a,b,c,d,0x80966e)
                }
            }
            prior = now
        }
    }
}

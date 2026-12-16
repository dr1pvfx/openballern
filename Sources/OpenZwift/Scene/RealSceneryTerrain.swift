import Foundation
import simd

/// East and north in the GPX track's tangent plane.
typealias SceneryPoint = SIMD2<Double>

/// Sample across tile boundaries. Terrarium pixels are cell centres, so the
/// two half pixels along any shared border use neighbours from both tiles.
struct RealTerrainSource: Sendable {
    let tiles: [RealTileID:RealHeightTile]

    func elevation(_ p: GeoPoint, extendEdges: Bool = false) -> Double? {
        guard !tiles.isEmpty else { return nil }
        let uv = RealTileID.position(p,zoom:12)*256-0.5
        let x = Int(floor(uv.x)), y = Int(floor(uv.y))
        let dx = uv.x-Double(x), dy = uv.y-Double(y)
        func pixel(_ i: Int,_ j: Int) -> Double? {
            let key = RealTileID(z:12,x:(i>>8)&4095,y:j>>8)
            let value: Double
            if let tile = tiles[key] {
                value = Double(tile.heights[(j&255)*256+(i&255)])
            } else if extendEdges {
                // A failed neighbour must not introduce a cliff down to
                // sea level. Continue the closest resident boundary pixel.
                var nearest = Int.max, height = Double.nan
                for (id,tile) in tiles {
                    let x = ((i-id.x*256+524288) & 1048575)-524288
                    let y = j-id.y*256
                    let a = min(255,max(0,x)), b = min(255,max(0,y))
                    let dist = (x-a)*(x-a)+(y-b)*(y-b)
                    if dist < nearest { nearest = dist; height = Double(tile.heights[b*256+a]) }
                }
                value = height
            } else { return nil }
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
struct RealRoadbed: Sendable {
    private struct Span: Sendable {
        let start, delta: SceneryPoint
        let y, rise, scale: Double
    }
    private var bins = [SIMD2<Int>:[Span]]()
    private static let width = 64.0

    init(_ track: RealTrack, distance: Double) {
        guard !track.isRoaming else { return }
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

/// A GPX page can stay visible for 135 m of travel plus build time.
/// Pick detail along the actual road, including around bends. Fixed stations
/// let overlapping pages agree on distance and which way a facade faces.
/// Free roam has no predetermined route, so retain its radial selection.
struct SceneryFocus: Sendable {
    private let stations: [SceneryPoint]
    let low, high: SceneryPoint
    var middle: SceneryPoint { (low + high) * 0.5 }
    var radius: Double { length(high - low) * 0.5 }

    init(track: RealTrack, distance: Double, center: SceneryPoint) {
        if track.isRoaming {
            stations = [center]
            low = center
            high = center
            return
        }
        let current = min(track.length, max(0, distance))
        let start = max(0, floor(current / 15) * 15 - 45)
        let end = min(track.length, current + 195)
        var points = stride(from: start, through: end, by: 15).map { track.roadXY(at: $0) }
        if end == track.length { points.append(track.roadXY(at: end)) }
        stations = points
        low = points.reduce(points[0]) { simd_min($0,$1) }
        high = points.reduce(points[0]) { simd_max($0,$1) }
    }

    func squared(_ p: SceneryPoint) -> Double {
        var best = Double.infinity
        for station in stations { best = min(best, length_squared(station - p)) }
        return best
    }

    func nearest(_ lo: SceneryPoint, _ hi: SceneryPoint) -> (squared: Double, view: SceneryPoint) {
        var best = Double.infinity, view = stations[0]
        for station in stations {
            let d = length_squared(simd_clamp(station, lo, hi) - station)
            if d < best { best = d; view = station }
        }
        return (best, view)
    }
}

/// A shared six-metre grid for map polygons and relief. Sampling a road or
/// a wall uses the same triangle diagonal as the corresponding terrain cell.
struct RealSceneryTerrain: Sendable {
    static let step = 6.5
    static let cells = 160
    let origin: SceneryPoint
    let center: SceneryPoint
    let source: RealTerrainSource
    let road: RealRoadbed
    let track: RealTrack
    let fallback: Double
    private var heights = [Double]()
    // Store sixteen land samples per elevation cell. Nearby lawns, planted
    // beds and paved areas often fit between streets only a few metres apart.
    private typealias GroundCover = SIMD16<UInt8>
    private var cover = [GroundCover](repeating:.zero,count:cells*cells)
    let focus: SceneryFocus
    private(set) var hasVines = false
    // At riding speed a six-metre grid would put the apparent shore several
    // metres from the collision boundary. One 8 × 8 mask per cell gives a
    // sub-metre outline without tessellating the whole lake at that density.
    private var water = [UInt64]()

    enum Cover: UInt8, Sendable {
        // Later covers win where an exact area overlaps a coarser one.
        case open, city, farm, sand, rock, grass, park, woodland, garden
        case meadow, scrub, flowers, wetland, orchard, vineyard, pitch, water
        var rgb: UInt32 {
            switch self {
            case .open: return 0x98b472
            case .city: return 0xb8b3a5
            case .farm: return 0xc3bb5a
            case .sand: return 0xe9cb92
            case .rock: return 0x9b9792
            case .grass: return 0x87be62
            case .park: return 0x73b965
            case .garden: return 0x79a95d
            case .scrub: return 0x54894b
            case .flowers: return 0x929852
            case .woodland: return 0x417850
            case .meadow: return 0x98b956
            case .wetland: return 0x659681
            case .orchard: return 0x9dbc62
            case .vineyard: return 0xb9a069
            case .pitch: return 0x6da875
            case .water: return 0x08249ac0
            }
        }
    }

    init(track: RealTrack,distance: Double,at center: SceneryPoint,tiles: [RealTileID:RealHeightTile],
         areas: [RealMapFeature]) {
        self.center = center
        self.track = track
        focus = SceneryFocus(track:track,distance:distance,center:center)
        source = RealTerrainSource(tiles:tiles)
        road = RealRoadbed(track,distance:distance)
        fallback = track.isRoaming ? source.elevation(track.map.unproject(center,elevation:0),extendEdges:true) ?? 0
                                   : track.elevation(at:distance)
        let grid = center/Self.step
        origin = (SceneryPoint(floor(grid.x),floor(grid.y))-Double(Self.cells/2))*Self.step
        for shape in areas where shape.kind == 3 {
            if let material = Self.land(shape) {
                if material == .vineyard { hasVines = true }
                rasterize(shape,material)
            }
        }
        heights.reserveCapacity((Self.cells+1)*(Self.cells+1))
        for j in 0...Self.cells {
            for i in 0...Self.cells {
                let p = origin+SceneryPoint(Double(i),Double(j))*Self.step
                let base = source.elevation(track.map.unproject(p,elevation:0),extendEdges:track.isRoaming) ?? fallback
                if track.isRoaming {
                    heights.append(base)
                    continue
                }
                let nearest = road.nearest(p)
                let blend = min(1,max(0,(nearest.distance-12)/46))
                let t = blend*blend*(3-2*blend)
                let apron = nearest.height-0.39
                let level = apron+(base-apron)*t
                heights.append(material(p) == .water ? min(level,base) : level)
            }
        }
        if track.isRoaming && !tiles.isEmpty {
            // A fixed-kernel filter removes stepped DEM pixels without
            // changing the elevation when a page recentres around the rider.
            let width = Self.cells+1
            let source = heights
            for j in 1..<Self.cells {
                for i in 1..<Self.cells {
                    let k = j*width+i
                    func row(_ n: Int) -> Double { source[n-1]+2*source[n]+source[n+1] }
                    heights[k] = (row(k-width)+2*row(k)+row(k+width))/16
                }
            }
        }
    }

    private static func land(_ shape: RealMapFeature) -> Cover? {
        if shape.layer == "water" { return .water }
        guard shape.layer == "landuse" || shape.layer == "landcover" || shape.layer == "park" else { return nil }
        // OpenMapTiles can use a broad class (e.g. grass) and a specific
        // subclass. Offline features can instead give the specific class.
        func cover(_ value: String) -> Cover? {
            switch value {
            case "garden","village_green","allotments": return .garden
            case "shrubbery","scrub","heath": return .scrub
            case "flowerbed": return .flowers
            case "wood","forest": return .woodland
            case "orchard": return .orchard
            case "vineyard": return .vineyard
            case "pitch": return .pitch
            case "wetland","reedbed","marsh","bog","swamp": return .wetland
            case "meadow","grassland": return .meadow
            case "grass","cemetery": return .grass
            case "park": return .park
            case "sand","beach": return .sand
            case "rock","bare_rock","scree": return .rock
            case "farmland","farm": return .farm
            case "residential","industrial","commercial","retail","school","university","hospital","railway": return .city
            default: return nil
            }
        }
        if shape.category == "pitch" { return .pitch }
        if let value = shape.tags["subclass"], let kind = cover(value) { return kind }
        return cover(shape.category) ?? (shape.layer == "park" ? .park : nil)
    }

    private mutating func rasterize(_ feature: RealMapFeature,_ kind: Cover) {
        let shoreline = kind == .water
        let resolution = shoreline ? 8 : 4
        let samples = Self.cells * resolution
        let step = Self.step / Double(resolution)
        let first = max(0,Int(floor((feature.lo.y-origin.y)/step)))
        let last = min(samples,Int(ceil((feature.hi.y-origin.y)/step)))
        guard first < last else { return }
        if shoreline && water.isEmpty { water = [UInt64](repeating:0,count:cover.count) }
        var scan = [[Double]](repeating:[],count:last-first)
        for ring in feature.paths {
            for index in ring.indices {
                let a = (ring[index]-origin)/step-0.5
                let b = (ring[(index+1)%ring.count]-origin)/step-0.5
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
                let lo = max(0,Int(ceil(row[k-1]))), hi = min(samples,Int(ceil(row[k])))
                guard lo < hi else { continue }
                if shoreline {
                    for col in (lo/8)...((hi-1)/8) {
                        let start = max(0,lo-col*8), stop = min(8,hi-col*8)
                        let bits = (UInt64(1) << (stop-start)) - 1
                        water[(j/8)*Self.cells+col] |= bits << ((j%8)*8+start)
                    }
                    continue
                }
                let row = (j/4)*Self.cells, lane = (j%4)*4
                for i in lo..<hi {
                    let k = row+i/4, index = lane+i%4
                    if cover[k][index] < kind.rawValue { cover[k][index] = kind.rawValue }
                }
            }
        }
    }

    func material(_ p: SceneryPoint) -> Cover {
        let v = (p-origin)/Self.step
        guard v.x >= 0,v.y >= 0,v.x < Double(Self.cells),v.y < Double(Self.cells) else { return .open }
        let index = Int(v.y)*Self.cells+Int(v.x)
        if !water.isEmpty {
            let bit = (Int(v.y*8)%8)*8+Int(v.x*8)%8
            if water[index] & (UInt64(1)<<bit) != 0 { return .water }
        }
        let lane = (Int(v.y*4)%4)*4+Int(v.x*4)%4
        return Cover(rawValue:cover[index][lane]) ?? .open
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

    private func patch(_ mask: UInt64,_ corner: SceneryPoint,land: GroundCover,into mesh: inout WorldMesh) {
        let resolution = mask == 0 ? 4 : 8
        let step = Self.step / Double(resolution)
        for j in 0..<resolution {
            func tint(_ i: Int) -> UInt32 {
                if (mask >> (8*j+i)) & 1 != 0 { return Cover.water.rgb }
                let lane = resolution == 4 ? j*4+i : (j/2)*4+i/2
                return (Cover(rawValue:land[lane]) ?? .open).rgb
            }
            var i = 0
            while i < resolution {
                let color = tint(i)
                var end = i+1
                while end < resolution && tint(end) == color { end += 1 }
                let a = corner+SceneryPoint(Double(i),Double(j))*step
                let b = corner+SceneryPoint(Double(end),Double(j))*step
                let rise = SceneryPoint(0,step)
                mesh.quad(point(a),point(b),point(b+rise),point(a+rise),color)
                i = end
            }
        }
    }

    func draw(_ m: inout WorldMesh) {
        var row = [V3]()
        var shoreBudget = 48_000
        var vergeBudget = 23_000
        for j in 0...Self.cells {
            var next = [V3]()
            next.reserveCapacity(Self.cells+1)
            for i in 0...Self.cells {
                let xy = origin+SceneryPoint(Double(i),Double(j))*Self.step
                next.append(V3(Float(xy.x),Float(heights[j*(Self.cells+1)+i]),-Float(xy.y)))
                guard i>0,j>0 else { continue }
                let index = (j-1)*Self.cells+(i-1)
                let mask = water.isEmpty ? 0 : water[index]
                let sample = cover[index][10]
                let uniform = mask == .max || (mask == 0 && cover[index] == GroundCover(repeating:sample))
                let d = uniform ? Double.infinity : focus.squared(xy)
                let shore = mask != 0 && mask != .max && shoreBudget > 0 && d <= 235*235
                let verge = mask == 0 && vergeBudget > 0 && d <= 155*155
                if shore || verge {
                    let start = m.vertices.count
                    patch(mask,xy-Self.step,land:cover[index],into:&m)
                    if shore { shoreBudget -= m.vertices.count-start }
                    else { vergeBudget -= m.vertices.count-start }
                    continue
                }
                let tint = mask.nonzeroBitCount >= 32 ? Cover.water.rgb : (Cover(rawValue:sample) ?? .open).rgb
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

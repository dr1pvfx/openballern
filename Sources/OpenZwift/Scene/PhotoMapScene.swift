import Foundation
import ImageIO
import simd

/// A route-specific page. The library stores original survey coordinates.
actor PhotoMapScene {
    struct Page: Sendable {
        let surfaces: [PhotogrammetrySurface]
        let credits: [String]
    }
    private struct Key: Hashable {
        let pack: UUID
        let tile: Int
    }
    // The displayed page owns its textures. A stopped ride should not keep
    // hundreds of megabytes alive just to accelerate a possible next ride.
    private struct Resident {
        weak var surface: PhotogrammetrySurface?
    }
    private let library: PhotoMapLibrary
    private var trackID: String?
    private var road: PhotoRoad?
    private var surfaces = [Key: Resident]()

    init(library: PhotoMapLibrary) { self.library = library }

    func reset() {
        trackID = nil
        road = nil
        surfaces.removeAll()
    }

    func load(track: RealTrack, distance: Double) async -> Page? {
        guard !track.isRoaming, distance.isFinite else { return nil }
        let point = track.coordinate(at: distance)
        let tiles = await library.nearby(point, radius: 560)
        guard !Task.isCancelled else { return nil }
        guard let first = tiles.first, first.distance(to: point) <= 5 else {
            reset()
            return nil
        }
        if track.id != trackID {
            reset()
            trackID = track.id
            road = PhotoRoad(track: track)
        }
        guard let road else { return nil }
        let keys = tiles.map { Key(pack: $0.packID, tile: $0.index) }
        let needed = Set(keys)
        surfaces = surfaces.filter { needed.contains($0.key) }
        var visible = [PhotogrammetrySurface]()
        var credits = [String]()
        for (key, tile) in zip(keys, tiles) {
            guard !Task.isCancelled else { return nil }
            let projected = surfaces[key]?.surface ?? autoreleasepool { Self.project(tile, map: track.map, road: road) }
            guard let surface = projected else {
                if tile.distance(to: point) <= 5 { return nil }
                continue
            }
            surfaces[key] = Resident(surface: surface)
            visible.append(surface)
            if !PhotogrammetrySurface.fits(visible) {
                visible.removeLast()
                break
            }
            if !credits.contains(tile.credit) { credits.append(tile.credit) }
        }
        guard !visible.isEmpty else { return nil }
        return Page(surfaces: visible, credits: credits)
    }

    private static func project(_ tile: PhotoMapTile, map: TrackMap, road: PhotoRoad) -> PhotogrammetrySurface? {
        let o = tile.origin
        // Linearize the track projection at each small WGS84 ENU tile. Separate
        // meridian and prime vertical radii keep neighbouring edges aligned.
        let frame = PhotoMapFrame(o)
        let p = map.project(o.latitude, o.longitude)
        func basis(_ offset: SIMD2<Double>) -> SIMD2<Float> {
            let a = frame.map.unproject(offset / frame.scale, elevation: 0)
            let b = frame.map.unproject(-offset / frame.scale, elevation: 0)
            return SIMD2<Float>((map.project(a.latitude, a.longitude) - map.project(b.latitude, b.longitude)) / 20)
        }
        let east = basis(SIMD2(10, 0)), north = basis(SIMD2(0, 10))
        let center = SIMD2<Float>(p)
        var vertices = [PhotogrammetryVertex]()
        vertices.reserveCapacity(tile.vertices.count)
        for v in tile.vertices {
            if vertices.count.isMultiple(of: 4096), Task.isCancelled { return nil }
            let xy = center + east * v.east + north * v.north
            let y = Float(o.elevation) + v.up
            vertices.append(PhotogrammetryVertex(V3(xy.x, y, -xy.y), SIMD2(v.u, v.v)))
        }
        guard let indices = road.fit(&vertices, indices: tile.indices), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(tile.jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = image.width, h = image.height
        guard (1...4096).contains(w), (1...4096).contains(h) else { return nil }
        var rgba = Data(count: w * h * 4)
        let decoded = rgba.withUnsafeMutableBytes { pixels -> Bool in
            let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: pixels.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard decoded, !Task.isCancelled else { return nil }
        return PhotogrammetrySurface(vertices: vertices, indices: indices, width: w, height: h, rgba: rgba)
    }
}

/// Keep the GPX lane clear of cars, foliage and elevation differences baked
/// into a survey. Use the same adjustment at tile boundaries and on re-entry.
private struct PhotoRoad {
    private struct Span {
        let start, vector: SIMD2<Float>
        let elevation, rise, inverseLengthSquared: Float
    }
    private var spans = [SIMD2<Int>: [Span]]()
    private static func cell(_ p: SIMD2<Float>) -> SIMD2<Int> {
        SIMD2(Int(floor(p.x / 16)), Int(floor(p.y / 16)))
    }

    init(track: RealTrack) {
        for (a, b) in zip(track.samples, track.samples.dropFirst()) {
            let start = SIMD2(Float(a.x), -Float(a.z)), end = SIMD2(Float(b.x), -Float(b.z))
            let span = Span(start: start, vector: end - start, elevation: Float(a.y), rise: Float(b.y - a.y),
                            inverseLengthSquared: 1 / max(0.001, length_squared(end - start)))
            let lo = Self.cell(simd_min(start, end) - 12), hi = Self.cell(simd_max(start, end) + 12)
            for x in lo.x...hi.x {
                for y in lo.y...hi.y { spans[SIMD2(x, y), default: []].append(span) }
            }
        }
    }

    // Large survey triangles can span the whole road without a single vertex
    // on it. Bisect long edges near the route before fitting heights. Adjacent
    // faces share midpoints and each atlas retains its own interpolated UVs.
    func fit(_ vertices: inout [PhotogrammetryVertex], indices: [UInt32]) -> [UInt32]? {
        var midpoints = [SIMD2<UInt32>: UInt32]()
        var output = [UInt32]()
        output.reserveCapacity(indices.count)
        let limit = indices.count + 3 * 80_000
        func xy(_ index: UInt32) -> SIMD2<Float> {
            let p = vertices[Int(index)].position
            return SIMD2(p.x, -p.z)
        }
        func split(_ a: UInt32, _ b: UInt32, _ c: UInt32, depth: Int) -> Bool {
            guard depth <= 32, output.count < limit, midpoints.count < 80_000 else { return false }
            let ab = length_squared(xy(a) - xy(b))
            let bc = length_squared(xy(b) - xy(c))
            let ca = length_squared(xy(c) - xy(a))
            let longest = max(ab, bc, ca)
            let (i, j, k) = longest == ab ? (a,b,c) : longest == bc ? (b,c,a) : (c,a,b)
            // Cells include a 12 m route margin. For larger triangles also
            // check intermediate points so a broad face cannot skip the lane.
            if longest > 4, intersects(xy(i), xy(j), longest) {
                let edge = SIMD2(min(i,j), max(i,j))
                let m: UInt32
                if let cached = midpoints[edge] {
                    m = cached
                } else {
                    let u = vertices[Int(i)], v = vertices[Int(j)]
                    m = UInt32(vertices.count)
                    vertices.append(PhotogrammetryVertex((u.position + v.position) * 0.5, (u.uv + v.uv) * 0.5))
                    midpoints[edge] = m
                }
                return split(i,m,k,depth: depth+1) && split(m,j,k,depth: depth+1)
            }
            output.append(a)
            output.append(b)
            output.append(c)
            return true
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            guard !Task.isCancelled, split(indices[i], indices[i+1], indices[i+2], depth: 0) else { return nil }
        }
        for i in vertices.indices {
            if i.isMultiple(of: 4096), Task.isCancelled { return nil }
            let v = vertices[i], p = v.position
            let y = height(SIMD2(p.x, -p.z), survey: p.y)
            vertices[i] = PhotogrammetryVertex(V3(p.x, y, p.z), v.uv)
        }
        return output
    }

    private func intersects(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ squared: Float) -> Bool {
        if spans[Self.cell((a + b) * 0.5)] != nil { return true }
        if squared <= 144 { return false }
        let n = min(160, Int(ceil(sqrt(squared) / 12)))
        for i in 0...n where spans[Self.cell(a + (b - a) * (Float(i) / Float(n)))] != nil { return true }
        return false
    }

    private func height(_ p: SIMD2<Float>, survey: Float) -> Float {
        guard let nearby = spans[Self.cell(p)] else { return survey }
        var best: Float = 144, surface = survey
        for s in nearby {
            let relative = p - s.start
            let t = min(1, max(0, dot(relative, s.vector) * s.inverseLengthSquared))
            let d2 = length_squared(relative - s.vector * t)
            if d2 < best {
                best = d2
                surface = s.elevation + s.rise * t - 0.15
            }
        }
        let t = max(0, (sqrt(best) - 5) / 7)
        return surface + (survey - surface) * (t * t * (3 - 2 * t))
    }
}

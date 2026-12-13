import CryptoKit
import Darwin
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers

struct PhotoMapPack: Identifiable, Equatable, Sendable {
    let id: UUID
    let name, credit: String
    let tileCount, bytes: Int
}

struct PhotoMapVertex: Sendable {
    let east, north, up, u, v: Float
}

struct PhotoMapTile: Sendable {
    let packID: UUID
    let index: Int
    let origin: GeoPoint
    let vertices: [PhotoMapVertex]
    let indices: [UInt32]
    let jpeg: Data
    let credit: String
    private let bounds: PhotoMapBounds

    init(packID: UUID, index: Int, origin: GeoPoint, vertices: [PhotoMapVertex], indices: [UInt32],
         jpeg: Data, credit: String) {
        self.packID = packID
        self.index = index
        self.origin = origin
        self.vertices = vertices
        self.indices = indices
        self.jpeg = jpeg
        self.credit = credit
        bounds = PhotoMapBounds(vertices: vertices, indices: indices)
    }

    /// Horizontal distance to the geographic footprint, zero when inside.
    func distance(to point: GeoPoint) -> Double {
        bounds.distance(to: point, from: PhotoMapFrame(origin))
    }
}

enum PhotoMapError: LocalizedError {
    case manifest, geometry, texture, size, route, file

    var errorDescription: String? {
        switch self {
        case .manifest: return "Check manifest.json, the pack name, source credit and tile origins."
        case .geometry: return "Check the mesh counts, local metre offsets, UVs and triangle indices."
        case .texture: return "Use one upright JPEG atlas per tile, up to 4096 × 4096 pixels and 16 MiB."
        case .size: return "Choose a photo map with up to 8,192 tiles and 8 GiB of data."
        case .route: return "This photo map does not reach the selected GPX. Check the tile origins."
        case .file: return "Check the photo map folder and its numbered .mesh and .jpg files. Links are unsupported."
        }
    }
}

/// Surveyed offsets are in WGS84 metres. Apply the local east and north
/// scales to the route's spherical projection, including across ±180°.
private struct PhotoMapFrame {
    let map: TrackMap
    let scale: SIMD2<Double>

    init(_ point: GeoPoint) {
        map = TrackMap(latitude: point.latitude, longitude: point.longitude)
        let s = sin(point.latitude * .pi / 180)
        let e2 = 0.00669437999014, k = 1 - e2 * s * s
        let n = 6_378_137 / sqrt(k)
        scale = SIMD2(n, n * (1 - e2) / k) / 6_371_008.8
    }

    func project(_ point: GeoPoint) -> SIMD2<Double> {
        map.project(point.latitude, point.longitude) * scale
    }
}

private struct PhotoMapBounds: Codable, Sendable {
    let west, east, south, north: Float

    init(vertices: [PhotoMapVertex], indices: [UInt32]) {
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for index in indices where Int(index) < vertices.count {
            let v = vertices[Int(index)]
            let p = SIMD2(v.east, v.north)
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        (west, east, south, north) = (lo.x, hi.x, lo.y, hi.y)
    }

    var valid: Bool {
        west >= -600 && west <= east && east <= 600 && south >= -600 && south <= north && north <= 600
    }

    func distance(to point: GeoPoint, from map: PhotoMapFrame) -> Double {
        let p = map.project(point)
        let dx = max(0, Double(west)-p.x, p.x-Double(east))
        let dy = max(0, Double(south)-p.y, p.y-Double(north))
        return hypot(dx, dy)
    }
}

/// A private, local-only library. The import format has no file paths,
/// references to external resources, route names or executable content.
actor PhotoMapLibrary {
    static let shared = PhotoMapLibrary(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("OpenZwift/PhotoMaps", isDirectory: true))

    private static let packLimit = 8 * 1024 * 1024 * 1024
    private static let meshLimit = 8 + 350_000 * 20 + 500_000 * 12
    private static let imageLimit = 16 * 1024 * 1024
    private static let indexLimit = 4 * 1024 * 1024
    private let directory: URL
    private var recent = [UUID: Catalog]()
    private var activeID: UUID?
    private var decoded = [Int: PhotoMapTile]()

    init(directory: URL) { self.directory = directory }

    private struct Origin: Codable {
        let latitude, longitude, altitude: Double
        var valid: Bool {
            (-90...90).contains(latitude) && (-180...180).contains(longitude) && (-600...9200).contains(altitude)
        }
        var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude, elevation: altitude) }
        var map: PhotoMapFrame { PhotoMapFrame(point) }
    }

    private struct Manifest<T: Codable>: Codable {
        let version: Int
        let name, credit: String
        let tiles: [T]

        var valid: Bool {
            func text(_ s: String, _ limit: Int) -> Bool {
                (1...limit).contains(s.utf8.count) && s == s.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    s.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            }
            return version == 1 && (1...8192).contains(tiles.count) && text(name, 120) && text(credit, 512)
        }
    }

    private struct Entry: Codable {
        let origin: Origin
        let bounds: PhotoMapBounds
        let offset, vertices, triangles, jpegBytes, pixels: Int
        let digest: Data
        var meshBytes: Int { 8 + vertices * 20 + triangles * 12 }
        var valid: Bool {
            origin.valid && bounds.valid && (3...350_000).contains(vertices) && (1...500_000).contains(triangles) &&
                (1...imageLimit).contains(jpegBytes) && (1...4096*4096).contains(pixels) && digest.count == 32
        }
    }

    private struct Catalog {
        let pack: PhotoMapPack
        let modified: Date
        let digest: Data
        let entries: [Entry]
        let maps: [PhotoMapFrame]
    }

    private static func regularFile(_ fd: Int32, limit: Int) throws -> (FileHandle, Int) {
        guard fd >= 0 else { throw PhotoMapError.file }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit else {
            close(fd)
            throw PhotoMapError.file
        }
        return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), Int(info.st_size))
    }

    private static func read(_ handle: FileHandle, count: Int) throws -> Data {
        guard let data = try handle.read(upToCount: count), data.count == count else { throw PhotoMapError.file }
        return data
    }

    // Names are derived only from array positions. Pin the source directory
    // and reject symlinks, pipes, devices and changes in size while reading.
    private static func input(_ folder: Int32, _ name: String, limit: Int) throws -> Data {
        let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
        let (handle, size) = try regularFile(openat(folder, name, flags), limit: limit)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: size + 1), data.count == size else { throw PhotoMapError.file }
        return data
    }

    private static func hash(_ mesh: Data, _ jpeg: Data) -> Data {
        var hash = SHA256()
        hash.update(data: mesh)
        hash.update(data: jpeg)
        return Data(hash.finalize())
    }

    /// Little endian vertex and triangle counts, 5 float32 values per
    /// vertex (east, north, up, u, v), then 3 uint32 indices per triangle.
    private static func geometry(_ data: Data) throws -> ([PhotoMapVertex], [UInt32]) {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func word(_ i: Int) -> UInt32 {
                UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self))
            }
            func scalar(_ i: Int) -> Float { Float(bitPattern: word(i)) }
            guard bytes.count >= 8 else { throw PhotoMapError.geometry }
            let count = Int(word(0)), triangles = Int(word(4))
            guard (3...350_000).contains(count), (1...500_000).contains(triangles),
                  bytes.count == 8 + 20*count + 12*triangles else { throw PhotoMapError.geometry }
            var vertices = [PhotoMapVertex]()
            vertices.reserveCapacity(count)
            for i in 0..<count {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                let j = 8 + i*20
                let v = PhotoMapVertex(east: scalar(j), north: scalar(j+4), up: scalar(j+8),
                                       u: scalar(j+12), v: scalar(j+16))
                guard abs(v.east) <= 600, abs(v.north) <= 600, abs(v.up) <= 1000,
                      (0...1).contains(v.u), (0...1).contains(v.v) else { throw PhotoMapError.geometry }
                vertices.append(v)
            }
            var indices = [UInt32]()
            indices.reserveCapacity(triangles * 3)
            func point(_ index: UInt32) -> SIMD3<Float> {
                let v = vertices[Int(index)]
                return SIMD3(v.east, v.north, v.up)
            }
            for i in 0..<triangles {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                let j = 8 + count*20 + i*12
                let a = word(j), b = word(j+4), c = word(j+8)
                guard a < count, b < count, c < count,
                      length_squared(cross(point(b)-point(a), point(c)-point(a))) > 0 else {
                    throw PhotoMapError.geometry
                }
                indices.append(a)
                indices.append(b)
                indices.append(c)
            }
            return (vertices, indices)
        }
    }

    private static func pixelCount(_ jpeg: Data, decode: Bool) throws -> Int {
        guard jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(h),
              (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { throw PhotoMapError.texture }
        if decode {
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, options), image.width == w, image.height == h,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw PhotoMapError.texture }
        }
        return w * h
    }

    /// A single app-owned file permits atomic installation and a single
    /// unlink on removal. Only the small index is needed to choose a page.
    /// Payloads are interleaved mesh/JPEG pairs followed by index JSON,
    /// its SHA-256 and the little endian index length.
    @discardableResult
    func install(_ folder: URL, for track: RealTrack) throws -> PhotoMapPack {
        try Task.checkCancellation()
        guard !track.isRoaming else { throw PhotoMapError.route }
        guard folder.isFileURL, (folder.host ?? "").isEmpty || folder.host == "localhost" else { throw PhotoMapError.file }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let source = open(folder.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard source >= 0 else { throw PhotoMapError.file }
        defer { close(source) }
        let json = try Self.input(source, "manifest.json", limit: 2 * 1024 * 1024)
        guard let manifest = try? JSONDecoder().decode(Manifest<Origin>.self, from: json),
              manifest.valid, manifest.tiles.allSatisfy(\.valid) else { throw PhotoMapError.manifest }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard safeRoot else { throw PhotoMapError.file }
        let id = UUID()
        let temporary = directory.appendingPathComponent(".\(id.uuidString).partial")
        let fd = open(temporary.path, O_CREAT | O_WRONLY | O_CLOEXEC | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw PhotoMapError.file }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close(); unlink(temporary.path) }
        var offset = 0
        var entries = [Entry]()
        for (i, origin) in manifest.tiles.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let mesh = try Self.input(source, "\(i).mesh", limit: Self.meshLimit)
                let jpeg = try Self.input(source, "\(i).jpg", limit: Self.imageLimit)
                guard json.count + offset + mesh.count + jpeg.count <= Self.packLimit else { throw PhotoMapError.size }
                let (vertices, indices) = try Self.geometry(mesh)
                let pixels = try Self.pixelCount(jpeg, decode: true)
                entries.append(Entry(origin: origin, bounds: PhotoMapBounds(vertices: vertices, indices: indices),
                                     offset: offset, vertices: vertices.count, triangles: indices.count/3,
                                     jpegBytes: jpeg.count, pixels: pixels, digest: Self.hash(mesh, jpeg)))
                try output.write(contentsOf: mesh)
                try output.write(contentsOf: jpeg)
                offset += mesh.count + jpeg.count
            }
        }
        try Task.checkCancellation()
        let maps = entries.map { $0.origin.map }
        let nearest = Self.firstSample(in: entries, maps: maps, on: track, radius: 500)
        try Task.checkCancellation()
        guard nearest != nil else { throw PhotoMapError.route }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let index = try encoder.encode(Manifest(version: 1, name: manifest.name, credit: manifest.credit, tiles: entries))
        guard index.count <= Self.indexLimit else { throw PhotoMapError.size }
        let digest = Data(SHA256.hash(data: index))
        var size = UInt32(index.count).littleEndian
        try output.write(contentsOf: index)
        try output.write(contentsOf: digest)
        try withUnsafeBytes(of: &size) { try output.write(contentsOf: $0) }
        try output.close()
        try Task.checkCancellation()
        for url in files() {
            try Task.checkCancellation()
            guard let stored = catalog(url), stored.digest == digest else { continue }
            // Same content and metadata. Replace atomically so re-importing
            // can repair corrupt payloads without creating a duplicate pack.
            guard rename(temporary.path, url.path) == 0 else { throw PhotoMapError.file }
            recent[stored.pack.id] = nil
            if activeID == stored.pack.id { decoded.removeAll() }
            return stored.pack
        }
        try fm.moveItem(at: temporary, to: file(id))
        return PhotoMapPack(id: id, name: manifest.name, credit: manifest.credit,
                            tileCount: entries.count, bytes: offset + index.count + 36)
    }

    private var safeRoot: Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path)
        return directory.isFileURL && attributes?[.type] as? FileAttributeType == .typeDirectory
    }

    private func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".photomap")
    }

    private func files() -> [URL] {
        guard safeRoot else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return urls.filter { $0.pathExtension == "photomap" }.sorted {
            let a = try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let b = try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return (a ?? .distantPast) > (b ?? .distantPast)
        }
    }

    private func catalog(_ url: URL) -> Catalog? {
        guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
              let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular, let size = info[.size] as? Int, size > 36,
              let modified = info[.modificationDate] as? Date else { return nil }
        if let hit = recent[id], hit.modified == modified, hit.pack.bytes == size { return hit }
        do {
            let (handle, actual) = try Self.regularFile(open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK),
                                                      limit: Self.packLimit + Self.indexLimit + 36)
            defer { try? handle.close() }
            guard size == actual else { return nil }
            try handle.seek(toOffset: UInt64(size-36))
            let footer = try Self.read(handle, count: 36)
            let count = footer.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self))) }
            guard (1...Self.indexLimit).contains(count), count < size-36 else { return nil }
            let payload = size-36-count
            try handle.seek(toOffset: UInt64(payload))
            let index = try Self.read(handle, count: count)
            let digest = Data(SHA256.hash(data: index))
            guard digest == footer.prefix(32) else { return nil }
            let saved = try JSONDecoder().decode(Manifest<Entry>.self, from: index)
            guard saved.valid else { return nil }
            var offset = 0
            for entry in saved.tiles {
                guard entry.valid, offset == entry.offset else { return nil }
                offset += entry.meshBytes + entry.jpegBytes
            }
            guard offset == payload else { return nil }
            let pack = PhotoMapPack(id: id, name: saved.name, credit: saved.credit, tileCount: saved.tiles.count, bytes: size)
            let result = Catalog(pack: pack, modified: modified, digest: digest, entries: saved.tiles,
                                 maps: saved.tiles.map { $0.origin.map })
            if recent.count >= 8, let key = recent.keys.first { recent.removeValue(forKey: key) }
            recent[id] = result
            if activeID == id { decoded.removeAll() }
            return result
        } catch { return nil }
    }

    /// The bins are only a broad phase. Check each sample in the tile's
    /// own tangent plane, including on long routes and at the antimeridian.
    private static func firstSample(in entries: [Entry], maps: [PhotoMapFrame], on track: RealTrack, radius: Double) -> Int? {
        func bin(_ point: SIMD2<Double>) -> SIMD2<Int> {
            SIMD2(Int(floor(point.x / 1500)), Int(floor(point.y / 1500)))
        }
        var grid = [SIMD2<Int>: [Int]]()
        var regions = [(centre: SIMD2<Double>, radiusSquared: Double)]()
        for (i, entry) in entries.enumerated() {
            let centre = track.project(latitude: entry.origin.latitude, longitude: entry.origin.longitude)
            let b = entry.bounds
            let extent = hypot(Double(max(abs(b.west), abs(b.east))), Double(max(abs(b.south), abs(b.north))))
            // Pad the enclosing circle for the WGS84 scales and distortion
            // within a 500 km route. This avoids trig for distant candidates.
            let r = (extent + radius) * 1.01 + 1
            regions.append((centre, r * r))
            let lo = bin(centre - r), hi = bin(centre + r)
            for y in lo.y...hi.y {
                for x in lo.x...hi.x { grid[SIMD2(x, y), default: []].append(i) }
            }
        }
        for (i, sample) in track.samples.enumerated() {
            if Task.isCancelled { return nil }
            let p = SIMD2(sample.x, -sample.z)
            guard let candidates = grid[bin(p)] else { continue }
            let fix = track.map.unproject(p, elevation: 0)
            for index in candidates {
                let region = regions[index]
                if length_squared(p - region.centre) <= region.radiusSquared,
                   entries[index].bounds.distance(to: fix, from: maps[index]) <= radius { return i }
            }
        }
        return nil
    }

    func packs(for track: RealTrack) -> [PhotoMapPack] {
        files().compactMap { url in
            guard !Task.isCancelled, let item = catalog(url),
                  Self.firstSample(in: item.entries, maps: item.maps, on: track, radius: 500) != nil else { return nil }
            return item.pack
        }
    }

    func firstDistance(on track: RealTrack) -> Double? {
        guard !track.isRoaming else { return nil }
        var first: Int?
        for url in files() {
            guard !Task.isCancelled else { return nil }
            if let item = catalog(url), let sample = Self.firstSample(in: item.entries, maps: item.maps, on: track, radius: 0) {
                first = min(first ?? sample, sample)
                if first == 0 { break }
            }
        }
        return first.map { track.length * Double($0) / Double(track.samples.count - 1) }
    }

    func remove(_ pack: PhotoMapPack) throws {
        let url = file(pack.id)
        guard safeRoot, catalog(url)?.pack == pack, unlink(url.path) == 0 else { throw PhotoMapError.file }
        recent[pack.id] = nil
        if activeID == pack.id {
            decoded.removeAll()
            activeID = nil
        }
    }

    private func load(_ i: Int, in catalog: Catalog, from handle: FileHandle) throws -> PhotoMapTile {
        let entry = catalog.entries[i]
        try handle.seek(toOffset: UInt64(entry.offset))
        let mesh = try Self.read(handle, count: entry.meshBytes)
        let jpeg = try Self.read(handle, count: entry.jpegBytes)
        guard Self.hash(mesh, jpeg) == entry.digest,
              try Self.pixelCount(jpeg, decode: false) == entry.pixels else { throw PhotoMapError.file }
        let (vertices, indices) = try Self.geometry(mesh)
        guard vertices.count == entry.vertices, indices.count == 3*entry.triangles else { throw PhotoMapError.file }
        return PhotoMapTile(packID: catalog.pack.id, index: i, origin: entry.origin.point,
                            vertices: vertices, indices: indices, jpeg: jpeg, credit: catalog.pack.credit)
    }

    /// Prefer the newest pack actually covering the rider. Only when
    /// nothing covers the centre do we page the closest approaching area.
    func nearby(_ point: GeoPoint, radius: Double = 500) -> [PhotoMapTile] {
        guard (-90...90).contains(point.latitude), (-180...180).contains(point.longitude),
              radius.isFinite, radius >= 0 else { return [] }
        var selected: Catalog?
        var best = Double.infinity
        for url in files() {
            guard !Task.isCancelled else { return [] }
            guard let item = catalog(url) else { continue }
            for (i, entry) in item.entries.enumerated() {
                let d = entry.bounds.distance(to: point, from: item.maps[i])
                if d <= radius && d < best { selected = item; best = d }
                if best == 0 { break }
            }
            if best == 0 { break }
        }
        guard let chosen = selected else {
            decoded.removeAll()
            return []
        }
        if activeID != chosen.pack.id {
            activeID = chosen.pack.id
            decoded.removeAll()
        }
        var order = [(index: Int, distance: Double)]()
        for (i, entry) in chosen.entries.enumerated() {
            let d = entry.bounds.distance(to: point, from: chosen.maps[i])
            if d <= radius { order.append((i, d)) }
        }
        order.sort { ($0.distance, $0.index) < ($1.distance, $1.index) }
        var triangles = 2_000_000, vertices = 2_500_000, pixels = 60_000_000, jpeg = 96 * 1024 * 1024
        var page = [Int]()
        for (i, _) in order {
            let e = chosen.entries[i]
            guard e.triangles <= triangles, e.vertices <= vertices, e.pixels <= pixels, e.jpegBytes <= jpeg else { continue }
            triangles -= e.triangles
            vertices -= e.vertices
            pixels -= e.pixels
            jpeg -= e.jpegBytes
            page.append(i)
            if page.count == 32 { break }
        }
        // Keep only the current page. Overlapping pages reuse the same
        // arrays and JPEG bytes, and never seek or parse them again.
        let retained = Set(page)
        decoded = decoded.filter { retained.contains($0.key) }
        var handle: FileHandle?
        defer { try? handle?.close() }
        var result = [PhotoMapTile]()
        for i in page {
            guard !Task.isCancelled else { return [] }
            if let hit = decoded[i] { result.append(hit); continue }
            if handle == nil {
                let fd = open(file(chosen.pack.id).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard let (input, size) = try? Self.regularFile(fd, limit: chosen.pack.bytes), size == chosen.pack.bytes else { return [] }
                handle = input
            }
            guard let handle, let tile = try? autoreleasepool(invoking: { try load(i, in: chosen, from: handle) })
            else { continue }
            decoded[i] = tile
            result.append(tile)
        }
        return result
    }
}

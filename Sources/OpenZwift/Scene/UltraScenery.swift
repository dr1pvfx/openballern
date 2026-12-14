#if DEBUG || OPENBALLERN_ULTRA
import Foundation

// Local developer apps record their editor, cache and staged project at build
// time. A distributed game never looks up an external editor in its plist.
func ultraSetting(_ key: String) -> String? {
    let name = "OPENBALLERN_ULTRA_" + key
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
    #if DEBUG
    return Bundle.main.object(forInfoDictionaryKey: name) as? String
    #else
    return nil
    #endif
}

/// Per-launch, immutable bulk data. A droppable frame names a file only after
/// the write has completed. Neither mesh construction nor I/O runs on the ride clock.
actor UltraScenery {
    nonisolated let directory: URL
    private var next: UInt32 = 0
    private var bike: UInt32 = 0
    private var manifest: UInt32 = 0
    private struct Resident {
        weak var surface: PhotogrammetrySurface?
        let file: UInt32
    }
    private enum Tile: Hashable {
        case photo(ObjectIdentifier)
        case streets
        case horizon(UInt32)
        case block(UInt32, Int)
    }
    private var tiles: [Tile: Resident] = [:]

    init() throws {
        let temp = FileManager.default.temporaryDirectory
        let base = ultraSetting("SCRATCH")
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? temp
        directory = base.appendingPathComponent("ride-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                 attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func write(_ data: Data) throws -> UInt32 {
        next += 1
        try data.write(to: directory.appendingPathComponent(String(next)), options: .atomic)
        return next
    }

    private func remove(_ id: UInt32) {
        if id != 0 { try? FileManager.default.removeItem(at: directory.appendingPathComponent(String(id))) }
    }

    func rider(_ kit: RiderKit, body: RiderBody) throws -> UInt32 {
        var mesh = WorldMesh()
        mesh.closeUp = true
        BikeMesh.append(to: &mesh, kit: kit, body: body)
        let bikeVertices = mesh.vertices.count
        RiderMesh(kit: kit, body: body).append(to: &mesh)
        let count = mesh.vertices.count
        guard MemoryLayout<WorldVertex>.stride == 20, count <= 3_000_000, count.isMultiple(of: 3),
              mesh.vertices.allSatisfy({ (4...35).contains($0.normal.w) }) else { throw CocoaError(.fileWriteUnknown) }
        var data = Data("RIG1".utf8)
        [UInt32(count), UInt32(bikeVertices)].withUnsafeBytes { data.append(contentsOf: $0) }
        mesh.vertices.withUnsafeBytes { data.append(contentsOf: $0) }
        let id = try write(data)
        remove(bike)
        bike = id
        return id
    }

    // Send the original triangles, including bridge decks, courtyard holes,
    // route landmarks and sprint gates. No second map loader or collision model.
    private func geometry(_ mesh: WorldMesh, backdrop: Bool = false) throws -> UInt32 {
        let count = mesh.vertices.count
        guard MemoryLayout<WorldVertex>.stride == 20, (3...1_500_000).contains(count),
              count.isMultiple(of: 3), mesh.plantings.count <= 8192 else { throw CocoaError(.fileWriteUnknown) }
        var data = Data("GEO1".utf8)
        [UInt32(count), backdrop ? 1 : 0, UInt32(mesh.plantings.count)]
            .withUnsafeBytes { data.append(contentsOf: $0) }
        mesh.vertices.withUnsafeBytes { data.append(contentsOf: $0) }
        for tree in mesh.plantings {
            [tree.root.x, tree.root.y, tree.root.z, tree.height, tree.radius]
                .withUnsafeBytes { data.append(contentsOf: $0) }
            [UInt32(tree.range.lowerBound), UInt32(tree.range.upperBound), tree.fir ? 1 : 0]
                .withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return try write(data)
    }

    func scenery(_ world: RideWorld, block: Int, scene: RealScenerySnapshot?) throws -> UInt32 {
        if let track = world.track {
            guard let scene, scene.trackID == track.id else { return try page([], credits: []) }
            if !track.isRoaming && !scene.context.photogrammetry.isEmpty {
                return try page(scene.context.photogrammetry, credits: scene.mapCredits)
            }
            guard !scene.context.vertices.isEmpty else { return try page([], credits: []) }
            return try publish([.streets], credits: scene.mapCredits) { _ in
                Resident(surface: nil, file: try geometry(scene.context))
            }
        }
        // Current block first, then the reverse camera, horizon and draw distance.
        // Preserve the overlapping files on each normal 100 m advance.
        let id = world.ultraID
        let keys: [Tile] = [.block(id, block), .block(id, block-1), .horizon(id)]
            + (1...4).map { .block(id, block+$0) }
        return try publish(keys, credits: []) { key in
            if let cached = tiles[key] { return cached }
            if case .block(_, let index) = key {
                return Resident(surface: nil, file: try geometry(Coast.segment(index, world: world, ultra: true).0))
            }
            return Resident(surface: nil, file: try geometry(Coast.horizon(world: world, ultra: true), backdrop: true))
        }
    }

    func page(_ surfaces: [PhotogrammetrySurface], credits: [String]) throws -> UInt32 {
        guard MemoryLayout<PhotogrammetryVertex>.stride == 20, surfaces.isEmpty || PhotogrammetrySurface.fits(surfaces)
        else { throw CocoaError(.fileWriteUnknown) }
        var index = 0
        return try publish(surfaces.map { .photo(ObjectIdentifier($0)) }, credits: credits) { key in
            let surface = surfaces[index]
            index += 1
            if let cached = tiles[key], cached.surface === surface { return cached }
            var bytes = Data("TIL1".utf8)
            let header = [surface.vertices.count, surface.indices.count, surface.width, surface.height].map(UInt32.init)
            header.withUnsafeBytes { bytes.append(contentsOf: $0) }
            surface.vertices.withUnsafeBytes { bytes.append(contentsOf: $0) }
            surface.indices.withUnsafeBytes { bytes.append(contentsOf: $0) }
            bytes.append(surface.rgba)
            return Resident(surface: surface, file: try write(bytes))
        }
    }

    private func publish(_ keys: [Tile], credits: [String], load: (Tile) throws -> Resident) throws -> UInt32 {
        guard !keys.isEmpty else {
            for tile in tiles.values { remove(tile.file) }
            tiles.removeAll()
            remove(manifest)
            manifest = 0
            return 0
        }
        let credit = Data(credits.joined(separator: " · ").utf8)
        guard credit.count <= 65536 else { throw CocoaError(.fileWriteUnknown) }
        var ids = [UInt32]()
        var updated = [Tile: Resident]()
        var created = [UInt32]()
        do {
            for key in keys {
                try Task.checkCancellation()
                let item = try updated[key] ?? load(key)
                if tiles[key]?.file != item.file { created.append(item.file) }
                ids.append(item.file)
                updated[key] = item
            }
            var data = Data("MAP1".utf8)
            ([UInt32(ids.count), UInt32(credit.count)] + ids).withUnsafeBytes { data.append(contentsOf: $0) }
            data.append(credit)
            let id = try write(data)
            for tile in tiles.values where !ids.contains(tile.file) { remove(tile.file) }
            tiles = updated
            remove(manifest)
            manifest = id
            return id
        } catch {
            for file in created { remove(file) }
            throw error
        }
    }
}

#if OPENBALLERN_ULTRA
@MainActor
final class UltraStream {
    private let files: UltraScenery
    var directory: URL { files.directory }
    private var kit: RiderKit?
    private var body: RiderBody?
    private var world: RideWorld?
    private var revision: Int?
    private var writing = false
    private var rig: UInt32 = 0
    private var page: UInt32 = 0
    private var road = UltraRoad()
    private(set) var warning: String?

    init(_ process: Process) throws {
        files = try UltraScenery()
        process.arguments?.append("-UltraData=" + files.directory.path)
    }

    func frame(_ game: Game, moving: Bool) -> Data? {
        let ride = game.ride
        let nextKit = ride.rider.kit ?? .standard, nextBody = ride.rider.body
        guard (0...10_000_000).contains(ride.routeDistance) else { return nil }
        let course = ride.world
        let scene = game.scenery.snapshot.flatMap { $0.trackID == course.track?.id ? $0 : nil }
        let block = Int(ride.routeDistance) / Coast.block
        let version = course.track == nil ? block : scene?.revision
        let sameWorld = world == course && world?.track === course.track
        let newRig = kit != nextKit || body != nextBody
        let newPage = !sameWorld || revision != version
        if !writing && (newRig || newPage) {
            writing = true
            Task {
                defer { writing = false }
                if newRig {
                    rig = 0
                    kit = nextKit
                    body = nextBody
                    do { rig = try await files.rider(nextKit, body: nextBody) }
                    catch { rig = 0; warning = "ULTRA could not prepare the rider." }
                }
                if newPage {
                    if !sameWorld { page = 0 }
                    world = course
                    revision = version
                    do { page = try await files.scenery(course, block: block, scene: scene) }
                    catch { page = 0; warning = "ULTRA could not prepare the scenery." }
                }
            }
        }
        return road.packet(ride, moving: moving, phase: game.pedalClock.phase, rpm: game.pedalClock.rpm,
                           camera: game.camera, rig: newRig ? 0 : rig,
                           page: sameWorld && version != nil ? page : 0)
    }

    func reportIssue(to game: Game) {
        guard let warning, game.problem == nil else { return }
        game.problem = warning
        self.warning = nil
    }
}
#endif
#endif

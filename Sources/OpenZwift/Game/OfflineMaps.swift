import CryptoKit
import Foundation

struct OfflineMapStatus: Equatable, Sendable {
    var total: Int
    var saved = 0
    var included = 0
    var installed = 0
    var installedPro = 0
    var bytes = 0
    // A complete download can still consist of basic vectors + terrain.
    fileprivate(set) var basicAreas = Set<RealTileID>()

    var complete: Bool { total > 0 && saved == total }
    var downloaded: Int { saved - included - installed }
}

enum OfflineMapError: LocalizedError {
    case unsupported, busy, limit, incomplete, unavailable, storage

    var errorDescription: String? {
        switch self {
        case .unsupported: return "Choose a GPX route within map coverage."
        case .busy: return "Finish or cancel the current map download first."
        case .limit: return "Download limit reached. Resume to save the next part of this route."
        case .incomplete: return "Some tiles were missing or unreadable. Resume later to fill the gaps."
        case .unavailable: return "The map service is unavailable. Saved tiles are ready to use. Try again later."
        case .storage: return "Check the offline map folder and available disk space."
        }
    }
}

/// An explicit offline download is independent of live scenery, weather,
/// accounts and community submissions. All rides share a single copy by XYZ.
actor OfflineMaps {
    static let shared = OfflineMaps(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("OpenZwift/OfflineMaps", isDirectory: true), library: .shared)

    private let library: MapLibrary?
    private let directory: URL
    private let session: URLSession
    private let pacing: Duration
    private let limits: Budget
    private var preparing = false
    private var nextRequest = ContinuousClock.now
    private var retry = Date.distantPast

    // https://openfreemap.org/tos/ permits separate user-initiated downloads.
    // Charge both providers and the catalog to the same conservative budget.
    private struct Budget {
        var requests: Int
        var bytes: Int
    }

    // The ephemeral session disables cookies, cached credentials and redirects.
    init(directory: URL, library: MapLibrary? = nil, session: URLSession = .multiplayerSession(),
         pacing: Duration = .milliseconds(350), requestLimit: Int = 3000, byteLimit: Int = 50_000_000) {
        self.library = library
        self.directory = directory
        self.session = session
        self.pacing = pacing
        limits = Budget(requests: min(requestLimit, 3000), bytes: min(byteLimit, 50_000_000))
    }

    deinit { session.invalidateAndCancel() }

    // Bundled tiles already include their own height grid. A second GPX
    // through the same neighbourhood should need no extra download.
    static let included: Set<RealTileID> = {
        let root = RealResources.url("Maps", in: "RSVE")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var result = Set<RealTileID>()
        for file in files where file.hasSuffix(".map") {
            let parts = file.dropLast(4).split(separator: "-")
            if parts.count == 2, let x = Int(parts[0]), let y = Int(parts[1]) {
                result.insert(RealTileID(z: 14, x: x, y: y))
            }
        }
        return result
    }()

    /// The finish, antimeridian and route reversal use the same neighbourhood
    /// rules as the renderer. Sorted requests disclose no journey order.
    static func plan(for track: RealTrack) -> [RealTileID] {
        var ids = Set<RealTileID>()
        for sample in track.samples {
            let fix = track.map.unproject(SIMD2(sample.x, -sample.z), elevation: 0)
            guard abs(fix.latitude) <= 85.051128 else { continue }
            let streets = RealTileID.nearby(fix, zoom: 14, meters: 500)
            ids.formUnion(streets)
            if !streets.allSatisfy(included.contains) {
                ids.formUnion(RealTileID.nearby(fix, zoom: 12, meters: 780))
            }
        }
        return ids.sorted { ($0.z, $0.y, $0.x) < ($1.z, $1.y, $1.x) }
    }

    private func file(_ id: RealTileID) -> URL {
        directory.appendingPathComponent("v1-\(id.z)-\(id.x)-\(id.y).tile")
    }

    // Keep downloaded Atlas cells isolated from both other servers and the
    // user's private Atlas. Their height grids replace separate terrain tiles.
    private func atlasFile(_ id: RealTileID, server: OnlineServer) -> URL {
        let key = SHA256.hash(data: Data(server.url.absoluteString.utf8)).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("atlas-\(key)-\(id.x)-\(id.y).tile")
    }

    func atlas(_ id: RealTileID, server: OnlineServer) -> AtlasTile? {
        guard id.z == 14, let data = read(atlasFile(id, server: server), cap: 2 << 20),
              let raw = MapLibrary.unpack(data, limit: 8 << 20) else { return nil }
        return try? AtlasTile.decode(raw, for: id)
    }

    private func capacity(_ id: RealTileID) -> Int { id.z == 12 ? 1_000_000 : 6_000_000 }

    private var isDirectory: Bool {
        let info = try? FileManager.default.attributesOfItem(atPath: directory.path)
        return info?[.type] as? FileAttributeType == .typeDirectory
    }

    // Include the tile key so a copied, truncated or swapped file cannot
    // count as saved. Never retain a positive existence check across calls.
    private func digest(_ data: Data, at url: URL) -> SHA256.Digest {
        var hash = SHA256()
        hash.update(data: Data(url.lastPathComponent.utf8))
        hash.update(data: data)
        return hash.finalize()
    }

    func data(_ id: RealTileID) -> Data? {
        read(file(id), cap: capacity(id))
    }

    private func read(_ url: URL, cap: Int) -> Data? {
        guard isDirectory, let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular, let size = info[.size] as? Int,
              (33...cap+32).contains(size), let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let stored = try? handle.read(upToCount: size+1), stored.count == size else { return nil }
        let payload = stored.dropLast(32)
        guard digest(payload, at: url).elementsEqual(stored.suffix(32)) else { return nil }
        return payload
    }

    private func inventory(_ ids: [RealTileID], server: OnlineServer?) async -> (OfflineMapStatus, [RealTileID]) {
        var status = OfflineMapStatus(total: ids.count)
        var missing = [RealTileID]()
        var needsTerrain = false
        for id in ids.reversed() {
            if Task.isCancelled { break }
            if id.z == 14, let tier = await library?.installedAtlas(id) {
                status.installed += 1
                if tier == .pro { status.installedPro += 1 }
                status.saved += 1
            } else if Self.included.contains(id) {
                status.included += 1
                status.saved += 1
            } else if id.z == 14, let server, let bytes = read(atlasFile(id, server: server), cap: 2 << 20) {
                status.saved += 1
                status.bytes += bytes.count
            } else if id.z == 12 && !needsTerrain {
                // All street cells already include elevation.
                status.total -= 1
            } else if let bytes = data(id) {
                if id.z == 14 { status.basicAreas.insert(id) }
                needsTerrain = true
                status.saved += 1
                status.bytes += bytes.count
            } else {
                needsTerrain = true
                missing.append(id)
            }
        }
        return (status, missing.reversed())
    }

    func status(for track: RealTrack, server: OnlineServer? = nil) async -> OfflineMapStatus {
        await inventory(Self.plan(for: track), server: server).0
    }

    func remove(_ track: RealTrack, server: OnlineServer? = nil) throws {
        guard !preparing else { throw OfflineMapError.busy }
        guard isDirectory else { return }
        for id in Self.plan(for: track) {
            var files = [file(id)]
            if id.z == 14, let server { files.append(atlasFile(id, server: server)) }
            for url in files {
                let info = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard info?[.type] as? FileAttributeType == .typeRegular else { continue }
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private func saveAtlas(_ id: RealTileID, server: OnlineServer, budget: inout Budget) async throws -> Int? {
        let path = server.request("/v1/atlas-tiles/\(id.x)/\(id.y)").url!.absoluteString
        guard let payload = try await fetch(path, cap: 2 << 20, budget: &budget, atlas: true),
              let raw = MapLibrary.unpack(payload, limit: 8 << 20),
              (try? AtlasTile.decode(raw, for: id)) != nil else { return nil }
        try Task.checkCancellation()
        try save(payload, to: atlasFile(id, server: server))
        return payload.count
    }

    /// Explicitly refresh basic downloads without removing a working offline
    /// map first. Opening a route or starting an offline workout never does this.
    func upgrade(_ track: RealTrack, server: OnlineServer) async throws -> Int {
        guard !preparing else { throw OfflineMapError.busy }
        preparing = true
        defer { preparing = false }
        let current = await status(for: track, server: server)
        try Task.checkCancellation()
        var budget = limits
        var count = 0
        for id in current.basicAreas.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            try Task.checkCancellation()
            if await library?.installedAtlas(id) != nil { continue }
            if try await saveAtlas(id, server: server, budget: &budget) != nil { count += 1 }
        }
        return count
    }

    /// No implicit continuation after a limit, failure, cancellation or restart.
    func prepare(_ track: RealTrack, server: OnlineServer? = nil,
                 progress: @Sendable (OfflineMapStatus) async -> Void = { _ in }) async throws {
        guard !preparing else { throw OfflineMapError.busy }
        preparing = true
        defer { preparing = false }
        try Task.checkCancellation()
        let ids = Self.plan(for: track)
        var (status, missing) = await inventory(ids, server: server)
        try Task.checkCancellation()
        await progress(status)
        guard status.total > 0 else { throw OfflineMapError.unsupported }
        guard !missing.isEmpty else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard isDirectory else { throw OfflineMapError.storage }
        var budget = limits
        if let server {
            for id in missing where id.z == 14 {
                try Task.checkCancellation()
                guard let size = try await saveAtlas(id, server: server, budget: &budget) else { continue }
                status.saved += 1
                status.bytes += size
                await progress(status)
            }
            try Task.checkCancellation()
            (status, missing) = await inventory(ids, server: server)
            await progress(status)
        }
        var planet: String?
        for id in missing {
            try Task.checkCancellation()
            let path: String
            if id.z == 14 {
                if planet == nil { planet = try await vectorRoot(budget: &budget) }
                guard let planet else { throw OfflineMapError.unavailable }
                path = "\(planet)/14/\(id.x)/\(id.y).pbf"
            } else {
                path = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/\(id.x)/\(id.y).png"
            }
            guard let raw = try await fetch(path, cap: capacity(id), budget: &budget) else { continue }
            try Task.checkCancellation()
            do {
                if id.z == 14 {
                    _ = try RealVectorTile.decode(raw, tile: id, track: track)
                } else {
                    _ = try RealHeightTile(data: raw)
                }
            } catch is RealTileError { continue }
            try Task.checkCancellation()
            try save(raw, to: file(id))
            if id.z == 14 { status.basicAreas.insert(id) }
            status.saved += 1
            status.bytes += raw.count
            await progress(status)
        }
        try Task.checkCancellation()
        if !status.complete { throw OfflineMapError.incomplete }
    }

    private func save(_ raw: Data, to url: URL) throws {
        let previous = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard isDirectory, previous == nil || previous?[.type] as? FileAttributeType == .typeRegular else {
            throw OfflineMapError.storage
        }
        var stored = raw
        stored.append(contentsOf: digest(raw, at: url))
        try stored.write(to: url, options: .atomic)
    }

    private func vectorRoot(budget: inout Budget) async throws -> String {
        struct Metadata: Decodable { let tiles: [String] }
        let catalog = "https://tiles.openfreemap.org/planet"
        let suffix = "/{z}/{x}/{y}.pbf"
        guard let raw = try await fetch(catalog, cap: 512_000, budget: &budget),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: raw),
              let path = metadata.tiles.first, path.hasPrefix(catalog + "/"), path.hasSuffix(suffix) else {
            throw OfflineMapError.unavailable
        }
        // Only a version segment may come from the catalog. Keep the host,
        // protocol, tile path, query and fragment under app control.
        let version = path.dropFirst(catalog.count + 1).dropLast(suffix.count)
        guard (1...128).contains(version.utf8.count), version != ".", version != "..",
              version.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else {
            throw OfflineMapError.unavailable
        }
        return catalog + "/" + version
    }

    private func fetch(_ path: String, cap: Int, budget: inout Budget, atlas: Bool = false) async throws -> Data? {
        // Reserve headroom for the largest possible response before issuing
        // a request, even when the server omits Content-Length or uses gzip.
        guard budget.requests > 0, budget.bytes >= cap else { throw OfflineMapError.limit }
        guard let url = URL(string: path), Date() >= retry else { throw OfflineMapError.unavailable }
        try await Task.sleep(until: nextRequest, clock: .continuous)
        try Task.checkCancellation()
        nextRequest = ContinuousClock.now.advanced(by: pacing)
        budget.requests -= 1
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("\(AppIdentity.name)/\(AppIdentity.version) macOS offline GPX maps (+https://github.com/dr1pvfx/openballern)",
                         forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.url == url else { throw OfflineMapError.unavailable }
            if http.statusCode == 429 || http.statusCode >= 500 {
                let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 40
                retry = Date().addingTimeInterval(min(86_400, max(40, seconds)))
            }
            guard [200, 204, 404].contains(http.statusCode), http.expectedContentLength <= cap else {
                throw OfflineMapError.unavailable
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < cap else { throw OfflineMapError.unavailable }
                if data.count.isMultiple(of: 16384) { try Task.checkCancellation() }
                data.append(byte)
            }
            try Task.checkCancellation()
            if http.expectedContentLength >= 0, http.value(forHTTPHeaderField: "Content-Encoding") == nil,
               http.expectedContentLength != data.count { throw OfflineMapError.unavailable }
            budget.bytes -= max(data.count, Int(http.expectedContentLength))
            guard http.statusCode == 200, !data.isEmpty else { return nil }
            if atlas {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == http.value(forHTTPHeaderField: "X-Atlas-SHA256") else { return nil }
            }
            return data
        } catch {
            try Task.checkCancellation()
            throw OfflineMapError.unavailable
        }
    }
}

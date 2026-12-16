import Foundation
import CryptoKit

/// Immutable, anonymous scenery. Keep a small moving window in memory,
/// isolated by server, outside the user's editable and offline libraries.
actor AtlasStream {
    struct Cell: Sendable {
        let atlas: AtlasTile

        func base(_ style: MapStyle?) -> MapTile {
            style == .high ? MapLibrary.textured(atlas) ?? atlas.tile : atlas.tile
        }
    }

    struct Route: Decodable, Identifiable, Sendable {
        let id, name, country: String
        let metres: Int
        let trackID: String?
        let cells: [[Int]]?
    }

    private let session: URLSession
    private let now: @Sendable () -> Date
    private var cells = [URL:Cell]()
    private var recent = [URL]()
    private var missing = [URL:Date]()
    private var retry = [URL:Date]()

    init(session: URLSession = .multiplayerSession(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.now = now
    }

    deinit { session.invalidateAndCancel() }

    private func read(_ request: URLRequest, limit: Int, tile: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == request.url, http.expectedContentLength <= limit else {
            bytes.task.cancel()
            if (response as? HTTPURLResponse)?.statusCode == 404 { throw RealTileError.unavailable }
            throw OnlineError.badResponse
        }
        var data = Data()
        data.reserveCapacity(max(0,Int(http.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw OnlineError.badResponse
            }
            data.append(byte)
        }
        try Task.checkCancellation()
        if tile {
            let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
            guard hash == http.value(forHTTPHeaderField:"X-Atlas-SHA256") else { throw RealTileError.malformed }
        }
        return data
    }

    func routes(server: OnlineServer) async throws -> [Route] {
        let data = try await read(server.request("/v1/atlas-classics"), limit: 1 << 20)
        let rows = try JSONDecoder().decode([Route].self, from:data)
        guard rows.count <= 256, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ valid($0) }) else { throw OnlineError.badResponse }
        return rows
    }

    private func valid(_ route: Route) -> Bool {
        route.id.range(of:"^[a-z0-9-]{1,60}$",options:.regularExpression) != nil &&
        (route.trackID.map(RealTrack.validID) ?? true) &&
        (20...500_000).contains(route.metres) && [route.name,route.country].allSatisfy {
            (1...80).contains($0.count) && $0.rangeOfCharacter(from:.controlCharacters) == nil
        }
    }

    func track(_ route: Route, server: OnlineServer) async throws -> RealTrack {
        guard valid(route) else { throw OnlineError.badResponse }
        let data = try await read(server.request("/v1/atlas-classics/\(route.id)"), limit: 8 << 20)
        let track = try await RealTrack.parse(data, name:route.name, online:false)
        if let id = route.trackID, id != track.id { throw OnlineError.badResponse }
        return track
    }

    func nearby(_ ids: [RealTileID], server: OnlineServer) async -> [RealTileID:Cell] {
        await withTaskGroup(of: (RealTileID, Cell?).self) { group in
            for id in ids.prefix(4) {
                group.addTask { (id, await self.fetch(id, server:server)) }
            }
            var found = [RealTileID:Cell]()
            for await (id, cell) in group { found[id] = cell }
            return found
        }
    }

    private func fetch(_ id: RealTileID, server: OnlineServer) async -> Cell? {
        guard id.z == 14, (0..<16384).contains(id.x), (0..<16384).contains(id.y), !Task.isCancelled else { return nil }
        var request = server.request("/v1/atlas-tiles/\(id.x)/\(id.y)")
        request.timeoutInterval = 4
        guard let url = request.url else { return nil }
        if let cell = cells[url] {
            recent.removeAll { $0 == url }
            recent.append(url)
            return cell
        }
        let date = now()
        guard missing[url,default:.distantPast] <= date, retry[server.url,default:.distantPast] <= date else { return nil }
        do {
            let data = try await read(request, limit:2 << 20, tile:true)
            guard let raw = MapLibrary.unpack(data,limit:8 << 20) else { throw RealTileError.malformed }
            let atlas = try AtlasTile.decode(raw,for:id)
            try Task.checkCancellation()
            let cell = Cell(atlas:atlas)
            recent.removeAll { $0 == url }
            recent.append(url)
            if recent.count > 8 { cells[recent.removeFirst()] = nil }
            cells[url] = cell
            return cell
        } catch {
            if !Task.isCancelled {
                // A missing or malformed cell must not suppress healthy neighbours.
                if error is URLError || error is OnlineError {
                    retry = retry.filter { $0.value > date }
                    retry[server.url] = date.addingTimeInterval(30)
                }
                missing = missing.filter { $0.value > date }
                missing[url] = date.addingTimeInterval(30)
            }
            return nil
        }
    }
}

import Foundation

extension OnlineServer {
    static let defaultMaps = OnlineServer(OnlineServer.suggested)!
}

/// Anonymous approved downloads use a separate session from explicit,
/// authenticated submissions. Never follow a redirect with map data.
actor CommunityMaps {
    private struct Result {
        let tile: MapTile?
        let expires: Date
    }

    private let session: URLSession
    private var recent = [URL: Result]()
    private var retry = [URL: Date]()

    init(session: URLSession = .multiplayerSession()) { self.session = session }
    deinit { session.invalidateAndCancel() }

    func approved(_ id: RealTileID, style: MapStyle?, server: OnlineServer) async -> MapTile? {
        let look = style?.rawValue ?? "auto"
        var request = server.request("/v1/maps/\(look)/\(id.x)/\(id.y)")
        request.timeoutInterval = 2
        guard let url = request.url, !Task.isCancelled else { return nil }
        let now = Date()
        if let hit = recent[url], hit.expires > now { return hit.tile }
        guard retry[server.url, default: .distantPast] < now else { return nil }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw OnlineError.badResponse }
            let tile: MapTile?
            if http.statusCode == 404 {
                bytes.task.cancel()
                tile = nil
            } else {
                guard http.statusCode == 200, http.expectedContentLength <= 2_097_152 else {
                    bytes.task.cancel()
                    throw OnlineError.badResponse
                }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 2_097_152 else {
                        bytes.task.cancel()
                        throw OnlineError.badResponse
                    }
                    data.append(byte)
                }
                let decoded = try MapTile.decode(data)
                guard decoded.id == id, style == nil || decoded.style == style else { throw OnlineError.badResponse }
                tile = decoded
            }
            try Task.checkCancellation()
            if recent.count >= 12, let oldest = recent.min(by: { $0.value.expires < $1.value.expires }) {
                recent[oldest.key] = nil
            }
            recent[url] = Result(tile: tile, expires: now.addingTimeInterval(300))
            return tile
        } catch {
            if !Task.isCancelled {
                retry = retry.filter { $0.value > now }
                retry[server.url] = now.addingTimeInterval(60)
            }
            return nil
        }
    }
}

/// Captured from the signed-in session. An editable lobby address must
/// never determine where to send a token.
struct MapSubmission {
    let server: OnlineServer
    let session: URLSession
    let identity: OnlineIdentity

    func send(_ tile: MapTile) async throws {
        guard !identity.guest else { throw OnlineError.expired }
        var request = server.request("/v1/maps", token: identity.token)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        request.httpBody = try encoder.encode(tile)
        try Task.checkCancellation()
        struct Receipt: Decodable { let ok: Bool }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 16_384 else { throw OnlineError.badResponse }
        switch http.statusCode {
        case 202:
            guard (try? JSONDecoder().decode(Receipt.self, from: data))?.ok == true else { throw OnlineError.badResponse }
        case 401, 403: throw OnlineError.expired
        case 400, 413: throw MapLibraryError.invalid
        case 429: throw OnlineError.message("Submission limit reached. Try again after review.")
        default: throw OnlineError.message("This server isn’t accepting maps right now.")
        }
    }
}

extension Multiplayer {
    var mapSubmission: MapSubmission? {
        guard let account = connectedUpload else { return nil }
        return MapSubmission(server: account.server, session: account.session, identity: account.identity)
    }
}

import CryptoKit
import Foundation

/// Only the openballern session crosses this API. Each provider's OAuth
/// credentials stay on the server that issued the session.
struct ConnectedUpload {
    let server: OnlineServer
    let session: URLSession
    let identity: OnlineIdentity
    var files = ActivityFiles.local

    var website: URL { server.url.appendingPathComponent("connections") }

    struct Provider: Decodable, Identifiable {
        let id, name, account: String
        let available, connected: Bool
        var importOnly: Bool?
        var autoUploadWithMap: Bool?  // Absent on older servers and read-only grants.
        var writableStrava: Bool {
            valid && id == "strava" && available && connected && importOnly != true
        }

        var valid: Bool {
            (1...40).contains(id.utf8.count) &&
            id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 } &&
            ConnectedUpload.validText(name, limit: 48) &&
            (account.isEmpty ? !connected : ConnectedUpload.validText(account, limit: 128))
        }
    }

    struct Receipt: Codable {
        enum Status: String, Codable { case processing, complete, duplicate }
        let status: Status
        let uploadID, activityURL: String?

        var valid: Bool {
            guard let uploadID else { return status != .processing }
            return digits(uploadID)
        }

        // Even self-hosted multiplayer servers may only link to an activity.
        func link(for provider: Provider) -> URL? {
            guard status != .processing, let activityURL else { return nil }
            let prefix: String
            switch provider.id {
            case "strava": prefix = "https://www.strava.com/activities/"
            case "intervals": prefix = "https://intervals.icu/activities/i"
            case "ridewithgps": prefix = "https://ridewithgps.com/trips/"
            default: return nil
            }
            guard activityURL.hasPrefix(prefix), digits(activityURL.dropFirst(prefix.count)) else { return nil }
            return URL(string: activityURL)
        }

        private func digits(_ value: some StringProtocol) -> Bool {
            (1...32).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
        }
    }

    private static func validText(_ value: String, limit: Int) -> Bool {
        (1...limit).contains(value.unicodeScalars.count) &&
            value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    private struct ListReply: Decodable { let providers: [Provider] }
    private struct Failure: Decodable { let error: String }

    func fetch() async throws -> [Provider] {
        let response: ListReply = try await send(server.request("/v1/connections", token: identity.token))
        let providers = response.providers
        guard providers.count <= 20, providers.allSatisfy(\.valid),
              Set(providers.map(\.id)).count == providers.count else { throw OnlineError.badResponse }
        return providers
    }

    func setAutoUpload(_ enabled: Bool, for provider: Provider) async throws {
        guard provider.writableStrava, provider.autoUploadWithMap != nil else { throw OnlineError.badResponse }
        struct Setting: Encodable { let account: String; let enabled: Bool; let includeMap = true }
        struct Reply: Decodable { let autoUploadWithMap: Bool }
        var request = server.request("/v1/connections/strava/auto-upload", token: identity.token)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Setting(account: provider.account, enabled: enabled))
        let reply: Reply = try await send(request)
        guard reply.autoUploadWithMap == enabled else { throw OnlineError.badResponse }
    }

    // Pending uploads survive closing the sheet or restarting the app.
    // Scope them to this player and destination without writing account IDs
    // or tokens into filenames.
    private func receiptFile(_ ride: RideSummary, _ provider: Provider) -> URL {
        let fields = [server.url.absoluteString, identity.id, provider.id, provider.account]
        let hash = SHA256.hash(data: Data(fields.joined(separator: "\0").utf8))
        let suffix = hash.map { String(format: "%02x", $0) }.joined()
        return files.directory.appendingPathComponent("\(ride.id).\(suffix).upload.json")
    }

    func receipt(for ride: RideSummary, provider: Provider) throws -> Receipt? {
        let file = receiptFile(ride, provider)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let value = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: file))
        guard value.valid else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    /// The caller explicitly selects either upload or check. Never fall
    /// through from a failed GET (including an expired ID) to another POST.
    func submit(_ ride: RideSummary, provider: Provider, name: String, check: Bool,
                automatic: Bool = false) async throws -> Receipt {
        if automatic {
            guard provider.writableStrava, provider.autoUploadWithMap == true, ride.input == RideInput.bluetooth.rawValue else {
                throw OnlineError.badResponse
            }
        }
        guard provider.valid, provider.available, provider.connected, provider.importOnly != true else { throw OnlineError.badResponse }
        let file = receiptFile(ride, provider)
        let path = "/v1/connections/\(provider.id)/uploads"
        let result: Receipt
        if let prior = try receipt(for: ride, provider: provider) {
            guard check, prior.status == .processing, let id = prior.uploadID else { return prior }
            do {
                result = try await send(server.request("\(path)/\(id)", token: identity.token))
            } catch UploadError.rejected(let reason) {
                // A definite processing failure allows a fresh, explicit submission.
                try FileManager.default.removeItem(at: file)
                throw OnlineError.message(reason)
            }
            guard result.uploadID == nil || result.uploadID == id else { throw OnlineError.badResponse }
        } else {
            guard !check else { throw OnlineError.message("Upload record missing. Check your activities before retrying.") }
            var request = try uploadRequest(ride, provider: provider, name: name)
            if automatic { request.setValue("1", forHTTPHeaderField: "X-Openballern-Auto-Upload") }
            result = try await send(request)
        }
        guard result.valid else { throw OnlineError.badResponse }
        let safe = Receipt(status: result.status, uploadID: result.uploadID,
                           activityURL: result.link(for: provider)?.absoluteString)
        try JSONEncoder().encode(safe).write(to: file, options: .atomic)
        return safe
    }

    private func uploadRequest(_ ride: RideSummary, provider: Provider, name: String) throws -> URLRequest {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validText(title, limit: 200) else { throw OnlineError.message("Use an activity name of 1–200 characters.") }
        let kind = provider.writableStrava ? ride.exportKind : .virtual
        let fit = try files.uploadData(ride, kind: kind)
        guard !fit.isEmpty, fit.count <= 8 * 1024 * 1024 else { throw OnlineError.message("This FIT file is empty or larger than 8 MB.") }
        let boundary = "openballern-\(UUID())"
        var body = Data()
        func append(_ text: String) { body.append(contentsOf: text.utf8) }
        for (field, value) in [("account", provider.account), ("name", title)] {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"ride.fit\"\r\n")
        append("Content-Type: application/octet-stream\r\n\r\n")
        body.append(fit)
        append("\r\n--\(boundary)--\r\n")
        var request = server.request("/v1/connections/\(provider.id)/uploads", token: identity.token)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    private enum UploadError: Error { case rejected(String) }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        try Task.checkCancellation()
        guard !identity.guest else { throw OnlineError.expired }
        var request = request
        request.timeoutInterval = 60
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 64 * 1024 else { throw OnlineError.badResponse }
        let decoder = JSONDecoder()
        switch http.statusCode {
        case 200...299:
            guard let result = try? decoder.decode(T.self, from: data) else { throw OnlineError.badResponse }
            return result
        case 401: throw OnlineError.expired
        case 404 where request.url?.path == "/v1/connections":
            throw OnlineError.message("Connected apps are unavailable on this server.")
        case 404 where request.httpMethod == "GET":
            throw OnlineError.message("Upload status expired or unavailable. Check directly with the connected app.")
        default:
            let message = (try? decoder.decode(Failure.self, from: data))?.error
            let reason = message.flatMap { Self.validText($0, limit: 200) ? $0 : nil } ?? "Couldn’t reach the connected app."
            if http.statusCode == 422, request.httpMethod == "GET" { throw UploadError.rejected(reason) }
            throw OnlineError.message(reason)
        }
    }
}

import Foundation

/// https://developers.strava.com/docs/uploads/
/// One request per call. Save the returned upload ID before polling. A lost
/// response can mean Strava accepted a POST, so never replay it automatically.
struct StravaUpload: Sendable {
    // Strava takes the public description from a separate multipart field.
    // Keep this text in sync with the hosted uploader and manual copy action.
    static let activityDescription = """
        Recorded with openballern · https://ballern.finn.wtf
        Virtual Ride. Speed and distance are simulated from recorded power.
        """

    struct Status: Equatable, Sendable {
        let uploadID: Int64
        let activityID: Int64?
        let status: String
        let error: String?
    }

    enum Failure: LocalizedError, Equatable {
        case unauthorized
        case rateLimited(retryAfter: TimeInterval?)
        case unavailable(retryAfter: TimeInterval?)
        case rejected(status: Int)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .unauthorized: return "Strava authorization expired. Reconnect your account."
            case .rateLimited: return "Strava’s request limit was reached. Try again later."
            case .unavailable: return "Strava is temporarily unavailable. Check your activities before retrying."
            case .rejected(403): return "Strava denied access. Reconnect with permission to upload activities."
            case .rejected(let status): return "Strava rejected the request (HTTP \(status))."
            case .invalidResponse: return "Unexpected Strava response. Check your activities before retrying."
            }
        }
    }

    private let session: URLSession
    private static let endpoint = URL(string: "https://www.strava.com/api/v3/uploads")!

    init(session: URLSession = .shared) {
        self.session = session
    }

    func upload(fit: Data, name: String, externalID: String, accessToken: String,
                kind: RideExportKind = .virtual) async throws -> Status {
        guard !fit.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var request = try StravaRequest.authorized(Self.endpoint, token: accessToken)
        request.httpMethod = "POST"
        let boundary = "openballern-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var data = Data()
        data.reserveCapacity(fit.count + 1024)
        func append(_ text: String) { data.append(contentsOf: text.utf8) }
        func field(_ key: String, _ value: String) {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n")
        }
        field("data_type", "fit")
        // The sport and the stationary flag are independent. A simulated
        // track is still a virtual ride, including in older road-tagged FITs.
        field("sport_type", "VirtualRide")
        switch kind {
        case .virtual:
            field("trainer", "1")
        case .realLife:
            // Strava hides indoor maps. Keep the simulated route private
            // and off public segment leaderboards in the original POST.
            field("visibility", "only_me")
        }
        field("description", Self.activityDescription)
        field("name", name)
        field("external_id", externalID)
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"ride.fit\"\r\n")
        append("Content-Type: application/octet-stream\r\n\r\n")
        data.append(fit)
        append("\r\n--\(boundary)--\r\n")
        request.httpBody = data
        return try await perform(request)
    }

    /// Strava recommends waiting at least one second between polls.
    func check(uploadID: Int64, accessToken: String) async throws -> Status {
        guard uploadID > 0 else { throw Failure.invalidResponse }
        let url = Self.endpoint.appendingPathComponent(String(uploadID))
        let status = try await perform(StravaRequest.authorized(url, token: accessToken))
        guard status.uploadID == uploadID else { throw Failure.invalidResponse }
        return status
    }

    private struct Envelope: Decodable {
        let id: Int64?
        let id_str: String?
        let activity_id: Int64?
        let status: String
        let error: String?
    }

    private func perform(_ request: URLRequest) async throws -> Status {
        let (data, response) = try await session.data(for: request, delegate: StravaRequest.NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        switch http.statusCode {
        case 200...299: break
        case 401: throw Failure.unauthorized
        case 429: throw Failure.rateLimited(retryAfter: retryDelay(http))
        case 408, 500...599: throw Failure.unavailable(retryAfter: retryDelay(http))
        default: throw Failure.rejected(status: http.statusCode)
        }
        guard let result = try? JSONDecoder().decode(Envelope.self, from: data),
              let id = result.id ?? result.id_str.flatMap(Int64.init), id > 0,
              result.activity_id.map({ $0 > 0 }) ?? true else { throw Failure.invalidResponse }
        let error = result.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Status(uploadID: id, activityID: result.activity_id, status: result.status,
                      error: error == "" ? nil : error)
    }

    private func retryDelay(_ response: HTTPURLResponse) -> TimeInterval? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let now = response.value(forHTTPHeaderField: "Date").flatMap(formatter.date(from:)) ?? Date()
        if let retry = response.value(forHTTPHeaderField: "Retry-After") {
            if let seconds = UInt(retry) { return TimeInterval(seconds) }
            if let time = formatter.date(from: retry) { return max(0, time.timeIntervalSince(now)) }
        }
        // Strava can send usage counters without a Retry-After header.
        // https://developers.strava.com/docs/rate-limits/
        guard response.statusCode == 429 else { return nil }
        func pair(_ key: String) -> [Int] {
            response.value(forHTTPHeaderField: key)?.split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? []
        }
        var period: TimeInterval = 0
        for key in ["X-RateLimit", "X-ReadRateLimit"] {
            let limits = pair(key + "-Limit"), used = pair(key + "-Usage")
            guard limits.count == 2, used.count == 2 else { continue }
            if used[0] >= limits[0] { period = max(period, 900) }
            if used[1] >= limits[1] { period = 86_400 }
        }
        guard period > 0 else { return nil }
        return period - now.timeIntervalSince1970.truncatingRemainder(dividingBy: period)
    }
}

enum StravaRequest {
    static func authorized(_ url: URL, token: String) throws -> URLRequest {
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw StravaUpload.Failure.unauthorized
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    /// Keep the bearer token and FIT body on the configured endpoint.
    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

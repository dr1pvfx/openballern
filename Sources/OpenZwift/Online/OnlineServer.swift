import Foundation

struct OnlineServer {
    static let suggested = "https://ballern.finn.wtf"
    let url: URL

    init?(_ address: String) {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && Self.privateHost(host)) else { return nil }
        parts.path = ""
        parts.scheme = scheme
        guard let url = parts.url else { return nil }
        self.url = url
    }

    private static func privateHost(_ host: String) -> Bool {
        if ["localhost", "[::1]", "127.0.0.1"].contains(host) { return true }
        let parts = host.components(separatedBy: ".")
        let bytes = parts.compactMap(UInt8.init)
        guard bytes.count == 4, bytes.map(String.init) == parts else { return false }
        return bytes[0] == 100 && (64...127).contains(bytes[1]) // Tailscale address space
    }

    func request(_ path: String, token: String? = nil, query: [URLQueryItem] = [],
                 socket: Bool = false) -> URLRequest {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty { parts.queryItems = query }
        if socket { parts.scheme = url.scheme == "https" ? "wss" : "ws" }
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }

    func rideRequest(_ ride: Ride, token: String, room: String, banded: Bool) -> URLRequest {
        request("/v1/ride", token: token, query: [
            .init(name: "world", value: ride.world.rawValue),
            .init(name: "room", value: room.uppercased()),
            .init(name: "band", value: banded && ride.roam == nil && !ride.mode.isTest ? "1" : "0"),
            .init(name: "demo", value: ride.source == .demo ? "1" : "0")
        ], socket: true)
    }
}

enum OnlineAccess: String, CaseIterable {
    case guest = "Guest", login = "Sign in", register = "Sign up"

    func request(to server: OnlineServer, username: String, password: String, name: String) throws -> URLRequest {
        var fields: [String: String] = [:]
        if self != .guest {
            let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (3...24).contains(username.count), username.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_")
            }) else { throw OnlineError.message("Use 3–24 letters, numbers or underscores for your username.") }
            guard (8...128).contains(password.utf8.count) else {
                throw OnlineError.message("Use a password of 8–128 bytes.")
            }
            fields = ["username": username, "password": password]
            if self == .register {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.unicodeScalars.count <= 30, !name.contains("@") else {
                    throw OnlineError.message("Choose a display name up to 30 characters without an @ sign.")
                }
                fields["name"] = name
            }
        }
        let path = self == .guest ? "/v1/guest" : self == .login ? "/v1/login" : "/v1/register"
        var request = server.request(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        return request
    }
}

enum OnlineError: LocalizedError {
    case message(String), expired, badResponse

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .expired: return "Session expired. Please join again."
        case .badResponse: return "Incompatible server response. Check the server address."
        }
    }
}

/// A session token or credentials must never follow a server redirect.
private final class OnlineRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension URLSession {
    static func multiplayerSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: OnlineRedirectPolicy(), delegateQueue: nil)
    }

    func onlineResponse<T: Decodable>(to request: URLRequest) async throws -> T {
        let (data, response) = try await data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 256 * 1024 else { throw OnlineError.badResponse }
        switch http.statusCode {
        case 200...299:
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw OnlineError.badResponse }
            return value
        case 401 where request.value(forHTTPHeaderField: "Authorization") != nil: throw OnlineError.expired
        case 401, 403: throw OnlineError.message("Check your username and password and try again.")
        case 409: throw OnlineError.message("Username already taken. Try another or sign in.")
        case 429: throw OnlineError.message("Too many requests. Wait a minute before trying again.")
        case 400: throw OnlineError.message("Check the username, password and display name.")
        case 500...599: throw OnlineError.message("Server unavailable. Try again shortly.")
        default: throw OnlineError.badResponse
        }
    }
}

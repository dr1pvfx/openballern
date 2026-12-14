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

    func accountRequest(_ path: String, _ fields: [String:String]) throws -> URLRequest {
        var request = request("/v1/" + path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        return request
    }
}

enum OnlineAccess: String, CaseIterable {
    case guest = "Guest", login = "Sign in", register = "Sign up"

    func request(to server: OnlineServer, email: String = "", username: String = "",
                 password: String = "", name: String = "") throws -> URLRequest {
        guard self != .guest else { return try server.accountRequest("guest", [:]) }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard email.utf8.count <= 254, !email.contains(where: \.isWhitespace),
              parts.count == 2, !parts[0].isEmpty, parts[1].contains(".") else {
            throw OnlineError.message("Enter your email address.")
        }
        if self == .register, password.unicodeScalars.count < 12 {
            throw OnlineError.message("Use at least 12 characters in your password.")
        }
        guard (8...128).contains(password.utf8.count) else {
            throw OnlineError.message("Use a password of 8–128 bytes.")
        }
        var fields = ["email": email, "password": password]
        if self == .register {
            let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (3...24).contains(username.count), username.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_")
            }) else { throw OnlineError.message("Use 3–24 letters, numbers or underscores for your username.") }
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.unicodeScalars.count <= 30, !name.contains("@") else {
                throw OnlineError.message("Choose a display name up to 30 characters without an @ sign.")
            }
            fields["username"] = username
            fields["name"] = name.isEmpty ? username : name
        }
        return try server.accountRequest(self == .login ? "login" : "register", fields)
    }
}

/// A pending registration carries no token and cannot enter a room.
enum AccessReply: Decodable {
    case signedIn(OnlineIdentity)
    case verification(String)
    case sent

    private enum Keys: CodingKey { case verificationRequired, email, ok }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        if try fields.decodeIfPresent(Bool.self, forKey: .verificationRequired) == true {
            let email = try fields.decode(String.self, forKey: .email)
            guard (3...254).contains(email.utf8.count), email.contains("@") else { throw OnlineError.badResponse }
            self = .verification(email)
        } else if try fields.decodeIfPresent(Bool.self, forKey: .ok) == true {
            self = .sent
        } else {
            self = .signedIn(try OnlineIdentity(from: decoder))
        }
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
        case 400...403 where request.url?.path == "/v1/verify":
            throw OnlineError.message("Check your password and code. Request a new code if it expired.")
        case 401, 403: throw OnlineError.message("Check your email and password and try again.")
        case 409: throw OnlineError.message("That username or email is already in use. Try another or sign in.")
        case 429: throw OnlineError.message("Too many requests. Wait a minute before trying again.")
        case 400: throw OnlineError.message("Check the email, username and password.")
        case 500...599: throw OnlineError.message("Server unavailable. Try again shortly.")
        default: throw OnlineError.badResponse
        }
    }
}

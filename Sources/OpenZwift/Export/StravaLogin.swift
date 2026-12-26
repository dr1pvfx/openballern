#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Network
import Security

enum StravaLoginError: LocalizedError {
    case settings, busy, browser, callback, timeout, denied, scope, disconnected, network, rejected, keychain

    var errorDescription: String? {
        switch self {
        case .settings: return "Enter the numeric Strava client ID and its client secret."
        case .busy: return "A Strava sign-in is already in progress."
        case .browser: return "Couldn’t open the default browser."
        case .callback: return "Couldn’t start a local Strava callback."
        case .timeout: return "Strava sign-in timed out. Connect again to retry."
        case .denied: return "Strava sign-in was declined."
        case .scope: return "Strava didn’t grant the requested activity permissions. Reconnect and allow access."
        case .disconnected: return "Connect Strava for this rider first."
        case .network: return "Couldn’t reach Strava. Check your internet connection and retry."
        case .rejected: return "Strava rejected the sign-in. Check the client ID and secret, then reconnect."
        case .keychain: return "Couldn’t access Keychain. Unlock your device and try again."
        }
    }
}

protocol StravaCredentialStore {
    func contains(_ rider: UUID) -> Bool
    func read(_ rider: UUID) throws -> Data?
    func save(_ data: Data, for rider: UUID) throws
    func remove(_ rider: UUID) throws
}

/// The macOS login keychain works for a locally signed app without a provisioning
/// profile. One non-synchronizing item per rider makes token rotation atomic.
private struct StravaKeychain: StravaCredentialStore {
    private func item(_ rider: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.openzwift.ride.strava",
         kSecAttrAccount: rider.uuidString]
    }

    func contains(_ rider: UUID) -> Bool {
        // The settings UI only needs to know whether the item exists.
        var query = item(rider)
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var attributes: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &attributes) == errSecSuccess
    }

    func read(_ rider: UUID) throws -> Data? {
        var query = item(rider)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw StravaLoginError.keychain }
        return bytes
    }

    func save(_ data: Data, for rider: UUID) throws {
        var attributes = item(rider)
        var status = SecItemUpdate(attributes as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            attributes[kSecValueData] = data
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StravaLoginError.keychain }
    }

    func remove(_ rider: UUID) throws {
        let status = SecItemDelete(item(rider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StravaLoginError.keychain }
    }
}

struct StravaAccess: OptionSet {
    let rawValue: Int
    static let read = Self(rawValue: 1)
    static let readAll = Self(rawValue: 3) // Also allows reading public rides.
    static let write = Self(rawValue: 4)

    var scope: String {
        var result = [String]()
        if contains(.read) { result.append(contains(.readAll) ? "activity:read_all" : "activity:read") }
        if contains(.write) { result.append("activity:write") }
        return result.joined(separator: ",")
    }

    static func granted(_ scope: String) -> Self {
        var result = Self()
        for value in scope.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "+" }) {
            switch value {
            case "activity:read": result.insert(.read)
            case "activity:read_all": result.insert(.readAll)
            case "activity:write": result.insert(.write)
            default: break
            }
        }
        return result
    }
}

private struct StravaTokens: Codable {
    let access_token: String
    let refresh_token: String
    let expires_at: TimeInterval
    var scope: String?

    // Before ride import, only upload-authorized accounts could be saved.
    var access: StravaAccess { scope.map(StravaAccess.granted) ?? .write }
}

private struct StravaAccount: Codable {
    let clientID: String
    let secret: String
    let tokens: StravaTokens
    // A previous map-free opt-in must not authorize sharing GPX or steered positions.
    var mappedAutoUploadID: UUID?
}

/// No redirects for POSTs carrying a client secret or refresh token.
private final class StravaTokenTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request, delegate: StravaTokenTransport())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            if let http = response as? HTTPURLResponse, [400, 401, 403].contains(http.statusCode) {
                throw StravaLoginError.rejected
            }
            throw StravaLoginError.network
        }
        return data
    }
}

@MainActor
final class StravaLogin {
    private let store: StravaCredentialStore
    private let open: (URL) -> Bool
    private let send: (URLRequest) async throws -> Data
    private var login: (rider: UUID, task: Task<Void, Error>)?
    private var refreshes: [UUID: Task<String, Error>] = [:]

    convenience init() {
        #if os(macOS)
        self.init(store: StravaKeychain(), open: { NSWorkspace.shared.open($0) }, send: StravaTokenTransport.send)
        #else
        self.init(store: StravaKeychain(), open: iPadFiles.authorize, send: StravaTokenTransport.send)
        #endif
    }

    init(store: StravaCredentialStore, open: @escaping (URL) -> Bool,
         send: @escaping (URLRequest) async throws -> Data) {
        self.store = store
        self.open = open
        self.send = send
    }

    func connected(rider: UUID) -> Bool { store.contains(rider) }

    private func account(_ rider: UUID) throws -> StravaAccount {
        guard let payload = try store.read(rider) else { throw StravaLoginError.disconnected }
        guard let account = try? JSONDecoder().decode(StravaAccount.self, from: payload) else {
            throw StravaLoginError.keychain
        }
        return account
    }

    func access(rider: UUID) throws -> StravaAccess { try account(rider).tokens.access }

    // A grant-specific opt-in, stored only in this rider’s Keychain entry.
    func autoUploadID(rider: UUID) throws -> UUID? {
        guard connected(rider: rider) else { return nil }
        return try account(rider).mappedAutoUploadID
    }

    func setAutoUpload(_ enabled: Bool, rider: UUID) throws {
        guard login?.rider != rider, refreshes[rider] == nil else { throw StravaLoginError.busy }
        var saved = try account(rider)
        guard !enabled || saved.tokens.access.contains(.write) else { throw StravaLoginError.scope }
        saved.mappedAutoUploadID = enabled ? UUID() : nil
        try store.save(JSONEncoder().encode(saved), for: rider)
    }

    func reconnect(rider: UUID, adding access: StravaAccess) async throws {
        let saved = try account(rider)
        try await connect(rider: rider, clientID: saved.clientID, secret: saved.secret,
                          access: saved.tokens.access.union(access))
    }

    func connect(rider: UUID, clientID: String, secret: String, access: StravaAccess = .write) async throws {
        guard login == nil, refreshes[rider] == nil else { throw StravaLoginError.busy }
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.utf8.allSatisfy({ (48...57).contains($0) }), (Int(id) ?? 0) > 0,
              !key.isEmpty, !key.contains(where: \.isWhitespace) else { throw StravaLoginError.settings }

        let task = Task {
            try Task.checkCancellation()
            let callback = try StravaCallback(required: access)
            #if os(iOS)
            defer { iPadFiles.closeAuthorization() }
            #endif
            let code = try await callback.authorize(clientID: id, open: open)
            try Task.checkCancellation()
            _ = try await exchange(rider, clientID: id, secret: key, code: code, refresh: nil, access: access)
        }
        login = (rider, task)
        defer { login = nil }
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    func cancel() { login?.task.cancel() }

    func forget(rider: UUID) throws {
        if login?.rider == rider { cancel() }
        refreshes[rider]?.cancel()
        try store.remove(rider)
    }

    func token(rider: UUID, refresh: Bool = false, requiring access: StravaAccess = .write) async throws -> String {
        try Task.checkCancellation()
        guard login?.rider != rider else { throw StravaLoginError.busy }
        let account = try account(rider)
        guard account.tokens.access.contains(access) else { throw StravaLoginError.scope }
        if let pending = refreshes[rider] {
            let token = try await pending.value
            try Task.checkCancellation()
            return token
        }
        if !refresh && account.tokens.expires_at > Date().timeIntervalSince1970 + 60 {
            return account.tokens.access_token
        }
        // Strava can invalidate the previous refresh token immediately. Share
        // one rotation even if multiple requests start together.
        let task = Task {
            try await exchange(rider, clientID: account.clientID, secret: account.secret,
                               code: nil, refresh: account.tokens.refresh_token, access: account.tokens.access)
        }
        refreshes[rider] = task
        defer { refreshes[rider] = nil }
        let token = try await task.value
        try Task.checkCancellation()
        return token
    }

    private func exchange(_ rider: UUID, clientID: String, secret: String,
                          code: String?, refresh: String?, access: StravaAccess) async throws -> String {
        var fields = ["client_id": clientID, "client_secret": secret,
                      "grant_type": code == nil ? "refresh_token" : "authorization_code"]
        fields["code"] = code
        fields["refresh_token"] = refresh
        let formSafe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        var request = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: formSafe) ?? "")
        }.joined(separator: "&")
        request.httpBody = Data(form.utf8)
        let bytes: Data
        do {
            try Task.checkCancellation()
            bytes = try await send(request)
        } catch {
            try Task.checkCancellation()
            // Never surface URLs, response bodies, or request fields.
            throw (error as? StravaLoginError) ?? StravaLoginError.network
        }
        try Task.checkCancellation() // Local logout may have happened during the request.
        guard var tokens = try? JSONDecoder().decode(StravaTokens.self, from: bytes),
              !tokens.access_token.isEmpty, !tokens.refresh_token.isEmpty,
              tokens.expires_at > Date().timeIntervalSince1970 else { throw StravaLoginError.rejected }
        if let scope = tokens.scope, !StravaAccess.granted(scope).contains(access) { throw StravaLoginError.scope }
        // The callback verified these grants. Rotation responses can omit scope.
        tokens.scope = access.scope
        let consent = refresh == nil ? nil : try autoUploadID(rider: rider)
        let account = StravaAccount(clientID: clientID, secret: secret, tokens: tokens, mappedAutoUploadID: consent)
        try store.save(JSONEncoder().encode(account), for: rider)
        return tokens.access_token
    }
}

/// One short-lived browser sign-in. The server accepts only a GET to the exact
/// 127.0.0.1 endpoint and a fresh, unpredictable state from this attempt.
@MainActor
final class StravaCallback {
    private let listener: NWListener
    private let state: String
    private var wait: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var host = ""

    private let required: StravaAccess

    init(required: StravaAccess = .write) throws {
        self.required = required
        var nonce = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess else {
            throw StravaLoginError.callback
        }
        state = nonce.map { String(format: "%02x", $0) }.joined()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        do { listener = try NWListener(using: parameters) }
        catch { throw StravaLoginError.callback }
    }

    func authorize(clientID: String, timeoutSeconds: Double = 180, open: @escaping (URL) -> Bool) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                wait = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(timeoutSeconds)) } catch { return }
                    self?.finish(.failure(StravaLoginError.timeout))
                }
                listener.stateUpdateHandler = { [weak self] status in
                    MainActor.assumeIsolated {
                        guard let self, self.wait != nil else { return }
                        switch status {
                        case .ready:
                            guard self.host.isEmpty, let port = self.listener.port else { return }
                            self.host = "127.0.0.1:\(port.rawValue)"
                            var url = URLComponents(string: "https://www.strava.com/oauth/authorize")!
                            url.queryItems = [
                                URLQueryItem(name: "client_id", value: clientID),
                                URLQueryItem(name: "response_type", value: "code"),
                                URLQueryItem(name: "redirect_uri", value: "http://\(self.host)/strava/callback"),
                                URLQueryItem(name: "scope", value: self.required.scope),
                                URLQueryItem(name: "approval_prompt", value: "force"),
                                URLQueryItem(name: "state", value: self.state)
                            ]
                            guard let address = url.url, open(address) else {
                                self.finish(.failure(StravaLoginError.browser))
                                return
                            }
                        case .failed: self.finish(.failure(StravaLoginError.callback))
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] client in
                    MainActor.assumeIsolated {
                        guard let self, self.wait != nil, self.clients.count < 8,
                              case .hostPort(.ipv4(.loopback), _) = client.endpoint else {
                            client.cancel()
                            return
                        }
                        self.clients[ObjectIdentifier(client)] = client
                        client.start(queue: .main)
                        self.receive(client, Data())
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak client] in
                            if let client { self?.clients.removeValue(forKey: ObjectIdentifier(client))?.cancel() }
                        }
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation = wait else { return }
        wait = nil
        timeout?.cancel()
        listener.cancel()
        clients.values.forEach { $0.cancel() }
        clients.removeAll()
        continuation.resume(with: result)
    }

    private func receive(_ client: NWConnection, _ buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192 - buffer.count) {
            [weak self] chunk, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, self.wait != nil else { client.cancel(); return }
                let data = buffer + (chunk ?? Data())
                guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
                    if error == nil && !complete && data.count < 8192 { self.receive(client, data) }
                    else { self.clients.removeValue(forKey: ObjectIdentifier(client))?.cancel() }
                    return
                }
                self.clients.removeValue(forKey: ObjectIdentifier(client))
                let header = String(decoding: data[..<end.lowerBound], as: UTF8.self)
                let result = Self.parse(header, host: self.host, state: self.state, required: self.required)
                let message = result == nil ? "Invalid request." : "Return to openballern to check your Strava connection."
                let body = "<!doctype html><meta charset=utf-8><title>openballern</title><p>\(message)</p>"
                let response = "HTTP/1.1 \(result == nil ? "400 Bad Request" : "200 OK")\r\n" +
                    "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n" +
                    "Content-Security-Policy: default-src 'none'; frame-ancestors 'none'\r\n" +
                    "Referrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
                client.send(content: Data(response.utf8), completion: .contentProcessed { _ in client.cancel() })
                if let result { self.finish(result) }
            }
        }
    }

    static func parse(_ header: String, host: String, state: String,
                      required: StravaAccess = .write) -> Result<String, Error>? {
        let lines = header.components(separatedBy: "\r\n")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == host,
              let request = lines.first?.split(separator: " "), request.count == 3,
              request[0] == "GET", request[1].hasPrefix("/strava/callback?"), request[2] == "HTTP/1.1",
              let url = URLComponents(string: String(request[1])), url.fragment == nil,
              let items = url.queryItems, Set(items.map(\.name)).count == items.count else { return nil }
        func parameter(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
        guard parameter("state") == state else { return nil }
        if parameter("error") != nil { return .failure(StravaLoginError.denied) }
        guard let code = parameter("code"), !code.isEmpty else { return nil }
        guard StravaAccess.granted(parameter("scope") ?? "").contains(required) else { return .failure(StravaLoginError.scope) }
        return .success(code)
    }
}

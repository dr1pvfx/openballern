import Foundation

struct OnlineClubs: Decodable, Equatable {
    let clubs: [OnlineClub]
    let invitations: [OnlineClubInvitation]
}

struct OnlineClub: Decodable, Equatable, Identifiable {
    let id, name, owner: String
    let owned: Bool
    let memberCount: Int
}

struct OnlineClubInvitation: Decodable, Equatable, Identifiable {
    let id, name, owner: String
}

struct OnlineClubMember: Decodable, Identifiable {
    let username, name: String
    var id: String { username }
}

struct OnlineClubRoster: Decodable {
    let name, owner: String
    let owned: Bool
    let members: [OnlineClubMember]
}

struct ClubChange: Encodable {
    enum Action: String, Encodable { case create, invite, share, email, revoke, accept, decline, join, leave }
    let action: Action
    var id: String? = nil
    var name: String? = nil
    var username: String? = nil
    var token: String? = nil
}

struct ClubChangeResult: Decodable {
    let ok: Bool
    let id, token: String?
}

enum ClubInviteLink {
    private static let path = "/club-invite"

    static func url(server: OnlineServer, token: String) throws -> URL {
        guard validKey(token, bytes: 32), var parts = URLComponents(url: server.url, resolvingAgainstBaseURL: false)
        else { throw OnlineError.badResponse }
        parts.path = path
        parts.fragment = token
        guard let url = parts.url else { throw OnlineError.badResponse }
        return url
    }

    static func token(from text: String, server: OnlineServer) throws -> String {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                        encodingInvalidCharacters: false),
              parts.percentEncodedPath == path, let token = parts.percentEncodedFragment, validKey(token, bytes: 32)
        else { throw OnlineError.message("Paste a complete openballern club invite link.") }
        parts.fragment = nil
        parts.path = ""
        guard let address = parts.string, let source = OnlineServer(address),
              let signedIn = URLComponents(url: server.url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == signedIn.scheme?.lowercased(),
              source.url.host?.lowercased() == server.url.host?.lowercased(),
              effectivePort(parts) == effectivePort(signedIn)
        else { throw OnlineError.message("This invitation is for another server. Sign in there to join.") }
        return token
    }

    static func validKey(_ key: String, bytes: Int) -> Bool {
        guard key.utf8.count == (bytes * 8 + 5) / 6, key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return false }
        let base64 = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.count == bytes else { return false }
        return data.base64EncodedString() == padded
    }

    private static func effectivePort(_ url: URLComponents) -> Int {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }
}

struct ClubEmailDraft {
    let address: String

    init(_ raw: String) throws {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.!$%&'*+-/=?^_`{|}~")
        guard address.utf8.count <= 254, parts.count == 2, (1...64).contains(parts[0].utf8.count),
              parts[0].unicodeScalars.allSatisfy(allowed.contains),
              !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains(".."),
              Self.validDomain(parts[1])
        else { throw OnlineError.message("Enter a valid email address.") }
        self.address = address
    }

    private static func validDomain(_ value: Substring) -> Bool {
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-") &&
            label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    func url(club: String, invite: URL) throws -> URL {
        guard club.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        else { throw OnlineError.badResponse }
        // Encode path and query independently. A recipient or club name
        // cannot add another address or inject mail headers.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var parts = URLComponents()
        parts.scheme = "mailto"
        guard let to = address.addingPercentEncoding(withAllowedCharacters: allowed),
              let subject = "Join \(club) on openballern".addingPercentEncoding(withAllowedCharacters: allowed),
              let body = "You’re invited to join \(club) on openballern.\r\n\r\n\(invite.absoluteString)\r\n\r\nThis link can be used once and expires in 7 days."
                .addingPercentEncoding(withAllowedCharacters: allowed)
        else { throw OnlineError.badResponse }
        parts.percentEncodedPath = to.replacingOccurrences(of: "%40", with: "@")
        parts.percentEncodedQuery = "subject=\(subject)&body=\(body)"
        guard let url = parts.url else { throw OnlineError.badResponse }
        return url
    }
}

extension Multiplayer {
    func clubRequest<T>(_ operation: (SocialClient) async throws -> T) async throws -> T {
        // Use the signed-in connection, which stays pinned when the lobby address changes.
        guard let connection = connectedUpload else { throw OnlineError.message("Sign in to use clubs.") }
        let token = connection.identity.token
        let client = SocialClient(server: connection.server, session: connection.session, token: token)
        do {
            let result = try await operation(client)
            guard identity?.token == token, !Task.isCancelled else { throw CancellationError() }
            return result
        } catch {
            guard identity?.token == token, !Task.isCancelled else { throw CancellationError() }
            if case OnlineError.expired = error { reset() }
            if let onlineError = error as? OnlineError { throw onlineError }
            throw OnlineError.message("Can’t reach the server. Check your connection.")
        }
    }
}

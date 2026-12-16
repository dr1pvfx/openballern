import Foundation
import Security

/// One server-issued session per local rider. Only read the secret for the
/// selected rider, even when two local riders use the same online account.
struct SavedLogin: Codable, Equatable, Sendable {
    let origin: String
    let accountID: String
    let token: String

    init(server: OnlineServer, account: OnlineIdentity) {
        origin = server.url.absoluteString
        accountID = account.id
        token = account.token
    }

    private struct Member: Decodable {
        let id, name: String
        let guest: Bool
    }

    func validate(on server: OnlineServer, session: URLSession) async throws -> OnlineIdentity {
        guard server.url.absoluteString == origin else { throw OnlineError.expired }
        let member: Member = try await session.onlineResponse(to: server.request("/v1/me", token: token))
        guard !member.guest, member.id == accountID else { throw OnlineError.expired }
        let account = OnlineIdentity(token: token, id: member.id, name: member.name, guest: false)
        guard account.valid else { throw OnlineError.badResponse }
        return account
    }
}

protocol LoginStore {
    func contains(_ rider: UUID) -> Bool
    func read(_ rider: UUID) async throws -> SavedLogin?
    func save(_ login: SavedLogin, for rider: UUID) throws
    func remove(_ rider: UUID) throws
}

struct LoginKeychain: LoginStore {
    let defaults: UserDefaults
    var service = "local.openzwift.ride.membership"

    private func key(_ rider: UUID) -> String { service + "." + rider.uuidString }

    // Only the opt-in flag lives in preferences. Clearing it first prevents
    // automatic sign-in after logout even if Keychain is temporarily locked.
    func contains(_ rider: UUID) -> Bool { defaults.bool(forKey: key(rider)) }

    private func item(_ rider: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: rider.uuidString, kSecAttrSynchronizable: false]
    }

    private static let unavailable = OnlineError.message("Couldn’t access Keychain. Unlock your device and try again.")

    func read(_ rider: UUID) async throws -> SavedLogin? {
        guard contains(rider) else { return nil }
        var query = item(rider)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw Self.unavailable }
        return try JSONDecoder().decode(SavedLogin.self, from: bytes)
    }

    func save(_ login: SavedLogin, for rider: UUID) throws {
        defaults.removeObject(forKey: key(rider))
        let bytes = try JSONEncoder().encode(login)
        var attributes = item(rider)
        var status = SecItemUpdate(attributes as CFDictionary, [kSecValueData: bytes] as CFDictionary)
        if status == errSecItemNotFound {
            attributes[kSecValueData] = bytes
            attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.unavailable }
        defaults.set(true, forKey: key(rider))
    }

    func remove(_ rider: UUID) throws {
        defaults.removeObject(forKey: key(rider))
        let status = SecItemDelete(item(rider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.unavailable }
    }
}

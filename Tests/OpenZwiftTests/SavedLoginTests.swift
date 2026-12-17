import SwiftUI
import XCTest
@testable import OpenZwift

private final class LoginFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let host = request.url!.host!
        let json: String
        var status = 200
        switch request.url!.path {
        case "/v1/register":
            status = 202
            json = #"{"verificationRequired":true,"email":"test@example.com"}"#
        case "/v1/login", "/v1/verify":
            json = #"{"token":"session","id":"member","name":"Sky","guest":false}"#
        case "/v1/guest":
            json = #"{"token":"guest","id":"visitor","name":"Guest","guest":true}"#
        case "/v1/me":
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer session")
            XCTAssertEqual(request.httpMethod, "GET")
            switch host {
            case "club.invalid": json = #"{"id":"member","name":"Updated name","guest":false}"#
            case "revoked.invalid": status = 401; json = "{}"
            case "offline.invalid": status = 503; json = "{}"
            case "mismatch.invalid": json = #"{"id":"someone-else","name":"Sky","guest":false}"#
            default: XCTFail("Session sent to unexpected origin"); json = "{}"
            }
        case "/v1/social", "/v1/clubs":
            // The setup header checks for friend and club invitations after login.
            XCTAssertEqual(host, "club.invalid")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer session")
            json = request.url!.path == "/v1/social"
                ? #"{"username":"sky","friends":[],"rides":[]}"#
                : #"{"clubs":[],"invitations":[]}"#
        case "/v1/logout":
            json = #"{"ok":true}"#
        default:
            XCTFail("Unexpected request to \(request.url!.path)")
            json = "{}"
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class MemoryLogins: LoginStore {
    var saved = [UUID: SavedLogin]()
    var reads = [UUID]()
    var hold: CheckedContinuation<Void, Never>?
    var pause = false
    var unavailable = false
    func contains(_ rider: UUID) -> Bool { saved[rider] != nil }
    func read(_ rider: UUID) async throws -> SavedLogin? {
        reads.append(rider)
        if pause { await withCheckedContinuation { hold = $0 } }
        if unavailable { throw OnlineError.message("Keychain unavailable") }
        return saved[rider]
    }
    func save(_ login: SavedLogin, for rider: UUID) throws {
        if unavailable { throw OnlineError.message("Keychain unavailable") }
        saved[rider] = login
    }
    func remove(_ rider: UUID) throws { saved[rider] = nil }
}

@MainActor
final class SavedLoginTests: XCTestCase {
    private func client(_ store: LoginStore) -> Multiplayer {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginFixture.self]
        let online = Multiplayer(session: URLSession(configuration: config), logins: store)
        online.address = "https://club.invalid"
        return online
    }

    private func login(_ online: Multiplayer) async {
        await online.join(.login, email: "test@example.com", password: "example password")
    }

    private func welcome(_ game: Game) -> NSWindow {
        _ = NSApplication.shared
        game.open(.welcome)
        let rect = CGRect(x: 0, y: 0, width: 940, height: 632)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: RideOverlay(game: game))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func waitForLogin(_ game: Game) async throws {
        for _ in 0..<150 where game.panel == .welcome { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(game.panel, .setup)
        XCTAssertEqual(game.online.identity?.id, "member")
    }

    func testRestoredMemberIsOnlineForNextRideWithoutUploadsOrEarlyPresence() async throws {
        let store = MemoryLogins()
        let game = Game(previewOnly: true, previewOnline: client(store))
        await login(game.online)
        XCTAssertTrue(game.online.hasLogin)
        game.online.uploadNewRides = true
        let restored = Game(previewOnly: true, previewLibrary: game.library, previewOnline: client(store))
        restored.online.address = "https://different.invalid"
        let window = welcome(restored)
        defer { window.contentView = nil }
        try await waitForLogin(restored)
        XCTAssertEqual(store.reads, [game.library.active])
        XCTAssertEqual(restored.online.identity?.name, "Updated name")
        XCTAssertEqual(restored.online.address, "https://club.invalid")
        XCTAssertTrue(restored.online.enabled)
        XCTAssertFalse(restored.online.uploadNewRides)
        XCTAssertFalse(restored.online.shareLocation)
        XCTAssertFalse(restored.online.riding)
        restored.online.reset()
        XCTAssertTrue(store.saved.isEmpty)
        await restored.online.restoreLogin()
        XCTAssertNil(restored.online.identity)
    }

    func testSharedAccountWaitsForRiderAndSwitchKeepsOtherLogin() async throws {
        var library = Library()
        library.riders[0].name = "Alex"
        let first = library.rider
        let second = Rider(name: "Sam", ftp: 180)
        library.riders.append(second)
        let store = MemoryLogins()
        let initial = client(store)
        initial.selectProfile(first.id, defaults: nil)
        await login(initial)
        initial.selectProfile(second.id, defaults: nil)
        XCTAssertNil(initial.identity)
        initial.address = "https://club.invalid"
        await login(initial)
        XCTAssertEqual(store.saved.count, 2)
        let game = Game(previewOnly: true, previewLibrary: library, previewOnline: client(store))
        let window = welcome(game)
        defer { window.contentView = nil }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(game.choosingRider)
        XCTAssertTrue(store.reads.isEmpty)
        XCTAssertNil(game.online.identity)
        game.chooseRider(second)
        try await waitForLogin(game)
        XCTAssertEqual(game.library.active, second.id)
        XCTAssertEqual(game.ride.rider.ftp, 180)
        XCTAssertEqual(store.reads, [second.id])
        game.online.room = "TEST"
        game.online.uploadNewRides = true
        game.showRiderPicker()
        game.chooseRider(first)
        try await waitForLogin(game)
        XCTAssertEqual(game.library.active, first.id)
        XCTAssertTrue(game.online.room.isEmpty)
        XCTAssertFalse(game.online.uploadNewRides)
        XCTAssertEqual(store.reads, [second.id, first.id])
        game.online.reset()
        XCTAssertFalse(store.contains(first.id))
        XCTAssertTrue(store.contains(second.id))
    }

    func testVerificationGuestAndTemporaryLogin() async {
        let store = MemoryLogins()
        let online = client(store)
        online.selectProfile(UUID(), defaults: nil)
        await online.join(.register, email: "test@example.com", username: "test", password: "example password")
        XCTAssertTrue(store.saved.isEmpty)
        await online.verify("000123", password: "example password")
        XCTAssertTrue(online.hasLogin)
        online.reset()
        await online.join(.guest)
        XCTAssertFalse(online.hasLogin)
        online.reset()
        online.rememberLogin = false
        await login(online)
        XCTAssertNotNil(online.identity)
        XCTAssertTrue(store.saved.isEmpty)
    }

    func testAddingALocalRiderNeverInheritsTheActiveAccount() async throws {
        let store = MemoryLogins()
        let game = Game(previewOnly: true, previewOnline: client(store))
        let first = game.library.rider
        await login(game.online)
        game.showRiderPicker()
        let next = Rider(name: "New rider")
        game.chooseRider(next)
        XCTAssertEqual(game.panel, .welcome)
        XCTAssertEqual(game.library.active, next.id)
        XCTAssertNil(game.online.identity)
        XCTAssertFalse(game.online.hasLogin)
        XCTAssertTrue(store.contains(first.id))
        await game.online.restoreLogin()
        XCTAssertTrue(store.reads.isEmpty)
        game.close()
        XCTAssertEqual(game.panel, .setup)
        XCTAssertFalse(game.online.enabled)
        game.start()
        game.showRiderPicker()
        XCTAssertFalse(game.choosingRider)
    }

    func testExpiryAndAccountMismatchForgetOnlyInvalidSession() async {
        for name in ["revoked", "mismatch", "offline"] {
            let store = MemoryLogins()
            let online = client(store)
            online.selectProfile(UUID(), defaults: nil)
            online.address = "https://\(name).invalid"
            await login(online)
            online.reset(keepLogin: true)
            await online.restoreLogin()
            XCTAssertNil(online.identity)
            XCTAssertFalse(online.connecting)
            XCTAssertNotNil(online.error)
            XCTAssertEqual(online.hasLogin, name == "offline")
        }
    }

    func testCancellingOrSwitchingDuringReadCannotAttachLateLogin() async throws {
        for switching in [false, true] {
            let store = MemoryLogins()
            let online = client(store)
            let game = Game(previewOnly: true, previewOnline: online)
            let rider = game.library.active
            await login(online)
            online.reset(keepLogin: true)
            game.open(.welcome)
            store.pause = true
            let task = Task { await online.restoreLogin() }
            for _ in 0..<100 where store.hold == nil { try await Task.sleep(for: .milliseconds(5)) }
            let hold = try XCTUnwrap(store.hold)
            if switching { XCTAssertTrue(game.saveRider(Rider(name: "Next"))) }
            else { game.close() }
            hold.resume()
            await task.value
            XCTAssertNil(online.identity)
            XCTAssertFalse(online.connecting)
            XCTAssertTrue(store.contains(rider))
        }
    }

    func testStorageFailureDoesNotBlockManualSignIn() async {
        let store = MemoryLogins()
        let game = Game(previewOnly: true, previewOnline: client(store))
        store.unavailable = true
        await login(game.online)
        XCTAssertNotNil(game.problem)
        XCTAssertNotNil(game.online.identity)
        XCTAssertFalse(game.online.hasLogin)
    }

    func testLoopbackKeychainAndSignOut() async throws {
        // The multiplayer suite consumes the signup budget on its own server.
        guard let address = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_LOGIN_KEYCHAIN"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENBALLERN_TEST_LOGIN_KEYCHAIN to a separate disposable loopback URL.")
        }
        let service = "local.openballern.login-test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: service))
        let store = LoginKeychain(defaults: defaults, service: service)
        let profile = UUID()
        defer { try? store.remove(profile); defaults.removePersistentDomain(forName: service) }
        let user = "test_" + UUID().uuidString.prefix(8)
        let account = Multiplayer(logins: store)
        account.selectProfile(profile, defaults: nil)
        account.address = address
        await account.join(.register, email: user + "@example.com", username: user, password: UUID().uuidString)
        let id = try XCTUnwrap(account.identity?.id)
        XCTAssertTrue(account.hasLogin)
        let secondProfile = UUID()
        defer { try? store.remove(secondProfile) }
        account.selectProfile(secondProfile, defaults: nil)
        account.address = address
        let otherUser = "test_" + UUID().uuidString.prefix(8)
        await account.join(.register, email: otherUser + "@example.com", username: otherUser, password: UUID().uuidString)
        let otherID = try XCTUnwrap(account.identity?.id)
        XCTAssertNotEqual(id, otherID)
        let next = Multiplayer(logins: store)
        next.selectProfile(profile, defaults: nil)
        await next.restoreLogin()
        XCTAssertEqual(next.identity?.id, id)
        next.reset()
        XCTAssertFalse(store.contains(profile))
        next.selectProfile(secondProfile, defaults: nil)
        await next.restoreLogin()
        XCTAssertEqual(next.identity?.id, otherID)
        next.reset()
    }
}

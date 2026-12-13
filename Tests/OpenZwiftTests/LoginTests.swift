import Foundation
import XCTest
@testable import OpenZwift

private final class FakeLoginStore: StravaCredentialStore {
    var values: [UUID: Data] = [:]
    func contains(_ rider: UUID) -> Bool { values[rider] != nil }
    func read(_ rider: UUID) throws -> Data? { values[rider] }
    func save(_ data: Data, for rider: UUID) throws { values[rider] = data }
    func remove(_ rider: UUID) throws { values[rider] = nil }
}

final class LoginTests: XCTestCase {
    @MainActor
    func testInvalidStateHostAndUnapprovedScopes() async throws {
        let host = "127.0.0.1:49153"
        func callback(_ query: String, _ header: String? = nil) -> Result<String, Error>? {
            StravaCallback.parse("GET /strava/callback?\(query) HTTP/1.1\r\nHost: \(header ?? host)",
                                 host: host, state: "expected")
        }
        let query = "state=expected&scope=read%2Cactivity%3Awrite&code=ok"
        XCTAssertEqual(try callback(query)?.get(), "ok")
        XCTAssertNil(callback(query, "example.com"))
        XCTAssertNil(callback(query + "&code=another"))
        XCTAssertNil(callback(query + "&state=expected"))
        XCTAssertNil(callback("state=unexpected&scope=activity:write&code=ok"))
        XCTAssertThrowsError(try callback("state=expected&error=access_denied")?.get())
        XCTAssertThrowsError(try callback("state=expected&scope=activity:write_all&code=ok")?.get())
        XCTAssertThrowsError(try callback("state=expected&code=ok")?.get())
    }

    @MainActor
    func testBrowserTimeoutAndCancellation() async throws {
        let callback = try StravaCallback()
        do {
            _ = try await callback.authorize(clientID: "1", timeoutSeconds: 0.1, open: { _ in true })
            XCTFail("Expected timeout")
        } catch StravaLoginError.timeout { }
        let login = StravaLogin(store: FakeLoginStore(), open: { _ in true }, send: { _ in
            XCTFail("Cancelled sign-in must not exchange a code")
            return Data()
        })
        let task = Task { try await login.connect(rider: UUID(), clientID: "1", secret: "test") }
        try await Task.sleep(for: .milliseconds(50))
        login.cancel()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
    }

    // Emulate the browser redirect over loopback. Never launch a browser,
    // access Keychain or contact Strava.
    @MainActor
    func testLocalCallbackTokenRotationAndLogout() async throws {
        let store = FakeLoginStore()
        let rider = UUID()
        var forms: [String] = []
        var browser: Task<Void, Never>?
        let login = StravaLogin(store: store, open: { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func field(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
            XCTAssertEqual(url.host, "www.strava.com")
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(field("scope"), "activity:write")
            XCTAssertNil(field("client_secret"))
            guard let state = field("state"), state.count == 64,
                  let redirect = field("redirect_uri"), let local = URL(string: redirect),
                  local.host == "127.0.0.1", local.port != nil else { return false }
            browser = Task {
                let session = URLSession(configuration: .ephemeral)
                defer { session.invalidateAndCancel() }
                do {
                    for (challenge, expected) in [("invalid", 400), (state, 200)] {
                        let request = local.appending(queryItems: [
                            .init(name: "state", value: challenge), .init(name: "code", value: "test-code"),
                            .init(name: "scope", value: "activity:write")])
                        let (body, response) = try await session.data(from: request)
                        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, expected)
                        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("test-code"))
                    }
                } catch { XCTFail("Local callback failed: \(error)") }
            }
            return true
        }, send: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://www.strava.com/oauth/token")
            XCTAssertEqual(request.httpMethod, "POST")
            forms.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
            let n = forms.count
            let response: [String: Any] = ["access_token": "a\(n)", "refresh_token": "r\(n)",
                                           "expires_at": Date().timeIntervalSince1970 + 7200]
            return try JSONSerialization.data(withJSONObject: response)
        })
        let deadline = Task {
            try await Task.sleep(for: .seconds(5))
            login.cancel()
        }
        defer { deadline.cancel() }
        try await login.connect(rider: rider, clientID: "123", secret: "test+&=")
        await browser?.value
        XCTAssertTrue(login.connected(rider: rider))
        XCTAssertFalse(login.connected(rider: UUID()))
        let token = try await login.token(rider: rider)
        XCTAssertEqual(token, "a1")
        let updated = try await login.token(rider: rider, refresh: true)
        XCTAssertEqual(updated, "a2")
        _ = try await login.token(rider: rider, refresh: true)
        XCTAssertEqual(forms.count, 3)
        XCTAssertTrue(forms[0].contains("code=test-code"))
        XCTAssertTrue(forms[0].contains("client_secret=test%2B%26%3D"))
        XCTAssertTrue(forms[1].contains("refresh_token=r1"))
        XCTAssertTrue(forms[2].contains("refresh_token=r2"))
        try login.forget(rider: rider)
        XCTAssertFalse(login.connected(rider: rider))
    }
}

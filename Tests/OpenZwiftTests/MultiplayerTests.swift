import Foundation
import XCTest
@testable import OpenZwift

private final class StubLobby: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let json: String
        switch request.url?.path {
        case "/v1/login", "/v1/register":
            json = #"{"token":"test","name":"Sprinter","id":"abc","guest":false}"#
        case "/v1/me":
            json = #"{"name":"Sprinter","meters":21370,"ascent":412,"seconds":3240,"rides":3,"wins":1,"distanceRank":2,"sprintRank":3}"#
        case "/v1/leaders":
            json = #"{"distance":[{"name":"Sprinter","value":21370}],"sprint":[]}"#
        default: json = "{}"
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class MultiplayerTests: XCTestCase {
    func testAddressPolicyAndAuthentication() throws {
        for address in ["http://example.org", "http://100.128.0.1", "http://100.064.1.1",
                        "https://user:pw@example.org", "https://host:0", "http://127.0.0.1@host",
                        "https://host/path", "https://host/?key=value", "http://localhost.evil"] {
            XCTAssertNil(OnlineServer(address), address)
        }
        let server = try XCTUnwrap(OnlineServer("https://example.org/"))
        let socket = server.request("/v1/ride", token: "test", query: [.init(name: "world", value: "fjord")], socket: true)
        XCTAssertEqual(socket.url?.absoluteString, "wss://example.org/v1/ride?world=fjord")
        XCTAssertEqual(socket.value(forHTTPHeaderField: "Authorization"), "Bearer test")
        XCTAssertNotNil(OnlineServer(OnlineServer.suggested))
        let guest = try OnlineAccess.guest.request(to: server, username: "ignore", password: "ignore", name: "ignore")
        XCTAssertEqual(guest.httpBody, Data("{}".utf8))
        XCTAssertThrowsError(try OnlineAccess.register.request(to: server, email: "r@example.com", username: "u", password: "a long enough!"))
        XCTAssertThrowsError(try OnlineAccess.login.request(to: server, email: "rider@example.com", password: "short"))
    }

    @MainActor
    func testSessionAndProfileIsolation() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubLobby.self]
        let client = Multiplayer(session: URLSession(configuration: config))
        XCTAssertFalse(client.enabled)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        client.start(ride: ride)
        XCTAssertFalse(client.riding)
        client.address = "https://example.invalid"
        await client.join(.login, email: "rider@example.com", password: "pass-for-test")
        XCTAssertTrue(client.enabled)
        XCTAssertEqual(client.identity?.name, "Sprinter")
        client.participate = false
        client.start(ride: ride)
        XCTAssertFalse(client.enabled)
        XCTAssertFalse(client.riding)
        XCTAssertNotNil(client.identity)
        client.participate = true
        client.banded = true
        client.room = "unusable room"
        XCTAssertFalse(client.enabled)
        client.room = "ride123"
        XCTAssertTrue(client.enabled)
        XCTAssertEqual(client.roomLabel, "RIDE123")
        await client.refresh(world: .azure)
        XCTAssertEqual(client.stats?.distanceRank, 2)
        XCTAssertEqual(client.leaders?.distance?.first?.value, 21370)
        client.reset()
        XCTAssertFalse(client.enabled)
        XCTAssertNil(client.identity)
        XCTAssertNil(client.stats)
        XCTAssertNil(client.leaders)
        XCTAssertFalse(client.banded)
        XCTAssertTrue(client.room.isEmpty)
        XCTAssertEqual(client.pace, 0)
    }

    func testGameplayOnlyAndPause() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.heart = 155
        ride.watts = 214
        ride.speed = 8.5
        ride.rpm = 87
        let tick = OnlineTick(ride: ride, paused: false)
        let data = try JSONEncoder().encode(tick)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["type", "distance", "speed", "soloSpeed", "watts", "rpm", "ascent", "bike", "color", "paused"])
        XCTAssertEqual(tick.rpm, 87)
        XCTAssertEqual(tick.soloSpeed, min(45, ride.unassistedSpeed))
        let paused = OnlineTick(ride: ride, paused: true)
        XCTAssertEqual(paused.watts, 0)
        XCTAssertEqual(paused.speed, 0)
        XCTAssertEqual(paused.soloSpeed, 0)
        XCTAssertEqual(paused.rpm, 0)
    }

    func testFTPTestsNeverRequestGroupSpeed() throws {
        let server = try XCTUnwrap(OnlineServer("https://example.org"))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        for mode in [Mode.free, .workout, .ramp, .twenty] {
            ride.mode = mode
            let request = server.rideRequest(ride, token: "test", room: "cyclists", banded: true)
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first(where: { $0.name == "band" })?.value, mode.isTest ? "0" : "1")
            XCTAssertEqual(items?.first(where: { $0.name == "room" })?.value, "CYCLISTS")
        }
    }

    func testSocketEventsAndLapSeam() throws {
        let raw = #"{"type":"state","count":2,"green":false,"pace":8.4,"leader":"Flyer","best":15.6,"last":17.4,"riders":[{"id":"a","name":"Flyer","distance":7999,"speed":7,"watts":200,"rpm":89,"bike":"brff","color":12345,"green":true,"demo":false}]}"#
        guard case .state(let state) = try OnlineEvent.decode(Data(raw.utf8)) else { return XCTFail() }
        let peer = try XCTUnwrap(state.riders?.first)
        XCTAssertTrue(peer.valid)
        XCTAssertEqual(peer.gap(from: 2, length: 8000), -3)
        XCTAssertThrowsError(try OnlineEvent.decode(Data(raw.replacingOccurrences(of: "8.4", with: "999999").utf8)))
        XCTAssertThrowsError(try OnlineEvent.decode(Data(#"{"type":"control","watts":999}"#.utf8)))
        guard case .cheer(let name, nil) = try OnlineEvent.decode(Data(#"{"type":"cheer","name":"Flyer"}"#.utf8))
        else { return XCTFail() }
        XCTAssertEqual(name, "Flyer")
    }

    /// Opt-in only. Use a disposable loopback test server, never a rider's server.
    private func localEndpoint() throws -> String {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL to exercise the wire protocol.")
        }
        return address
    }

    @MainActor
    func testLoopbackAccount() async throws {
        let endpoint = try localEndpoint()
        let username = "fixture_" + UUID().uuidString.prefix(8)
        let secret = UUID().uuidString
        let client = Multiplayer()
        defer { client.reset() }
        client.address = endpoint
        await client.join(.register, email: username + "@example.com", username: username, password: secret, name: "Test Cyclist")
        let id = try XCTUnwrap(client.identity?.id)
        XCTAssertEqual(client.identity?.name, "Test Cyclist")
        client.reset()
        client.address = endpoint
        await client.join(.login, email: username + "@example.com", password: secret)
        XCTAssertEqual(client.identity?.id, id)
        await client.refresh(world: .azure)
        XCTAssertEqual(client.stats?.rides, 0)
        XCTAssertEqual(client.stats?.name, "Test Cyclist")
    }

    @MainActor
    func testLoopbackRide() async throws {
        let address = try localEndpoint()
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        let room = String(UUID().uuidString.prefix(8))
        var ride = Ride(rider: Rider(), source: .demo, mode: .free)
        for client in [a, b] {
            client.address = address
            await client.join(.guest)
            XCTAssertTrue(client.identity?.guest == true, client.error ?? "Expected a guest session")
            guard client.enabled else { return }
            await client.refresh(world: .azure)
            XCTAssertNotNil(client.leaders)
            client.room = room
            client.banded = true
            client.start(ride: ride)
        }
        for _ in 0..<90 {
            ride.advance(seconds: 0.1, sample: SensorSample())
            ride.watts = 150
            ride.rpm = 85
            ride.speed = 7
            a.tick(ride: ride, paused: false)
            b.tick(ride: ride, paused: false)
            if let peer = a.riders.first, !b.riders.isEmpty, a.cheerMessage == nil { a.cheer(peer) }
            if b.cheerMessage != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(a.state?.count, 2)
        XCTAssertEqual(a.riders.first?.id, b.identity?.id)
        XCTAssertEqual(b.riders.first?.id, a.identity?.id)
        XCTAssertGreaterThan(a.pace, 0)
        XCTAssertNotNil(b.cheerMessage)
        a.finish()
        b.finish()
        XCTAssertFalse(a.riding)
        XCTAssertTrue(a.riders.isEmpty)
        XCTAssertEqual(a.pace, 0)
        try await Task.sleep(for: .milliseconds(300))
    }
}

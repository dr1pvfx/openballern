import Foundation
import os
import XCTest
@testable import OpenZwift

private final class ConnectionsFixture: URLProtocol {
    static let requests = OSAllocatedUnfairLock(initialState: [String]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(url.scheme, "https")
        XCTAssertNil(url.query)
        let path = url.path
        let method = request.httpMethod!
        if path.hasPrefix("/v1/connections") {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer session-token")
            Self.requests.withLock { $0.append(method + " " + path) }
        }
        let json: String
        var code = 200
        switch path {
        case "/v1/login": json = #"{"token":"session-token","name":"Fixture","id":"me","guest":false}"#
        case "/v1/guest": json = #"{"token":"guest-token","name":"Guest","id":"guest","guest":true}"#
        case "/v1/logout": json = #"{"ok":true}"#
        case "/v1/connections":
            XCTAssertEqual(url.host, "fixture.invalid")
            json = """
            {"providers":[{"id":"strava","name":"Strava","account":"987","available":true,"connected":true},
                          {"id":"intervals","name":"Intervals.icu","account":"","available":true,"connected":false}]}
            """
        case "/v1/connections/strava/uploads":
            verifyBody()
            if url.host == "offline.invalid" {
                code = 503
                json = #"{"error":"Service unavailable"}"#
            } else {
                code = 202
                json = #"{"status":"processing","uploadID":"9007199254740999"}"#
            }
        case "/v1/connections/strava/uploads/9007199254740999":
            XCTAssertEqual(method, "GET")
            if url.host == "failed.invalid" {
                code = 422
                json = #"{"error":"Processing failed"}"#
            } else {
                json = #"{"status":"complete","activityURL":"https://www.strava.com/activities/123"}"#
            }
        case "/v1/connections/intervals/uploads":
            json = #"{"status":"duplicate","activityURL":"https://intervals.icu/activities/i42"}"#
        default: XCTFail("Unexpected request"); json = "{}"
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func verifyBody() {
        XCTAssertEqual(request.httpMethod, "POST")
        let type = request.value(forHTTPHeaderField: "Content-Type") ?? ""
        let prefix = "multipart/form-data; boundary="
        XCTAssertTrue(type.hasPrefix(prefix))
        let boundary = String(type.dropFirst(prefix.count))
        var bytes = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let read = stream.read(&buffer, maxLength: 512)
                if read <= 0 { break }
                bytes.append(contentsOf: buffer.prefix(read))
            }
        }
        let body = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"account\"\r\n\r\n987\r\n"))
        XCTAssertTrue(body.contains("name=\"name\"\r\n\r\nKüste 🚲\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"ride.fit\""))
        XCTAssertTrue(body.hasSuffix("\r\n\r\nmap-free\r\n--\(boundary)--\r\n"))
        XCTAssertFalse(body.contains("private"))
        XCTAssertFalse(body.contains("session-token"))
    }
}

final class ConnectedUploadTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let destination = ConnectedUpload.Provider(id: "strava", name: "Strava", account: "987", available: true, connected: true)
    private let player = OnlineIdentity(token: "session-token", id: "me", name: "Fixture", guest: false)
    private var ride: RideSummary!
    private var session: URLSession!
    private var requests: [String] { ConnectionsFixture.requests.withLock { $0 } }

    private func fixtureSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConnectionsFixture.self]
        return URLSession(configuration: config)
    }

    override func setUpWithError() throws {
        ConnectionsFixture.requests.withLock { $0 = [] }
        session = fixtureSession()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let track = try RealTrack(name: "private GPX", coordinates: [
            .init(latitude: 50, longitude: 10, elevation: 25), .init(latitude: 50.003, longitude: 10, elevation: 28)
        ])
        var activity = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(track))
        activity.advance(seconds: 3.4, sample: SensorSample(watts: 185, rpm: 78, bpm: 123))
        ride = activity.summary
        XCTAssertEqual(ride.exportKind, .realLife)
        let files = client().files
        try Data("private GPS".utf8).write(to: files.url(for: ride, kind: .realLife))
        try Data("map-free".utf8).write(to: files.url(for: ride, kind: .virtual))
    }

    override func tearDownWithError() throws {
        session.invalidateAndCancel()
        try FileManager.default.removeItem(at: folder)
    }

    private func client(host: String = "fixture.invalid", user: OnlineIdentity? = nil) -> ConnectedUpload {
        ConnectedUpload(server: OnlineServer("https://" + host)!, session: session, identity: user ?? player,
                        files: ActivityFiles(directory: folder) { _ in XCTFail("Unexpected GPX lookup"); return nil })
    }

    @MainActor
    func testSharingLoginStaysOfflineAndUsesOriginalServer() async throws {
        // Multiplayer owns this session until its asynchronous logout completes.
        // Test teardown may invalidate the upload fixture session earlier.
        let online = Multiplayer(session: fixtureSession())
        XCTAssertNil(online.connectedUpload)
        online.address = "https://fixture.invalid"
        await online.join(.guest)
        XCTAssertNil(online.connectedUpload)
        online.reset()
        online.address = "https://fixture.invalid"
        await online.join(.login, email: "user@example.com", password: "example1", participateOnJoin: false)
        XCTAssertFalse(online.enabled)
        online.address = "https://edited.invalid"
        let client = try XCTUnwrap(online.connectedUpload)
        XCTAssertEqual(client.website.absoluteString, "https://fixture.invalid/connections")
        let apps = try await client.fetch()
        XCTAssertEqual(apps.map(\.connected), [true, false])
        XCTAssertEqual(requests, ["GET /v1/connections"])
        online.reset()
        XCTAssertNil(online.connectedUpload)
    }

    func testPendingCheckAndPersistenceAreScopedToBothAccounts() async throws {
        let pending = try await client().submit(ride, provider: destination, name: "Küste 🚲", check: false)
        XCTAssertEqual(pending.status, .processing)
        let other = ConnectedUpload.Provider(id: "strava", name: "Strava", account: "123", available: true, connected: true)
        XCTAssertNil(try client().receipt(for: ride, provider: other))
        XCTAssertNil(try client(host: "other.invalid").receipt(for: ride, provider: destination))
        let account = OnlineIdentity(token: "second", id: "second", name: "Fixture", guest: false)
        XCTAssertNil(try client(user: account).receipt(for: ride, provider: destination))
        let complete = try await client().submit(ride, provider: destination, name: "", check: true)
        XCTAssertEqual(complete.status, .complete)
        XCTAssertEqual(complete.link(for: destination)?.absoluteString, "https://www.strava.com/activities/123")
        _ = try await client().submit(ride, provider: destination, name: "Repeat", check: false)
        XCTAssertEqual(requests, ["POST /v1/connections/strava/uploads", "GET /v1/connections/strava/uploads/9007199254740999"])
        let intervals = ConnectedUpload.Provider(id: "intervals", name: "Intervals.icu", account: "i12", available: true, connected: true)
        let duplicate = try await client().submit(ride, provider: intervals, name: "Indoor", check: false)
        XCTAssertEqual(duplicate.status, .duplicate)
        XCTAssertEqual(duplicate.link(for: intervals)?.lastPathComponent, "i42")
    }

    func testNoReplayAfterFailureOrMissingStatus() async throws {
        do {
            _ = try await client(host: "offline.invalid").submit(ride, provider: destination, name: "Küste 🚲", check: false)
            XCTFail("Accepted failed POST")
        } catch OnlineError.message(let message) { XCTAssertEqual(message, "Service unavailable") }
        let failed = client(host: "failed.invalid")
        _ = try await failed.submit(ride, provider: destination, name: "Küste 🚲", check: false)
        for _ in 0..<2 {
            do {
                _ = try await failed.submit(ride, provider: destination, name: "", check: true)
                XCTFail("Expected failure")
            } catch OnlineError.message {}
        }
        XCTAssertNil(try failed.receipt(for: ride, provider: destination))
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests.filter { $0.hasPrefix("POST") }.count, 2)
    }

    func testUnsafeProviderPathsIDsAndLinks() {
        XCTAssertFalse(ConnectedUpload.Provider(id: "../logout", name: "Example", account: "abc", available: true, connected: true).valid)
        XCTAssertFalse(ConnectedUpload.Receipt(status: .processing, uploadID: "../logout", activityURL: nil).valid)
        XCTAssertFalse(ConnectedUpload.Receipt(status: .processing, uploadID: nil, activityURL: nil).valid)
        for url in ["https://www.strava.com.evil.invalid/activities/1", "https://www.strava.com/activities/3?x=5",
                    "https://www.strava.com/activities/../login", "file:///tmp/test", "https://intervals.icu/activities/i1"] {
            XCTAssertNil(ConnectedUpload.Receipt(status: .complete, uploadID: nil, activityURL: url).link(for: destination))
        }
        let gps = ConnectedUpload.Provider(id: "ridewithgps", name: "Ride with GPS", account: "12", available: true, connected: true)
        let receipt = ConnectedUpload.Receipt(status: .complete, uploadID: nil, activityURL: "https://ridewithgps.com/trips/123")
        XCTAssertEqual(receipt.link(for: gps)?.lastPathComponent, "123")
    }
}

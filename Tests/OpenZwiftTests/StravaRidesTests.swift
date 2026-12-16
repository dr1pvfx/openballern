import Foundation
import XCTest
@testable import OpenZwift

final class StravaRidesTests: XCTestCase {
    private func client() -> StravaRides {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RidesFixture.self]
        return StravaRides(session: URLSession(configuration: config))
    }

    func testBrowseAndImportOnlyChosenRide() async throws {
        let api = client()
        let first = try await api.list(page: 1, token: "fixture")
        XCTAssertEqual(first.rides.map(\.name), ["Morning loop"])
        XCTAssertTrue(first.hasMore)
        let track = try await api.track(XCTUnwrap(first.rides.first), token: "fixture")
        XCTAssertEqual(track.name, "Morning loop")
        XCTAssertEqual(track.elevationNote, "Strava elevation")
        XCTAssertEqual(track.length, 1112, accuracy: 3)
        XCTAssertEqual(track.ascent, 30, accuracy: 2)
        XCTAssertEqual(track.coordinate(at: 0).latitude, 50, accuracy: 0.00001)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RealTrackStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(track)
        XCTAssertEqual(store.load(id: track.id)?.samples, track.samples)
        let second = try await api.list(page: 2, token: "fixture")
        XCTAssertTrue(second.rides.isEmpty)
        XCTAssertTrue(second.hasMore)
        let last = try await api.list(page: 3, token: "fixture")
        XCTAssertFalse(last.hasMore)
    }

    func testMissingHeightsBadTracksAndProviderFailures() async throws {
        let api = client()
        let page = try await api.list(page: 4, token: "fixture")
        let flat = try await api.track(page.rides[0], token: "fixture")
        XCTAssertEqual(flat.ascent, 0)
        XCTAssertTrue(flat.elevationNote.contains("Flat"))
        let failures: [StravaRides.Failure] = [.missingGPS, .invalid, .access, .rateLimit, .unavailable]
        for (ride, expected) in zip(page.rides.dropFirst(), failures) {
            do {
                _ = try await api.track(ride, token: "fixture")
                XCTFail("Expected failure for \(ride.id)")
            } catch let error as StravaRides.Failure {
                XCTAssertEqual(error, expected)
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
        }
        do {
            _ = try await api.track(XCTUnwrap(page.rides.last), token: "fixture")
            XCTFail("Invalid coordinates accepted")
        } catch RealTrackError.coordinates {}
    }
}

private final class RidesFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.strava.com")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        func field(_ name: String) -> String? { query.first { $0.name == name }?.value }
        func respond(_ code: Int, _ body: String) {
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        if url.path == "/api/v3/athlete/activities" {
            XCTAssertEqual(field("per_page"), "50")
            func ride(_ id: Int, _ extra: String) -> String {
                #"{"id":\#(id),"name":"Morning loop","distance":1112,"start_date_local":"2026-03-16T08:00:00Z",\#(extra)}"#
            }
            let rows: [String]
            switch field("page") {
            case "1":
                rows = [ride(9007199254740999, #""sport_type":"GravelRide","map":{"summary_polyline":"line"}"#),
                        ride(2, #""type":"Run","start_latlng":[50,8]"#),
                        ride(3, #""type":"Ride","manual":true,"start_latlng":[50,8]"#),
                        ride(4, #""type":"Ride","trainer":true,"start_latlng":[50,8]"#)]
            case "2": rows = [ride(5, #""type":"Ride","start_latlng":[]"#)]
            case "3": rows = []
            default: rows = [10,11,12,401,429,503,13].map { ride($0, #""type":"Ride","start_latlng":[50,8]"#) }
            }
            return respond(200, "[" + rows.joined(separator: ",") + "]")
        }
        XCTAssertEqual(field("keys"), "latlng,altitude")
        XCTAssertEqual(field("key_by_type"), "true")
        let id = url.deletingLastPathComponent().lastPathComponent
        XCTAssertEqual(url.path, "/api/v3/activities/\(id)/streams")
        switch id {
        case "9007199254740999":
            respond(200, #"{"latlng":{"data":[[50,8],[50.01,8]]},"altitude":{"data":[20,50]}}"#)
        case "10": respond(200, #"{"latlng":{"data":[[50,8],[50.01,8]]}}"#)
        case "11": respond(200, "{}")
        case "12": respond(200, #"{"latlng":{"data":[[50,8],[50.01,8]]},"altitude":{"data":[2]}}"#)
        case "13": respond(200, #"{"latlng":{"data":[[50,8],[91,8]]}}"#)
        default: respond(Int(id) ?? 500, "private provider data")
        }
    }
}

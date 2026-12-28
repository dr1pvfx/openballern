import Foundation
import os
import XCTest
@testable import OpenZwift

final class StravaUploadTests: XCTestCase {
    private func transport(_ fixture: UploadFixture.Type = UploadFixture.self) -> StravaUpload {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [fixture]
        return StravaUpload(session: URLSession(configuration: config))
    }

    func testSubmitBinaryFITThenPollByUploadID() async throws {
        let api = transport()
        let queued = try await api.upload(fit: UploadFixture.file, name: "Küste 🚲", externalID: "oz-abc",
                                          accessToken: "fixture")
        XCTAssertEqual(queued, .init(uploadID: 9_007_199_254_740_999, activityID: nil,
                                     status: "Processing", error: nil))
        let done = try await api.check(uploadID: queued.uploadID, accessToken: "fixture")
        XCTAssertEqual(done, .init(uploadID: queued.uploadID, activityID: 9_007_199_254_741_015,
                                   status: "Ready", error: nil))
    }

    func testRealLifeUploadRequestsOnlyMeAndDisclosesSimulatedMap() async throws {
        let api = transport(RealLifeUploadFixture.self)
        let queued = try await api.upload(fit: UploadFixture.file, name: "Küste 🚲", externalID: "oz-abc",
                                          accessToken: "fixture", kind: .realLife)
        XCTAssertEqual(queued, .init(uploadID: 9_007_199_254_740_999, activityID: nil,
                                     status: "Processing", error: nil))
    }

    func testProcessingFailurePreservesUploadID() async throws {
        let result = try await transport().check(uploadID: 42, accessToken: "fixture")
        XCTAssertEqual(result, .init(uploadID: 42, activityID: nil, status: "Error", error: "Duplicate activity"))
    }

    func testHTTPFailuresAndMalformedResponses() async throws {
        let api = transport()
        let fixtures: [(Int64, StravaUpload.Failure)] = [
            (401, .unauthorized), (403, .rejected(status: 403)),
            (429, .rateLimited(retryAfter: 150)), (500, .unavailable(retryAfter: nil)),
            (503, .unavailable(retryAfter: 60)), (10, .rateLimited(retryAfter: 600)),
            (11, .rateLimited(retryAfter: 3600)), (12, .rateLimited(retryAfter: nil)),
            (20, .invalidResponse), (21, .invalidResponse), (22, .invalidResponse)
        ]
        for (id, expected) in fixtures {
            do {
                _ = try await api.check(uploadID: id, accessToken: "fixture")
                XCTFail("Expected failure for fixture \(id)")
            } catch let error as StravaUpload.Failure {
                XCTAssertEqual(error, expected, "Fixture \(id)")
            }
        }
    }

    func testFailedSubmissionIsNeverReplayed() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineFixture.self]
        let api = StravaUpload(session: URLSession(configuration: config))
        for kind: RideExportKind in [.virtual, .realLife] {
            OfflineFixture.attempts.withLock { $0 = 0 }
            do {
                _ = try await api.upload(fit: UploadFixture.file, name: "Ride", externalID: "oz",
                                         accessToken: "fixture", kind: kind)
                XCTFail("Expected temporary service failure")
            } catch let failure as StravaUpload.Failure {
                XCTAssertEqual(failure, .unavailable(retryAfter: 0))
            }
            XCTAssertEqual(OfflineFixture.attempts.withLock { $0 }, 1)
        }
    }

    func testInvalidAuthorizationIsRejectedLocally() async throws {
        for token in ["", "with spaces", "fixture\r\nX-Test: bad"] {
            do {
                _ = try await transport().check(uploadID: 999, accessToken: token)
                XCTFail("Invalid token was accepted")
            } catch let failure as StravaUpload.Failure {
                XCTAssertEqual(failure, .unauthorized)
            }
        }
    }
}

/// All requests on the fixture session terminate here, including unexpected ones.
private final class RealLifeUploadFixture: UploadFixture {
    override var realLife: Bool { true }
}

private class UploadFixture: URLProtocol {
    var realLife: Bool { false }
    static let file = Data([14, 0, 0x80, 0xff, 13, 10, 0, 1, 0x2e, 0x46, 0x49, 0x54])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.strava.com")
        XCTAssertNil(url.query)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        if request.httpMethod == "POST" {
            XCTAssertEqual(url.path, "/api/v3/uploads")
            verifyBody()
            respond(201, #"{"id":9007199254740999,"activity_id":null,"status":"Processing","error":null}"#)
            return
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(url.path, "/api/v3/uploads/" + url.lastPathComponent)
        XCTAssertNil(request.httpBody)
        switch url.lastPathComponent {
        case "9007199254740999":
            respond(200, #"{"id_str":"9007199254740999","activity_id":9007199254741015,"status":"Ready","error":""}"#)
        case "42":
            respond(200, #"{"id":42,"status":"Error","error":"Duplicate activity"}"#)
        case "401", "403", "500":
            respond(Int(url.lastPathComponent)!, "untrusted response")
        case "429":
            respond(429, "", ["Retry-After": "150"])
        case "503":
            respond(503, "", ["Date": "Mon, 02 Jan 2023 12:00:00 GMT", "Retry-After": "Mon, 02 Jan 2023 12:01:00 GMT"])
        case "10":
            respond(429, "", ["Date": "Mon, 02 Jan 2023 12:05:00 GMT",
                              "X-RateLimit-Limit": "200, 2000", "X-RateLimit-Usage": "201, 321"])
        case "11":
            respond(429, "", ["Date": "Mon, 02 Jan 2023 23:00:00 GMT",
                              "X-ReadRateLimit-Limit": "100,1000", "X-ReadRateLimit-Usage": "101,1001"])
        case "12": respond(429, "")
        case "20": respond(200, "<html>")
        case "21": respond(200, #"{"id":88,"status":"Wrong upload"}"#)
        case "22": respond(200, #"{"status":"Missing ID"}"#)
        default:
            XCTFail("Unexpected request")
            respond(400, "")
        }
    }

    private func verifyBody() {
        let type = request.value(forHTTPHeaderField: "Content-Type") ?? ""
        let prefix = "multipart/form-data; boundary="
        XCTAssertTrue(type.hasPrefix(prefix))
        let boundary = String(type.dropFirst(prefix.count))
        XCTAssertFalse(boundary.isEmpty)
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let read = stream.read(&buffer, maxLength: 512)
                if read <= 0 { break }
                body.append(contentsOf: buffer.prefix(read))
            }
        }
        var fields = [("data_type", "fit"), ("sport_type", "VirtualRide"), ("external_id", "oz-abc"), ("name", "Küste 🚲")]
        fields.append(("description", "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power."))
        let marker = Data("name=\"description\"".utf8)
        if let first = body.range(of: marker) { XCTAssertNil(body[first.upperBound...].range(of: marker)) }
        if realLife {
            fields.append(("visibility", "only_me"))
            XCTAssertNil(body.range(of: Data("name=\"trainer\"".utf8)))
        } else {
            fields.append(("trainer", "1"))
            XCTAssertNil(body.range(of: Data("name=\"visibility\"".utf8)))
        }
        for (field, value) in fields {
            let text = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n"
            XCTAssertNotNil(body.range(of: Data(text.utf8)), "Missing field \(field)")
        }
        let header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"ride.fit\"\r\n"
        let content = "Content-Type: application/octet-stream\r\n\r\n"
        let filePart = Data((header + content).utf8) + Self.file + Data("\r\n--\(boundary)--\r\n".utf8)
        XCTAssertEqual(body.suffix(filePart.count), filePart)
        XCTAssertNil(body.range(of: Data("fixture".utf8)))
    }

    private func respond(_ code: Int, _ body: String, _ headers: [String: String] = [:]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class OfflineFixture: URLProtocol {
    static let attempts = OSAllocatedUnfairLock(initialState: 0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.attempts.withLock { $0 += 1 }
        XCTAssertEqual(request.httpMethod, "POST")
        let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: "HTTP/1.1",
                                       headerFields: ["Retry-After": "0"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

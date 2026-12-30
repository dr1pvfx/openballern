#if os(macOS) && arch(arm64)
import CryptoKit
import os
import XCTest
@testable import OpenZwift

private final class VoiceDownloadFixture: URLProtocol {
    static let chunk = Data(repeating: 42, count: 1 << 20)
    static let payload = chunk + chunk + chunk + chunk
    static let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [VoiceDownloadFixture.self]
        configuration.timeoutIntervalForResource = 10
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let status = url.path == "/rejected" ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if url.path == "/stall" || url.path == "/oversize" {
            // Hold the response open. URLSession can coalesce a rapid burst into one final callback.
            client?.urlProtocol(self, didLoad: Self.chunk)
            return
        }
        for _ in 0..<4 { client?.urlProtocol(self, didLoad: Self.chunk) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class VoiceDownloadTests: XCTestCase {
    func testDownloadReportsVerificationAndStagesOnlyThePinnedFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let updates = OSAllocatedUnfairLock(initialState: [Double]())
        let file = try await VoiceDownload.stage(from: URL(string: "https://coach.invalid/model")!, in: directory,
                                                bytes: VoiceDownloadFixture.payload.count, digest: VoiceDownloadFixture.digest,
                                                configuration: VoiceDownloadFixture.configuration) { value in
            updates.withLock { $0.append(value) }
        }
        let values = updates.withLock { $0 }
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(values.filter { $0 == 1 }.count, 1)
        XCTAssertEqual(try Data(contentsOf: file), VoiceDownloadFixture.payload)
    }

    func testDownloadShowsProgressWithoutContentLengthAndCancelsBeforeEOF() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = expectation(description: "First chunk received")
        let task = Task {
            try await VoiceDownload.stage(from: URL(string: "https://coach.invalid/stall")!, in: directory,
                                         bytes: VoiceDownloadFixture.payload.count, digest: VoiceDownloadFixture.digest,
                                         configuration: VoiceDownloadFixture.configuration) { value in
                XCTAssertEqual(value, 0.25)
                started.fulfill()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled transfer staged a file")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testDownloadRejectsBadStatusOversizeAndWrongDigestWithoutLeavingFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = VoiceDownloadFixture.payload.count
        for path in ["rejected", "oversize", "corrupt"] {
            do {
                _ = try await VoiceDownload.stage(from: URL(string: "https://coach.invalid/\(path)")!, in: directory,
                                                 bytes: path == "oversize" ? VoiceDownloadFixture.chunk.count / 2 : bytes,
                                                 digest: path == "corrupt" ? "wrong" : VoiceDownloadFixture.digest,
                                                 configuration: VoiceDownloadFixture.configuration) { value in
                    XCTAssertTrue((0...1).contains(value))
                }
                XCTFail("Accepted \(path) download")
            } catch {
                if path == "rejected" { XCTAssertEqual((error as? URLError)?.code, .badServerResponse) }
                if path == "oversize" { XCTAssertEqual((error as? URLError)?.code, .cancelled) }
                if path == "corrupt" { XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile) }
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        }
    }

    func testPinChecksContentsAndLengthBeforeInstallation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        try Data("abc".utf8).write(to: file)
        try VoiceDownload.verify(file, size: 3, sha256: digest)
        XCTAssertThrowsError(try VoiceDownload.verify(file, size: 4, sha256: digest))
        try Data("abd".utf8).write(to: file)
        XCTAssertThrowsError(try VoiceDownload.verify(file, size: 3, sha256: digest))
    }
}
#endif

#if os(macOS) && arch(arm64)
import XCTest
@testable import OpenZwift

final class CoachModelTests: XCTestCase {
    func testPinChecksContentsAndLengthBeforeNativeLoad() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        try Data("abc".utf8).write(to: file)
        try CoachWeights.verify(file, size: 3, sha256: digest)
        XCTAssertThrowsError(try CoachWeights.verify(file))
        XCTAssertThrowsError(try CoachWeights.verify(file, size: 4, sha256: digest))
        try Data("abd".utf8).write(to: file)
        XCTAssertThrowsError(try CoachWeights.verify(file, size: 3, sha256: digest))
    }

    func testLocalModelWithExplicitWeights() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_COACH_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_COACH_GGUF to the optional pinned Qwen file")
        }
        let engine = CoachEngine(file: URL(fileURLWithPath: path))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 600, sample: .init(watts: 199, rpm: 87, bpm: 142))
        for rpm in [86, 51] {
            ride.advance(seconds: 31, sample: .init(watts: rpm == 86 ? 198 : 154, rpm: rpm, bpm: 149))
            let request = CoachRequest(ride: ride, feeling: nil, previous: nil, ask: true)
            let start = ProcessInfo.processInfo.systemUptime
            let index = try await engine.select(request)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            XCTAssertTrue(request.options.indices.contains(index))
            XCTAssertEqual(request.concern, rpm == 51)
            print("Synthetic \(rpm) rpm ride in \(seconds) s · \(request.options[index])")
        }
    }
}
#endif

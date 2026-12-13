import AppKit
import XCTest
@testable import OpenZwift

final class TrafficHornTests: XCTestCase {
    @MainActor
    func testNativeDecoderWithoutPlayback() async throws {
        let sound = try XCTUnwrap(NSSound(data: TrafficHorn.wave))
        XCTAssertEqual(sound.duration, 0.25, accuracy: 0.001)
        XCTAssertFalse(sound.isPlaying)
        XCTAssertFalse(sound.loops)
    }

    func testQuietEnvelopeAndTwinTones() {
        let wave = TrafficHorn.wave
        XCTAssertEqual(wave.count, 44 + 6000 * 2)
        let samples = wave.dropFirst(44).withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 2).map { offset in
                let pcm = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                return Double(Int16(littleEndian: pcm)) / Double(Int16.max)
            }
        }
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last, 0)
        XCTAssertLessThan(samples.map(abs).max() ?? 1, 0.22)
        func rms(_ slice: ArraySlice<Double>) -> Double {
            sqrt(slice.reduce(0) { $0 + $1 * $1 } / Double(slice.count))
        }
        let held = samples[600..<3300]
        XCTAssertTrue((0.045...0.085).contains(rms(held)))
        XCTAssertLessThan(rms(samples.prefix(96)), 0.007)
        XCTAssertLessThan(rms(samples.suffix(480)), 0.005)

        // Project the sustained portion onto both horn fundamentals.
        for hz in [410.0, 515.0] {
            var x = 0.0, y = 0.0
            for i in held.indices {
                let phase = Double(i) * hz * 2 * .pi / 24_000
                x += held[i] * cos(phase)
                y += held[i] * sin(phase)
            }
            XCTAssertGreaterThan(2 * hypot(x, y) / Double(held.count), 0.035)
        }
    }
}

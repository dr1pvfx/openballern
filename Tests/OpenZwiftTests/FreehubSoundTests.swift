import XCTest
@testable import OpenZwift

final class FreehubSoundTests: XCTestCase {
    func testOneSlowRevolutionHitsEachContactOnce() {
        let expected = ["Stock": 24, "Crownline 72": 72, "Tervik Star 36": 36,
                        "Echoforge 108": 108, "Nightglass Silent": 0, "Ironbark 40": 40]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: HubVoice.allCases.map { ($0.rawValue, $0.engagements) }), expected)
        let samplesPerTurn = 40000
        for hub in HubVoice.allCases {
            var sound = FreehubSound(sampleRate: 16000)
            var ticks = [Int]()
            for frame in 0..<(samplesPerTurn + 8) {
                let value = sound.sample(voice: hub, revolutionsPerSecond: 0.4)
                // Skip the remainder of each recorded contact.
                if abs(value) > 0.01 && frame - (ticks.last ?? -1000) > 300 {
                    ticks.append(frame)
                }
            }
            XCTAssertEqual(ticks.count, hub.engagements, hub.rawValue)
            for (index, frame) in ticks.enumerated() {
                let target = Double(index + 1) * Double(samplesPerTurn) / Double(hub.engagements)
                XCTAssertEqual(Double(frame), target, accuracy: 2, hub.rawValue)
            }
        }
    }

    func testPhaseThroughEngagementAndChangingSpeed() {
        var sound = FreehubSound(sampleRate: 48000)
        // Halfway to the first of 24 teeth, engage, then coast twice as fast.
        var preImpact: Float = 0
        for (samples, speed) in [(1000, 1.0), (2400, 0), (498, 2)] {
            for _ in 0..<samples {
                preImpact += abs(sound.sample(voice: .stock, revolutionsPerSecond: speed))
            }
        }
        XCTAssertEqual(preImpact, 0)
        let impact = (0..<8).map { _ in sound.sample(voice: .stock, revolutionsPerSecond: 2) }
        XCTAssertTrue(impact.contains { abs($0) > 0.01 })
        let ring = (0..<4000).map { _ in sound.sample(voice: .stock, revolutionsPerSecond: 0) }
        XCTAssertTrue(ring.prefix(120).contains { abs($0) > 0.01 })
        XCTAssertTrue(ring.suffix(1000).allSatisfy { $0 == 0 })
    }

    func testRecordedContactsVaryButKeepTheirPitchAsTheWheelSpeedsUp() {
        // At these speeds each contact has time to decay before the next.
        // Match whole waveforms to catch pitch-shifting an audio loop.
        func clicks(period: Int) -> [[Float]] {
            var sound = FreehubSound(sampleRate: 48000)
            let speed = 48000.0 / Double(period * HubVoice.stock.engagements)
            let samples = (0..<(period * 9)).map { _ in
                sound.sample(voice: .stock, revolutionsPerSecond: speed)
            }
            return (1...8).map { hit in
                let start = hit * period - 1
                return Array(samples[start..<(start + 800)])
            }
        }
        let slow = clicks(period: 2000)
        let fast = clicks(period: 1000)
        for (a, b) in zip(slow, fast) {
            XCTAssertTrue(zip(a, b).allSatisfy { abs($0 - $1) < 0.0001 })
            XCTAssertTrue(a.suffix(24).allSatisfy { $0 == 0 })
        }
        for (a, b) in zip(slow, slow.dropFirst()) {
            let difference = zip(a, b).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) }
            XCTAssertGreaterThan(difference, 1)
        }
    }

    func testCruisingLevelsAndDistinctTimbres() throws {
        for rate in [44100.0, 48000, 96000] {
            var brightness = [HubVoice: Double]()
            for hub in HubVoice.allCases {
                var sound = FreehubSound(sampleRate: rate)
                let frames = Int(rate / 2)
                var energy = 0.0, change = 0.0, previous = 0.0, peak = 0.0
                for _ in 0..<frames {
                    let value = Double(sound.sample(voice: hub, revolutionsPerSecond: 30 / 3.6 / 2.1))
                    peak = max(peak, abs(value))
                    energy += value * value
                    change += (value - previous) * (value - previous)
                    previous = value
                }
                if hub == .onyx {
                    XCTAssertEqual(energy, 0)
                    continue
                }
                XCTAssertLessThan(peak, 0.9)
                let rmsDB = 10 * log10(energy / Double(frames))
                XCTAssertTrue((-26 ... -19).contains(rmsDB), hub.rawValue)
                brightness[hub] = change / energy
            }
            // Normalized first-difference energy weighs high frequencies more.
            let king = try XCTUnwrap(brightness[.chrisKing])
            XCTAssertGreaterThan(try XCTUnwrap(brightness[.hope]), king)
            XCTAssertGreaterThan(king, try XCTUnwrap(brightness[.dtSwiss]))
            XCTAssertGreaterThan(try XCTUnwrap(brightness[.stock]), try XCTUnwrap(brightness[.philWood]))
        }
    }

    func testSilentSwitchAndExtremeInputs() {
        var sound = FreehubSound(sampleRate: 48000)
        for speed in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertEqual(sound.sample(voice: .hope, revolutionsPerSecond: speed), 0)
        }
        for frame in 0..<4800 {
            let value = sound.sample(voice: .hope, revolutionsPerSecond: Double(frame) / 100)
            if !value.isFinite || abs(value) >= 0.9 { return XCTFail("Out-of-range sample") }
        }
        let transition = (0..<4000).map { _ in sound.sample(voice: .onyx, revolutionsPerSecond: 5) }
        XCTAssertTrue(transition.suffix(1000).allSatisfy { $0 == 0 })
    }
}

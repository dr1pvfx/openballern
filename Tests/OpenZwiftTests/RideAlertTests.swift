import AppKit
import XCTest
@testable import OpenZwift

final class RideAlertTests: XCTestCase {
    func testSprintGateOnlyFiresOnEntry() {
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, routeOffset: 249)
        ride.speed = 10
        let before = RideCue.Before(ride)
        ride.advance(seconds: 0.2, sample: SensorSample())
        XCTAssertEqual(before.cue(after: ride), .sprint)
        let inside = RideCue.Before(ride)
        ride.shift(1)
        ride.advance(seconds: 1, sample: SensorSample())
        XCTAssertNil(inside.cue(after: ride))
        ride.invalidateInterruptedTest()
        ride.advance(seconds: 1, sample: SensorSample())
        XCTAssertNil(inside.cue(after: ride))
        ride.toggleFreeERG()
        let free = RideCue.Before(ride)
        ride.shift(1)
        XCTAssertNil(free.cue(after: ride))
    }

    func testWorkoutTargetsIgnoreSensorNoiseEqualBlocksAndFinish() {
        let workout = Workout(name: "Changes", blocks: [
            .init("Easy", 5, 50), .init("Hard", 5, 90), .init("Hold", 5, 90), .init("Easy", 5, 50)
        ])
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout, workout: workout)
        let start = RideCue.Before(ride)
        ride.advance(seconds: 2, sample: SensorSample(watts: 260))
        XCTAssertNil(start.cue(after: ride))
        ride.advance(seconds: 3, sample: SensorSample(watts: 40))
        XCTAssertEqual(start.cue(after: ride), .higher)
        let hard = RideCue.Before(ride)
        ride.advance(seconds: 5, sample: SensorSample(watts: 320))
        XCTAssertNil(hard.cue(after: ride))
        ride.skip()
        XCTAssertEqual(hard.cue(after: ride), .lower)
        let easy = RideCue.Before(ride)
        ride.shift(1)
        XCTAssertEqual(easy.cue(after: ride), .higher)
        ride.skip()
        XCTAssertTrue(ride.finished)
        XCTAssertNil(easy.cue(after: ride))
    }

    @MainActor func testMuteMigrationAndDesktopOptIn() throws {
        let suite = "openballern.RideAlertTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (enabled, master, level) in [(true, 0.0, 0.8), (false, 0.6, 0.8), (true, 0.6, 0.0)] {
            let legacy: [String: Any] = ["enabled": enabled, "master": master, "desktop": false,
                                         "hub": level, "drivetrain": level, "tyres": level, "wind": level]
            defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "audio.bikeMix")
            XCTAssertFalse(RideAlertSettings.load(defaults).audible)
        }
        let alerts = RideAlerts(defaults: defaults)
        alerts.settings.enabled = true
        XCTAssertTrue(alerts.settings.allows(desktopActive: false))
        XCTAssertFalse(alerts.settings.allows(desktopActive: true))
        alerts.settings.desktop = true
        XCTAssertTrue(RideAlertSettings.load(defaults).allows(desktopActive: true))
        alerts.settings.volume = 0
        XCTAssertFalse(RideAlertSettings.load(defaults).audible)
    }

    @MainActor func testShortDistinctChimesWithoutPlayback() throws {
        XCTAssertEqual(RideCue.higher.notes, RideCue.lower.notes.reversed())
        XCTAssertEqual(RideCue.sprint.notes.count, 3)
        XCTAssertEqual(Set(RideCue.allCases.map(\.wave)).count, 3)
        for cue in RideCue.allCases {
            let wave = cue.wave
            let sound = try XCTUnwrap(NSSound(data: wave))
            XCTAssertFalse(sound.loops)
            XCTAssertEqual(sound.duration, Double(cue.notes.count) * 0.12, accuracy: 0.001)
            let pcm = wave.dropFirst(44).withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 2).map {
                    Int(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self)))
                }
            }
            XCTAssertEqual(pcm.first, 0)
            XCTAssertEqual(pcm.last, 0)
            XCTAssertTrue((4000...6000).contains(pcm.map(abs).max() ?? 0))
        }
    }
}

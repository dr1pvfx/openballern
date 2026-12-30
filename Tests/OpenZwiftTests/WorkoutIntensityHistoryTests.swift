import Foundation
import XCTest
@testable import OpenZwift

final class WorkoutIntensityHistoryTests: XCTestCase {
    @MainActor
    func testCoachingLeavesClickAndKeyboardShiftsManual() async {
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 540, sample: .init(watts: 198, rpm: 86))
        game.showPreviewRide(ride)
        var hud = game.hudSettings.hud
        hud.bindings = ["key.2": .harder]
        XCTAssertTrue(game.hudSettings.saveHUD(hud))
        game.coach.enabled = true
        XCTAssertFalse(game.handleRideKey("1", shift: false, repeating: false))
        XCTAssertEqual(game.ride.bias, 0)
        game.devices.onShift?(-1)
        XCTAssertEqual(game.ride.bias, -5)
        XCTAssertTrue(game.handleRideKey("2", shift: false, repeating: false))
        XCTAssertEqual(game.ride.bias, 0)
        XCTAssertEqual(game.ride.intensityChanges.map(\.source), [.manual, .manual])
    }

    func testEarlierCoachChangesRemainReadable() throws {
        let data = Data(#"{"second":540,"step":2,"fromBias":0,"toBias":-5,"source":"coach"}"#.utf8)
        let change = try JSONDecoder().decode(WorkoutIntensityChange.self, from: data)
        XCTAssertEqual(change.source, .coach)
        XCTAssertEqual(change.toBias, -5)
    }

    func testManualChangesSurviveRecoveryAndExcludeFreeShiftsOrBounds() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 540, sample: .init(watts: 198, rpm: 86))
        ride.shift(-1)
        ride.advance(seconds: 31, sample: .init(watts: 188, rpm: 80))
        let change = try XCTUnwrap(ride.intensityChanges.last)
        XCTAssertEqual(change.source, .manual)
        XCTAssertEqual(change.step, 2)
        XCTAssertEqual(change.second, 540)
        XCTAssertEqual(change.fromBias, 0)
        XCTAssertEqual(change.toBias, -5)
        let data = try JSONEncoder().encode(ride.recoveryState)
        let state = try JSONDecoder().decode(RideRecovery.State.self, from: data)
        let journal = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()),
                                   state: state, points: ride.points, fixes: [], revision: 1)
        var resumed = try Ride(recovery: journal)
        XCTAssertEqual(resumed.intensityChanges, [change])
        var damaged = state
        damaged.intensityChanges = [
            .init(second: .min, step: 2, fromBias: 0, toBias: -5, source: .manual),
            .init(second: 540, step: 2, fromBias: .max, toBias: -5, source: .manual),
            .init(second: 550, step: 9, fromBias: 0, toBias: -5, source: .manual)
        ]
        let invalid = RideRecovery(id: UUID(), header: journal.header, state: damaged,
                                   points: ride.points, fixes: [], revision: 1)
        XCTAssertTrue(try Ride(recovery: invalid).intensityChanges.isEmpty)
        let summary = try JSONDecoder().decode(RideSummary.self, from: JSONEncoder().encode(resumed.summary))
        XCTAssertEqual(summary.intensityChanges, [change])
        for _ in 0..<10 { resumed.shift(-1) }
        XCTAssertEqual(resumed.intensityChanges.count, 6)
        for _ in 0..<40 { resumed.shift(1); resumed.shift(-1) }
        XCTAssertEqual(resumed.intensityChanges.count, 32)
        var free = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        free.shift(1)
        free.toggleFreeERG()
        free.shift(-1)
        XCTAssertTrue(free.intensityChanges.isEmpty)
        XCTAssertNil(free.summary.intensityChanges)
    }
}

import XCTest
@testable import OpenZwift

final class RideAvailabilityTests: XCTestCase {
    @MainActor
    func testTrainerOnlySetupRequiresTrainerAndRejectsDemo() async {
        let game = Game(previewOnly: true, previewDemo: false)
        XCTAssertFalse(game.allowsDemoRides)
        XCTAssertEqual(game.panel, .setup)
        XCTAssertEqual(game.source, .bluetooth)
        XCTAssertEqual(game.ride.source, .bluetooth)
        XCTAssertFalse(game.inputReady)
        XCTAssertFalse(game.canStart)

        game.start()
        XCTAssertTrue(game.preview)
        XCTAssertFalse(game.usesControl)
        game.advancePreview(seconds: 4)
        XCTAssertEqual(game.ride.elapsed, 0)

        game.open(.friends)
        game.close()
        XCTAssertEqual(game.panel, .setup)
        XCTAssertFalse(game.active)

        game.source = .demo
        XCTAssertFalse(game.inputReady)
        XCTAssertFalse(game.canStart)
        game.start()
        XCTAssertTrue(game.preview)
        XCTAssertFalse(game.usesControl)

        game.finish()
        XCTAssertNil(game.result)
    }

    @MainActor
    func testRecoveredRideRequiresTrainer() async throws {
        let game = Game(previewOnly: true, previewDemo: false)
        let ride = game.ride
        let entry = RideRecovery.Entry(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()),
                                       state: ride.recoveryState)

        game.resumeRecoveredRide(entry)

        XCTAssertEqual(game.panel, .devices)
        XCTAssertTrue(game.preview)
        XCTAssertFalse(game.usesControl)
    }

    @MainActor
    func testDemoCanStartWithoutTrainerWhenEnabled() async {
        let game = Game(previewOnly: true)
        XCTAssertTrue(game.allowsDemoRides)
        XCTAssertNil(game.panel)
        XCTAssertEqual(game.source, .demo)
        XCTAssertTrue(game.canStart)

        game.start()
        XCTAssertFalse(game.preview)
        XCTAssertEqual(game.ride.source, .demo)
        XCTAssertFalse(game.usesControl)
        game.advancePreview(seconds: 4)
        XCTAssertGreaterThan(game.ride.elapsed, 0)
    }
}

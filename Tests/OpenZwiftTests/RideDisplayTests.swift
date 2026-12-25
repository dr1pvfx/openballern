import XCTest
@testable import OpenZwift

final class RideDisplayTests: XCTestCase {
    @MainActor
    func testDisplayStaysAwakeOnlyWhileRiding() async throws {
        let game = Game(previewOnly: true)
        game.startClock()
        defer { game.shutdown() }
        XCTAssertNil(game.displayActivity)

        game.start()
        let activity = try XCTUnwrap(game.displayActivity)
        game.desktopActive = true
        XCTAssertTrue(game.displayActivity === activity)
        game.pause()
        XCTAssertNil(game.displayActivity)
        game.pause()
        XCTAssertNotNil(game.displayActivity)
        game.desktopActive = false
        game.open(.setup)
        XCTAssertNotNil(game.displayActivity)

        game.finish()
        XCTAssertNil(game.displayActivity)
        game.changeRide()
        XCTAssertNil(game.displayActivity)
    }

    @MainActor
    func testShutdownReleasesDisplayDuringRide() async {
        let game = Game(previewOnly: true)
        game.start()
        XCTAssertNil(game.displayActivity)
        game.startClock()
        XCTAssertNotNil(game.displayActivity)
        game.shutdown()
        XCTAssertNil(game.displayActivity)
    }
}

import XCTest
@testable import OpenZwift

final class AppUpdatesTests: XCTestCase {
    @MainActor
    func testRideCanStartAfterUpdateSessionEnds() {
        let game = Game(previewOnly: true)
        game.updateInProgress = { true }

        game.start()
        XCTAssertTrue(game.preview)
        XCTAssertEqual(game.feedback, "Finish or close the update first")

        game.updateInProgress = { false }
        game.start()
        XCTAssertFalse(game.preview)
    }
}

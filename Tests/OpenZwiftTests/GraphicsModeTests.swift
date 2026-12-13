import XCTest
@testable import OpenZwift

final class GraphicsModeTests: XCTestCase {
    private func track() throws -> RealTrack {
        try RealTrack(name: "South", coordinates: [
            .init(latitude: 53.57, longitude: 10, elevation: 8),
            .init(latitude: 53.55, longitude: 10, elevation: 5)
        ])
    }

    @MainActor
    func testRealIsOptInForMappedRidesAndDoesNotEnableOtherServices() throws {
        let game = Game(previewOnly: true)
        game.setGraphics(.real)
        XCTAssertEqual(game.graphicsMode, .game)
        let route = try track()
        game.chooseWorld(.real(route))
        game.setGraphics(.real)
        XCTAssertFalse(game.showsRealMap, "Setup hides the map")
        XCTAssertFalse(game.liveEarth)
        XCTAssertFalse(game.online.shareLocation)
        game.close()
        XCTAssertTrue(game.showsRealMap)
        game.desktopActive = true
        XCTAssertFalse(game.showsRealMap)
        game.desktopActive = false
        XCTAssertTrue(game.showsRealMap)
        XCTAssertEqual(Game(previewOnly: true, previewLibrary: game.library).graphicsMode, .game)
        game.chooseWorld(.real(try route.reversed()))
        XCTAssertEqual(game.graphicsMode, .game)
        game.setGraphics(.real)
        var friend = Rider(name: "Friend")
        friend.preferredWorld = game.world
        XCTAssertTrue(game.saveRider(friend))
        XCTAssertEqual(game.graphicsMode, .game)
        game.setGraphics(.real)
        game.chooseWorld(.azure)
        XCTAssertEqual(game.graphicsMode, .game)
    }

    @MainActor
    func testSwitchPreservesProgressGameCameraAndTrafficPreference() throws {
        let game = Game(previewOnly: true)
        game.chooseWorld(.real(try track()))
        game.setTraffic(true)
        game.camera = 2
        game.start()
        game.advancePreview(seconds: TrafficFlow.demoDelay + 1)
        XCTAssertNotNil(game.ride.traffic.pass)
        let distance = game.ride.distance
        let honks = game.ride.traffic.honks
        game.setGraphics(.real)
        XCTAssertEqual(game.ride.distance, distance)
        XCTAssertTrue(game.showsRealMap)
        XCTAssertNil(game.ride.traffic.pass)
        for angle in [RealMapAngle.panorama, .close, .north, .follow] {
            game.nextCamera()
            XCTAssertEqual(game.mapAngle, angle)
        }
        game.advancePreview(seconds: 30)
        XCTAssertEqual(game.ride.traffic.honks, honks)
        XCTAssertGreaterThan(game.ride.distance, distance)
        game.pause()
        let paused = game.ride.routeDistance
        game.setGraphics(.game)
        XCTAssertEqual(game.ride.routeDistance, paused)
        XCTAssertFalse(game.showsRealMap)
        XCTAssertTrue(game.paused)
        XCTAssertTrue(game.trafficEnabled)
        XCTAssertEqual(game.camera, 2)
        game.setGraphics(.real)
        game.finish()
        XCTAssertFalse(game.showsRealMap)
    }

    @MainActor
    func testRoamWaitsForMappedStreetBeforeRequestingImagery() {
        let game = Game(previewOnly: true)
        game.chooseRoam(RoamDraft.presets[0])
        game.setGraphics(.real)
        game.close()
        XCTAssertEqual(game.graphicsMode, .real)
        XCTAssertFalse(game.showsRealMap)
        XCTAssertTrue(game.liveEarth)
        game.setGraphics(.game)
        XCTAssertTrue(game.liveEarth)
    }
}

import XCTest
import MetalKit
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
        game.nextCamera()
        XCTAssertEqual(game.camera, 2, "Real keeps Chase and preserves the Game camera")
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
    func testChaseRendersMovingRiderOverTransparentMap() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let rect = CGRect(x: 0, y: 0, width: 480, height: 300)
        let scene = RideSceneView(frame: rect)
        let overlay = RideSceneView(frame: rect, mapSource: scene)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(try track()))
        overlay.world = ride.world
        var camera = RealMapCamera()
        overlay.mapYaw = try XCTUnwrap(camera.update(ride: ride, now: 1)?.riderYaw)
        func render(_ phase: Double) throws -> NSBitmapImageRep {
            overlay.update(distance: 10, speed: 5, cadence: 80, grade: 0, phase: phase)
            let data = try XCTUnwrap(overlay.snapshot().tiffRepresentation)
            return try XCTUnwrap(NSBitmapImageRep(data: data))
        }
        let first = try render(0)
        let second = try render(.pi)
        XCTAssertEqual(first.colorAt(x: 10, y: 10)?.alphaComponent, 0)
        XCTAssertEqual(first.colorAt(x: 470, y: 290)?.alphaComponent, 0)
        var solid = 0, changed = 0
        for y in stride(from: 60, to: 255, by: 2) {
            for x in stride(from: 190, to: 290, by: 2) {
                let alpha = first.colorAt(x: x, y: y)?.alphaComponent ?? 0
                let other = second.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha > 0.95 { solid += 1 }
                if abs(alpha - other) > 0.5 { changed += 1 }
            }
        }
        XCTAssertGreaterThan(solid, 200, "The rider and bike should fill the chase view")
        XCTAssertGreaterThan(changed, 10, "The legs should move even when the map stays still")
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

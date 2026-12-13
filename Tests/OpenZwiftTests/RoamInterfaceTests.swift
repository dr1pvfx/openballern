import XCTest
@testable import OpenZwift

final class RoamInterfaceTests: XCTestCase {
    func testCityStartsAndCustomCoordinates() {
        for preset in RoamDraft.presets {
            XCTAssertTrue(preset.valid)
            XCTAssertEqual(RoamDraft(preset).start, preset)
        }
        var draft = RoamDraft()
        draft.latitude = " 53,4 "
        draft.longitude = "−2.12"
        XCTAssertEqual(draft.start?.latitude, 53.4)
        XCTAssertEqual(draft.start?.longitude, -2.12)
        for text in ["NaN", "-Infinity", "85.1", "-86", "23.0.4", "2e1", "1 12", "", "±3", "0xff"] {
            draft.latitude = text
            XCTAssertNil(draft.start, text)
        }
        draft.latitude = "-85"
        draft.longitude = "180"
        XCTAssertNotNil(draft.start)
        draft.longitude = "180.00001"
        XCTAssertNil(draft.start)
    }

    func testGPXStartUsesFirstFixAndBearingWithoutRouteIdentity() throws {
        let line = try RealTrack(name: "Synthetic", coordinates: [
            GeoPoint(latitude: 0, longitude: 1, elevation: 3),
            GeoPoint(latitude: 0, longitude: 0.99, elevation: 3)
        ])
        let start = try XCTUnwrap(RoamDraft(route: line).start)
        XCTAssertEqual(start.bearing, 270, accuracy: 0.1)
        XCTAssertEqual(start.longitude, 1)
        XCTAssertFalse(start.name.contains(line.name))
        let track = try RealTrack(roam: start)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        XCTAssertEqual(ride.courseProgressLabel, "W  270°")
        XCTAssertFalse(ride.finished)
    }

    @MainActor
    func testCompassMatchesRiderHeadingAndWrapsAtNorth() async {
        XCTAssertEqual(RoamCompass.label(360), "N  000°")
        XCTAssertEqual(RoamCompass.label(-45), "NW  315°")
        XCTAssertEqual(RoamCompass.label(89.98), "E  090°")
        XCTAssertEqual(RoamCompass.label(.nan), "–")
    }
}

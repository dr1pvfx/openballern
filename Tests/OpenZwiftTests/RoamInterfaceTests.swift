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

    func testPastingAGPSPairWorksInEitherFieldAndKeepsHeading() {
        for field in [\RoamDraft.latitude, \RoamDraft.longitude] {
            for pair in [" 51.507, −0.125 ", "51.507,-0.125", "51,507; -0,125"] {
                var draft = RoamDraft()
                draft.bearing = 270
                draft.edit(pair, in: field)
                XCTAssertEqual(draft.start, RoamStart(name: "Custom start", latitude: 51.507,
                                                      longitude: -0.125, bearing: 270))
            }
        }
    }

    func testEditingIndividualCoordinatesAndRejectingBadPairs() {
        var draft = RoamDraft()
        draft.edit("53,4", in: \.latitude)
        draft.edit("-2.12", in: \.longitude)
        XCTAssertEqual(draft.start?.latitude, 53.4)
        XCTAssertEqual(draft.start?.longitude, -2.12)
        for text in ["2.0,13.4,0.2", "−85.01, 10", "50, -180.01", "∞, 0", "51.0, ", "text"] {
            draft = RoamDraft()
            draft.edit(text, in: \.latitude)
            XCTAssertNil(draft.start, text)
        }
    }

    func testCustomGPSStartHasAHeadingAndNoFinishLine() throws {
        var draft = RoamDraft()
        draft.edit("0, 1", in: \.latitude)
        draft.bearing = 270
        let start = try XCTUnwrap(draft.start)
        XCTAssertEqual(start.latitude, 0)
        XCTAssertEqual(start.longitude, 1)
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

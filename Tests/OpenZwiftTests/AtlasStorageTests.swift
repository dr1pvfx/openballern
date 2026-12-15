import Foundation
import XCTest
@testable import OpenZwift

final class AtlasStorageTests: XCTestCase {
    // Shared vector with test_atlas_storage.py. Covers grid and non-grid lanes.
    private let fixture = Data([65,84,71,50,11,0,0,0,91,5,44,2,44,3,44,6,44,7,93,128,32,128,128,1,
                                128,146,244,1,0,2,19,216,4,128,32,128,32,24,90,2,254,127,40,60])

    func testExactGeometryAndLegacyRead() throws {
        let plain = Data("[[0.25,1],[0.2,0],[1,-10,300],[0.5,0.5,1.2,4.5],[0.000122,0.999878,2,3]]".utf8)
        XCTAssertEqual(try AtlasGeometry.expand(fixture), plain)
        XCTAssertEqual(try AtlasGeometry.expand(plain), plain)
        let heights = Data([65,84,71,50,3,0,0,0,1,44,1,1,4])
        XCTAssertEqual(try AtlasGeometry.expand(heights), Data("-0.01,0.01".utf8))
    }

    func testBoundsTrailingBytesAndTruncation() {
        for size in 4..<fixture.count {
            XCTAssertThrowsError(try AtlasGeometry.expand(fixture.prefix(size)))
        }
        XCTAssertThrowsError(try AtlasGeometry.expand(fixture + Data([1])))
        XCTAssertThrowsError(try AtlasGeometry.expand(fixture,limit:50))
        XCTAssertThrowsError(try AtlasGeometry.expand(Data([65,84,71,50,1,0,0,0,5,1,0])))
        XCTAssertThrowsError(try AtlasGeometry.expand(Data([65,84,71,50,1,0,0,0,1,255,255,255,255,255,0])))
    }

    @MainActor
    func testTileContributionIsSeparateAndResets() {
        let online = Multiplayer()
        XCTAssertFalse(online.suggestMapImprovements)
        online.shareLocation = true
        online.suggestMapImprovements = true
        online.shareLocation = false
        XCTAssertFalse(online.suggestMapImprovements)
        online.suggestMapImprovements = true
        online.finish()
        XCTAssertFalse(online.suggestMapImprovements)
    }
}

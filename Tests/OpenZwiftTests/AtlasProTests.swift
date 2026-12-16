import Foundation
import XCTest
@testable import OpenZwift

final class AtlasProTests: XCTestCase {
    private let id = RealTileID(z:14,x:8192,y:8192)

    private func fixture(street: Int = 0, building: Int = 1, position: Double = 0.5) -> Data {
        let grid = Array(repeating:"10",count:4225).joined(separator:",")
        return Data("""
        {"version":1,"credits":["Survey fixture"],"look":[],
         "tile":{"x":8192,"y":8192,"style":"game","version":1,"credit":"Fixture","heights":[\(grid)],
           "objects":[{"kind":"road","points":[[0.4,0.5],[0.6,0.5]]},
                      {"kind":"building","height":5,"points":[[0.52,0.52],[0.53,0.52],[0.52,0.53]]}]},
         "trees":[],"lamps":[],"ways":[["residential",4.4,[[0.5,0.45],[0.5,0.55]]]],"solids":[],
         "pro":{"version":1,"streets":[{"index":\(street),"name":"Oak Lane","surface":"paved","bridge":true}],
           "points":[{"kind":"bench","xy":[\(position),0.51]}],
           "areas":[{"kind":"vineyard","path":[[0,0],[1,0],[1,1]]}],
           "roofs":[[\(building),0.52,0.52,1,7,2,12345]],
           "facades":[{"index":1,"material":"brick","paint":"#ddccbb"}]}}
        """.utf8)
    }

    func testSurveySurvivesBaseRoadReplacement() throws {
        let track = try RealTrack(name:"Fixture",coordinates:[
            GeoPoint(latitude:-0.011,longitude:0.011,elevation:10),
            GeoPoint(latitude:-0.009,longitude:0.011,elevation:10)])
        let atlas = try AtlasTile.decode(fixture(),for:id)
        let features = atlas.features(track:track,near:track.coordinate(at:0))
        let house = try XCTUnwrap(features.first { $0.layer == "building" })
        XCTAssertEqual(house.surveyRoof?.height,7)
        XCTAssertEqual(house.tags["atlasPaint"],"#ddccbb")
        XCTAssertTrue(features.contains { $0.tags["name"] == "Oak Lane" })
        XCTAssertTrue(features.contains { $0.category == "bench" })
        XCTAssertTrue(features.contains { $0.category == "vineyard" })
        let streets = features.filter { $0.layer == "transportation" }
        XCTAssertEqual(streets.count,1)
        XCTAssertEqual(streets.first?.tags["brunnel"],"bridge")
        XCTAssertEqual(streets.first?.tags["surface"],"paved")
    }

    func testRejectsBrokenReferencesAndCoordinates() {
        for invalid in [fixture(street:1),fixture(building:0),fixture(position:1.1)] {
            XCTAssertThrowsError(try AtlasTile.decode(invalid,for:id))
        }
    }
}

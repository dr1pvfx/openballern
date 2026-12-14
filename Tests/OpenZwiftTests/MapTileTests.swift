import Foundation
import XCTest
import simd
@testable import OpenZwift

final class MapTileTests: XCTestCase {
    private typealias JSON = [String:Any]

    private let outline = [[0.35,0.46],[0.35,0.5],[0.38,0.5],[0.38,0.46]]
    private var building: JSON {
        ["kind":"building","points":outline,"height":18.5,"color":"#3f6A87"]
    }

    private func fields() -> JSON {
        ["version":1,"style":"game","x":8646,"y":5295,"credit":"Test survey · CC0",
         "heights":[Double](repeating:22,count:4225),"objects":[building]]
    }

    private func decode(_ changes: JSON = [:]) throws -> MapTile {
        let input = fields().merging(changes) { _, rhs in rhs }
        return try MapTile.decode(JSONSerialization.data(withJSONObject:input))
    }

    func testTileValidationAndRoundTrip() throws {
        let tile = try decode()
        XCTAssertEqual(tile.id,RealTileID(z:14,x:8646,y:5295))
        XCTAssertEqual(tile.style,.normal)
        XCTAssertNil(tile.photo)
        let saved = try MapTile.decode(JSONEncoder().encode(tile))
        XCTAssertEqual(saved.objects.first?.points,tile.objects.first?.points)
        XCTAssertEqual(saved.credit,tile.credit)
        for changes: JSON in [
            ["version":2], ["style":"Real"], ["x":16384], ["y":-1], ["x":0.1],
            ["credit":""], ["credit":" Bad"], ["credit":"Wrong\nline"],
            ["credit":"a\u{202e}b"], ["credit":String(repeating:"ä",count:121)],
            ["heights":[1,2]], ["heights":Array(repeating:9201,count:4225)],
            ["photo":""], ["style":"realistic"], ["style":"realistic","photo":"AA=="],
            ["style":"realistic","photo":"https://example.com/image.jpg"],
            ["coordinates":[]], ["objects":NSNull()]
        ] {
            XCTAssertThrowsError(try decode(changes),changes.keys.joined())
        }
        XCTAssertThrowsError(try MapTile.decode(Data(repeating:32,count:2*1024*1024+1)))
    }

    func testRejectsUnusableGeometryAndOverBudgetTiles() throws {
        let points = (0...256).map { [Double($0)/256,0.0] }
        for item: JSON in [
            ["kind":"church","points":outline], ["kind":"tree","points":[]],
            ["kind":"tree","points":[[0,0],[1,1]]], ["kind":"tree","points":[[0,0,1]]],
            ["kind":"cycleway","points":[[0,0]]], ["kind":"road","points":[[0,0],[0,0]]],
            ["kind":"path","points":[[0,0],[1,1.1]]], ["kind":"path","points":points],
            ["kind":"park","points":[[0,0],[0.5,0.5],[1,1]]], ["kind":"water","points":outline+[outline[0]]],
            ["kind":"forest","points":outline,"color":"#123456"], ["kind":"farm","points":outline,"height":3],
            ["kind":"building","points":outline], ["kind":"building","points":outline,"height":1001],
            ["kind":"building","points":outline,"height":1,"color":"#AA+456"],
            ["kind":"grass","points":outline,"extra":42]
        ] {
            XCTAssertThrowsError(try decode(["objects":[item]]))
        }
        let tree: JSON = ["kind":"tree","points":[[0,0]]]
        XCTAssertThrowsError(try decode(["objects":Array(repeating:tree,count:4001)]))
        let road: JSON = ["kind":"road","points":Array(points.prefix(256))]
        XCTAssertThrowsError(try decode(["objects":Array(repeating:road,count:126)]))
    }

    func testProjectsVectorsIntoEachRoutesLocalFrame() throws {
        var items = [building]
        for kind in ["water","forest","grass","farm","park","road","cycleway","path","river"] {
            items.append(["kind":kind,"points":outline])
        }
        items.append(["kind":"tree","points":[[0,1]]])
        let tile = try decode(["objects":items])
        let track = try RealTrack(roam:RoamStart(name:"Test",latitude:53.55,longitude:9.993,bearing:0))
        let features = tile.features(track:track)
        XCTAssertEqual(features.map(\.layer),["building","water","landcover","landcover","landcover","park",
                                             "transportation","transportation","transportation","waterway","poi"])
        XCTAssertEqual(features.map(\.kind),[3,3,3,3,3,3,2,2,2,2,1])
        XCTAssertEqual(features.first?.tags["render_height"],"18.5")
        XCTAssertEqual(features.first?.tags["colour"],"#3f6A87")
        XCTAssertEqual(features[6].category,"minor")
        XCTAssertEqual(features[10].lo,tile.id.project(SceneryPoint(0,1),track:track))
        let ring = features[0].paths[0]
        let delta = ring[1]-ring[0], side = ring[2]-ring[1]
        XCTAssertLessThan(delta.x*side.y-delta.y*side.x,0)
    }

    func testOnlyMatchingGeographicCellsReceiveEnhancements() throws {
        let east = try decode(["x":0,"y":8192])
        let west = try decode(["x":16383,"y":8192,"heights":Array(repeating:32,count:4225)])
        let tiles = [east.id:east,west.id:west]
        func sample(_ lon: Double) -> Double? {
            MapTile.sample(GeoPoint(latitude:0,longitude:lon,elevation:-1),in:tiles)?.height
        }
        XCTAssertEqual(sample(-180),22)
        XCTAssertEqual(sample(180),22)
        XCTAssertEqual(sample(179.999),32)
        XCTAssertNil(sample(179))
        XCTAssertNil(sample(0))
    }

    func testElevationGridIncludesBothEdgesAndPhotoUsesCellCenters() throws {
        let heights = (0..<4225).map { Double($0 / 65) * 10 + Double($0 % 65) }
        var photo = Data(repeating:0,count:256*256*3)
        photo[0] = 100
        photo[4] = 50
        photo[photo.count-1] = 77
        let tile = try decode(["style":"realistic","heights":heights,"photo":photo.base64EncodedString()])
        XCTAssertEqual(tile.elevation(at:.zero),0)
        XCTAssertEqual(tile.elevation(at:SceneryPoint(0.5,0.5)/64),5.5)
        XCTAssertEqual(tile.elevation(at:SceneryPoint(1,1)),704)
        XCTAssertEqual(tile.photoColor(at:.zero),0x640000)
        XCTAssertEqual(tile.photoColor(at:SceneryPoint(1,0.5)/256),0x321900)
        XCTAssertEqual(tile.photoColor(at:SceneryPoint(1,1)),77)
    }

    func testEnhancedTerrainMergesAtCellBoundariesAndLeavesNeighboursAlone() throws {
        let west = try decode(["x":8192,"y":8192,"heights":(0..<4225).map { $0 % 65 }])
        let east = try decode(["x":8193,"y":8192,"heights":(0..<4225).map { 64 + $0 % 65 }])
        let prior = try decode(["x":8194,"y":8192])
        let live = RealSceneryMesh.terrainTiles([:],adding:[prior.id:prior])
        let merged = RealSceneryMesh.terrainTiles(live,adding:[west.id:west,east.id:east])
        let source = RealTerrainSource(tiles:merged)
        func height(_ x: Double) -> Double? {
            source.elevation(GeoPoint(latitude:-0.01,longitude:x*360/16384,elevation:0))
        }
        XCTAssertEqual(try XCTUnwrap(height(0.5)),32,accuracy:0.0001)
        XCTAssertEqual(try XCTUnwrap(height(1)),64,accuracy:0.0001)
        XCTAssertEqual(try XCTUnwrap(height(1.5)),96,accuracy:0.0001)
        XCTAssertEqual(try XCTUnwrap(height(2.5)),22,accuracy:0.0001)
        XCTAssertNil(height(3.5))
    }

    func testGameHighDrapesAerialColorOn3DGroundAndKeepsGPXProfile() throws {
        let game = try decode()
        var pixels = Data(count:256*256*3)
        for i in 0..<65536 {
            pixels[i*3] = i%256 < 128 ? 0x17 : 0x65
            pixels[i*3+1] = 0x45
            pixels[i*3+2] = 0x93
        }
        let realistic = try decode(["style":"realistic","photo":pixels.base64EncodedString()])
        let longitude = 360*(Double(game.x)+0.5)/16384-180
        let mercatorY = 1 - (Double(game.y)+0.5) / 8192
        let latitude = atan(sinh(Double.pi*mercatorY))*180 / .pi
        let track = try RealTrack(name:"GPX",coordinates:[
            GeoPoint(latitude:latitude,longitude:longitude,elevation:10),
            GeoPoint(latitude:latitude+0.002,longitude:longitude,elevation:10)
        ])
        func scene(_ tile: MapTile) throws -> RealScenerySnapshot {
            try XCTUnwrap(RealSceneryMesh.build(track:track,distance:0,features:tile.features(track:track),
                                                tiles:[:],mapped:true,partial:false,revision:1,
                                                enhancements:[tile.id:tile]))
        }
        let lowPoly = try scene(game)
        let photo = try scene(realistic)
        XCTAssertEqual(lowPoly.description,"AI · Game · Normal")
        XCTAssertEqual(photo.description,"AI · Game · High")
        XCTAssertEqual(lowPoly.buildingCount,1)
        XCTAssertEqual(photo.buildingCount,1)
        let ground = photo.context.vertices.prefix(photo.shadowStart)
        let buildings = photo.context.vertices.dropFirst(photo.shadowStart)
        XCTAssertTrue(buildings.contains { $0.rgb == 0x174593 && abs($0.y-40.5) < 0.01 })
        XCTAssertTrue(buildings.contains { $0.rgb & 0x00ffffff == 0x3f6a87 })
        XCTAssertTrue(ground.contains { $0.x < -90 && $0.rgb == 0x174593 && abs($0.y-22) < 0.01 })
        XCTAssertTrue(ground.contains { $0.x > 90 && $0.rgb == 0x654593 && abs($0.y-22) < 0.01 })
        XCTAssertFalse(lowPoly.context.vertices.contains { $0.rgb == 0x174593 || $0.rgb == 0x654593 })
        XCTAssertTrue(ground.contains { abs($0.x) < 1 && abs($0.z) < 5 && $0.y < 10 })
        XCTAssertEqual(try XCTUnwrap(photo.segment(0,track:track).0.vertices.first).y,10,accuracy:0.01)
    }
}

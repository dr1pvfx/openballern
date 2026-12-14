import Foundation
import XCTest
import simd
@testable import OpenZwift

final class SurveyDetailsTests: XCTestCase {
    private let id = RealTileID(z:14,x:8646,y:5295)
    private let tint: UInt32 = 0xff00c8
    private typealias P = SceneryPoint

    private func route() throws -> RealTrack {
        try RealTrack(name:"Survey",coordinates:[
            GeoPoint(latitude:53.55,longitude:9.993,elevation:10),
            GeoPoint(latitude:53.556,longitude:9.993,elevation:10)])
    }

    private func data(_ roofs: String = "",trees: String = "",credit: String = "Survey fixture") -> Data {
        Data("""
        {"version":1,"x":8646,"y":5295,"credit":"\(credit)","roofs":[\(roofs)],"trees":[\(trees)]}
        """.utf8)
    }

    func testInvalidMeasurementsDoNotReachMesh() throws {
        let roof = "[0,0.2,0.4,-1,0,0,-1]"
        let details = try SurveyDetails.decode(data(roof),for:id)
        XCTAssertEqual(details.roofs.first?.shape,.unknown)
        XCTAssertNil(details.roofs.first?.height)
        XCTAssertNil(details.roofs.first?.color)
        for malformed in [data("[0,1.1,0.4,1,3,2,1]"), data("[0,0.2,0.4,4,3,2,1]"),
                          data("[0,0.2,0.4,0,1001,0,-1]"),data("[0,0.2,0.4,0,9,-1,1]"),
                          data("[0,0.2,0.4,0,9,0,16777216]"),data(roof+","+roof),
                          data(trees:"[0,0,15,32.1]"),data(trees:"[-1,0,15,2]"),
                          data(trees:"[0,0,999,1]"),data(credit:"two\\nlines"),
                          data(credit:" "),Data(count:4_194_305)] {
            XCTAssertThrowsError(try SurveyDetails.decode(malformed,for:id))
        }
        XCTAssertThrowsError(try SurveyDetails.decode(data(),for:RealTileID(z:14,x:id.x+1,y:id.y)))
    }

    private func geometry(_ rings: [[P]],_ kind: Int) throws -> [WorldVertex] {
        let land = RealSceneryTerrain(track:try route(),distance:0,at:.zero,tiles:[:],areas:[])
        var item = RealMapFeature(layer:"building",kind:3,tags:["render_height":"6"],paths:rings)
        item.surveyRoof = try SurveyDetails.decode(data("[0,0.5,0.3,\(kind),20,4,\(tint)]"),for:id).roofs[0]
        var mesh = WorldMesh(), budget = 0
        XCTAssertTrue(RealSceneryMesh.extrude(item,near:100,rider:.zero,on:land,detail:&budget,into:&mesh))
        let top = Float(land.ground((item.lo+item.hi)*0.5)+20)
        let roof = mesh.vertices.filter { $0.rgb == tint }
        XCTAssertFalse(roof.isEmpty)
        XCTAssertTrue(roof.allSatisfy { $0.y <= top && $0.y >= top-4 && $0.normal.y > 0 })
        XCTAssertEqual(try XCTUnwrap(roof.map(\.y).max()),top,accuracy:0.001)
        return roof
    }

    private func area(_ v: [WorldVertex]) -> Float {
        var area: Float = 0
        for i in stride(from:0,to:v.count,by:3) {
            let a = SIMD2(v[i+1].x-v[i].x,v[i+1].z-v[i].z)
            let b = SIMD2(v[i+2].x-v[i].x,v[i+2].z-v[i].z)
            area += abs(a.x*b.y-a.y*b.x)*0.5
        }
        return area
    }

    func testRidgeShapeAndSurveyedHeight() throws {
        let rectangle: [P] = [[20,20],[20,32],[44,32],[44,20]]
        for kind in 0...3 {
            let v = try geometry([rectangle],kind)
            XCTAssertEqual(area(v),288,accuracy:0.01)
            let top = try XCTUnwrap(v.map(\.y).max())
            let ridge = v.filter { $0.y == top }
            let left = try XCTUnwrap(ridge.map(\.x).min())
            if kind == 0 { XCTAssertEqual(v.count,ridge.count) }
            else {
                XCTAssertEqual(try XCTUnwrap(v.map(\.y).min()),top-4,accuracy:0.001)
                XCTAssertTrue(ridge.allSatisfy { abs($0.z+26) < 0.001 })
                if kind == 1 { XCTAssertEqual(left,20) }
                if kind == 2 { XCTAssertGreaterThan(left,20); XCTAssertLessThan(left,32) }
                if kind == 3 { XCTAssertEqual(left,32) }
            }
        }
        let unknown = try geometry([rectangle],-1)
        XCTAssertEqual(area(unknown),288,accuracy:0.01)
    }

    func testPitchedRoofPreservesConcaveFootprintsAndCourtyard() throws {
        let ring: [P] = [[20,20],[20,32],[44,32],[44,25],[40,25],[40,20]]
        let yard: [P] = [[23,23],[27,23],[27,27],[23,27]]
        for kind in 1...3 {
            let v = try geometry([ring,yard],kind)
            XCTAssertEqual(area(v),288-20-16,accuracy:0.02)
        }
    }

    func testMeasuredCanopiesFillGapsAndRespectMappedTrunks() throws {
        let track = try route(), p = P(30,40)
        let fix = track.map.unproject(p,elevation:0)
        let uv = RealTileID.position(fix,zoom:14)-P(Double(id.x),Double(id.y))
        let survey = try SurveyDetails.decode(data(trees:"[\(uv.x),\(uv.y),20,8]"),for:id)
        let land = RealSceneryTerrain(track:track,distance:0,at:.zero,tiles:[:],areas:[])
        let details = RealSceneryDetails(rider:.zero,land:land)
        var trees = WorldMesh()
        details.vegetation([],surveys:[survey],into:&trees)
        XCTAssertEqual(try XCTUnwrap(trees.vertices.map(\.y).max()),land.point(p,20).y,accuracy:0.01)
        let point = RealMapFeature(layer:"poi",kind:1,tags:["class":"tree","height":"9"],paths:[[p+P(1,0)]])
        var mapped = WorldMesh(), both = WorldMesh()
        details.vegetation([point],into:&mapped)
        details.vegetation([point],surveys:[survey],into:&both)
        XCTAssertFalse(mapped.vertices.isEmpty)
        XCTAssertEqual(mapped.vertices.map(\.y),both.vertices.map(\.y))
    }

    func testBothGameStylesUseTheLocalSurveyWithoutSharingIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = MapLibrary(directory:root.appendingPathComponent("imports"),surveyDirectory:root)
        let resource = await library.bundled(id)
        let tile = try XCTUnwrap(resource)
        var entries = [String]()
        for (i,item) in tile.objects.enumerated() where item.kind == .building {
            let low = item.points.reduce(P(repeating:1),simd_min)
            let high = item.points.reduce(P.zero,simd_max)
            let mid = (low+high)*0.5
            entries.append("[\(i),\(mid.x),\(mid.y),2,17,3,\(tint)]")
        }
        let raw = data(entries.joined(separator:","))
        let file = root.appendingPathComponent("8646-5295.detail")
        try (raw as NSData).compressed(using:.zlib).write(to:file)
        let track = try route()
        let source = RealScenerySource(library:library)
        for style in MapStyle.allCases {
            let frame = await source.load(track:track,distance:0,revision:1,online:false,style:style)
            let scene = try XCTUnwrap(frame)
            XCTAssertTrue(scene.mapCredits.contains("Survey fixture"))
            XCTAssertTrue(scene.context.vertices.contains { $0.rgb == tint })
            let local = await library.local(id,style:style)
            XCTAssertNil(local)
        }
        let building = try XCTUnwrap(tile.objects.firstIndex { $0.kind == .building })
        var mapped = tile.features(track:track)
        let stale = try SurveyDetails.decode(data("[\(building),0,0,1,50,5,50]"),for:id)
        stale.apply(to:&mapped,from:tile)
        XCTAssertNil(mapped[building].surveyRoof)
        try Data([0,1]).write(to:file)
        let replaced = await library.survey(id)
        XCTAssertNotEqual(replaced?.credit,"Survey fixture")
    }
}

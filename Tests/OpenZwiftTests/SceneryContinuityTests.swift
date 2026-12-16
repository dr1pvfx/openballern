import XCTest
import simd
@testable import OpenZwift

final class SceneryContinuityTests: XCTestCase {
    private typealias P = SceneryPoint

    func testRoadsideGeometryAlreadyDetailedBeforeNextPage() throws {
        let track = try RealTrack(name:"Street", coordinates:[
            GeoPoint(latitude:52,longitude:10,elevation:10),
            GeoPoint(latitude:52.006,longitude:10,elevation:10)])
        let p = track.roadXY(at:165)
        let features = [
            RealMapFeature(layer:"poi",kind:1,tags:["class":"tree","leaf_type":"broadleaved"],
                           paths:[[p+P(12,0)]]),
            RealMapFeature(layer:"poi",kind:1,tags:["class":"bench"],paths:[[p-P(12,0)]]),
            RealMapFeature(layer:"building",kind:3,tags:["render_height":"10"],
                           paths:[[p+P(22,-6),p+P(22,6),p+P(34,6),p+P(34,-6)]])
        ]
        func roadside(at distance: Double) throws -> [WorldVertex] {
            let page = try XCTUnwrap(RealSceneryMesh.build(track:track,distance:distance,features:features,
                tiles:[:],mapped:true,partial:false,revision:1,mapSource:.downloaded))
            XCTAssertEqual(page.buildingCount,1)
            return Array(page.context.vertices.dropFirst(page.shadowStart))
        }
        let first = try roadside(at:0)
        let next = try roadside(at:136.2)
        XCTAssertTrue(first.contains { $0.rgb == 0x996043 }) // bench
        XCTAssertTrue(first.contains { $0.rgb == 0x664737 }) // near tree fork
        XCTAssertTrue(first.contains { $0.rgb >> 24 == 6 }) // facade glazing
        XCTAssertEqual(first.count,next.count)
        for (a,b) in zip(first,next) {
            XCTAssertEqual(a.rgb,b.rgb)
            XCTAssertEqual(a.x,b.x,accuracy:0.001)
            XCTAssertEqual(a.y,b.y,accuracy:0.001)
            XCTAssertEqual(a.z,b.z,accuracy:0.001)
        }
    }

    func testDetailFollowsBendsInBothDirectionsAndStopsAtFinish() throws {
        let course = try RealTrack(name:"Bend",coordinates:[
            GeoPoint(latitude:52,longitude:10,elevation:10),
            GeoPoint(latitude:52.0008,longitude:10,elevation:10),
            GeoPoint(latitude:52.0008,longitude:10.003,elevation:10)])
        for track in [course,try course.reversed()] {
            let focus = SceneryFocus(track:track,distance:0,center:.zero)
            XCTAssertLessThan(focus.squared(track.roadXY(at:165)),1)
            XCTAssertGreaterThan(focus.squared(track.roadXY(at:track.length)),68*68)
            let finish = SceneryFocus(track:track,distance:track.length,center:.zero)
            XCTAssertEqual(finish.squared(track.roadXY(at:track.length)),0)
            XCTAssertGreaterThan(finish.squared(track.roadXY(at:0)),100*100)
        }
    }

    func testDistantUnmeasuredPointsCannotCrowdOutNearbyTreeRow() throws {
        let track = try RealTrack(name:"Street", coordinates:[
            GeoPoint(latitude:52,longitude:10,elevation:10),
            GeoPoint(latitude:52.006,longitude:10,elevation:10)])
        let p = track.roadXY(at:150)
        var trees = [RealMapFeature]()
        for x in 100...149 {
            for y in 0...49 {
                let position = p+P(Double(x),Double(y))
                trees.append(RealMapFeature(layer:"poi",kind:1,tags:["class":"tree"],paths:[[position]]))
            }
        }
        let row = RealMapFeature(layer:"vegetation",kind:2,tags:["class":"tree_row"],
                                 paths:[[p+P(12,-5),p+P(12,5)]])
        let land = RealSceneryTerrain(track:track,distance:0,at:p,tiles:[:],areas:[])
        var mesh = WorldMesh()
        RealSceneryDetails(land:land).vegetation(trees+[row],into:&mesh)
        XCTAssertLessThanOrEqual(mesh.vertices.count,95_000)
        XCTAssertTrue(mesh.vertices.contains { $0.rgb == 0x785442 && abs($0.x - Float(p.x) - 12) < 1 })
    }

    func testRoamingUsesActualPosition() throws {
        let track = try RealTrack(roam:RoamStart(name:"Test",latitude:52,longitude:10,bearing:0))
        let rider = P(420,137)
        let focus = SceneryFocus(track:track,distance:0,center:rider)
        XCTAssertEqual(focus.squared(rider+P(0,150)),150*150)
        XCTAssertEqual(focus.nearest(.zero,P(10,10)).view,rider)
    }
}

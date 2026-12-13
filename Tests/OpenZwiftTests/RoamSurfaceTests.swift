import XCTest
import simd
import ImageIO
@testable import OpenZwift

final class RoamSurfaceTests: XCTestCase {
    typealias P = SIMD2<Double>

    private func anchor() throws -> RealTrack {
        try RealTrack(roam: RoamStart(name: "Hamburg", latitude: 53.55, longitude: 9.99, bearing: 0))
    }

    private func rect(_ x: Double,_ y: Double,_ w: Double,_ h: Double) -> [P] {
        [P(x,y), P(x,y+h), P(x+w,y+h), P(x+w,y)]
    }

    private func street(_ line: [P], bridge: Bool = false) -> RealMapFeature {
        var tags = ["class":"minor"]
        if bridge { tags["brunnel"] = "bridge" }
        return RealMapFeature(layer:"transportation",kind:2,tags:tags,paths:[line])
    }

    private func patch(_ track: RealTrack, features: [RealMapFeature], position: P = .zero) throws -> RealScenerySnapshot {
        let pose = RoamPose(xy: position, elevation: 0, bearing: 0, grade: 0, curvature: 0)
        return try XCTUnwrap(RealSceneryMesh.build(track: track,distance: 100_000,features: features,
                                                   tiles: [:],mapped: true,partial: true,revision: 1,roam: pose))
    }

    func testEastNorthHeadingAndGradeWithoutLaneOffset() {
        var pose = RoamPose(xy:P(25,70),elevation:22,bearing:0,grade:0,curvature:0)
        XCTAssertEqual(pose.roadPoint.p,V3(25,22,-70))
        XCTAssertEqual(pose.roadPoint.forward,-south)
        XCTAssertEqual(pose.roadPoint.right,east)
        pose.bearing = .pi / 2
        pose.grade = 7
        let r = pose.roadPoint
        XCTAssertEqual(r.forward.y / r.forward.x,0.07,accuracy:1e-6)
        XCTAssertEqual(dot(r.right,south),1,accuracy:1e-6)
        XCTAssertEqual(dot(r.right,r.forward),0,accuracy:1e-6)
        XCTAssertEqual(length(r.forward),1,accuracy:1e-6)
    }

    func testAnchorNeverCreatesARoadGateOrBuildingClearance() throws {
        let track = try anchor()
        let wall = RealMapFeature(layer:"building",kind:3,tags:["render_height":"9"],
                                  paths:[rect(-6,-6,12,12),rect(-2,-2,4,4).reversed()])
        let passage = RealMapFeature(layer:"building",kind:3,tags:["render_min_height":"4","render_height":"10"],
                                     paths:[rect(8,10,9,9)])
        let road = [P(12,-110), P(12,110)]
        let result = try patch(track,features:[wall,passage,street(road)])
        let land = try XCTUnwrap(result.roamSurface)
        XCTAssertEqual(result.buildingCount,2)
        XCTAssertEqual(result.mapRoads,[road])
        XCTAssertTrue(result.segment(0,track:track).0.vertices.isEmpty)
        XCTAssertTrue(RealScenerySnapshot.fallback(0,track:track).0.vertices.isEmpty)
        XCTAssertFalse(land.blocked(at:.zero))
        XCTAssertTrue(land.blocked(at:P(0,4)))
        XCTAssertFalse(land.blocked(at:P(12,12)))
        let nearest = try XCTUnwrap(land.nearestRoad(to:.zero,within:12))
        XCTAssertEqual(nearest.point.x,12,accuracy:1e-6)
        XCTAssertEqual(nearest.point.y,0,accuracy:1e-6)
        XCTAssertEqual(nearest.direction.y,1,accuracy:1e-6)
        XCTAssertNil(land.nearestRoad(to:.zero,within:11))
        XCTAssertEqual(try XCTUnwrap(land.height(at:.zero)),0,accuracy:1e-6)
        XCTAssertEqual(try XCTUnwrap(land.height(at:P(12,5))),0.12,accuracy:1e-6)
    }

    func testWaterAndWaterwaysRequireTheActualBridgeDeck() throws {
        let lake = RealMapFeature(layer:"water",kind:3,tags:[:],paths:[rect(-30,-20,60,40),rect(11,8,7,5).reversed()])
        let stream = RealMapFeature(layer:"waterway",kind:2,tags:["class":"river"],paths:[[P(-42,45),P(42,45)]])
        let bridge = street([P(0,-50),P(0,80)],bridge:true)
        let plain = street([P(-14,-50),P(-14,80)])
        let scene = try patch(try anchor(),features:[lake,stream,bridge,plain])
        let land = try XCTUnwrap(scene.roamSurface)
        // The shoreline should not snap to 6.5 m cells while the rider is
        // blocked at the actual bank.
        XCTAssertTrue(scene.context.vertices.contains {
            $0.rgb == RealSceneryTerrain.Cover.water.rgb && abs($0.x - 30) < 0.5
        })
        XCTAssertFalse(land.blocked(at:.zero))
        XCTAssertFalse(land.blocked(at:P(0,45)))
        XCTAssertTrue(land.blocked(at:P(3.1,0)))
        XCTAssertTrue(land.blocked(at:P(-14,0)))
        XCTAssertTrue(land.blocked(at:P(-14,45)))
        XCTAssertFalse(land.blocked(at:P(13,10)))
        XCTAssertEqual(try XCTUnwrap(land.height(at:.zero)),0.23,accuracy:1e-6)
        XCTAssertNil(land.nearestRoad(to:P(-14,0),within:2))
        XCTAssertEqual(try XCTUnwrap(land.nearestRoad(to:P(-14,0),within:16)).point.x,0,accuracy:1e-6)
    }

    func testMissingMapTileDoesNotBecomeAnOpenField() throws {
        let track = try RealTrack(roam: RoamStart(name: "Tile seam",latitude: 0,longitude: 0,bearing: 90))
        let southEast = RealTileID(z:14,x:8192,y:8192)
        let road = street([P(-40,-20),P(40,-20)])
        let result = try XCTUnwrap(RealSceneryMesh.build(track: track,distance:0,features:[road],tiles:[:],
                                                         mapped:true,partial:true,revision:1,coverage:[southEast]))
        let land = try XCTUnwrap(result.roamSurface)
        XCTAssertTrue(land.contains(P(10,-20)))
        XCTAssertFalse(land.contains(P(-10,-20)))
        XCTAssertTrue(land.blocked(at:P(-10,-20)))
        XCTAssertNil(land.height(at:P(-10,-20)))
        XCTAssertNil(land.nearestRoad(to:P(-10,-20),within:5))
    }

    func testRoadKeepsDEMSlopeAndHeightAsPatchMoves() throws {
        let track = try anchor()
        let key = try XCTUnwrap(RealTileID.nearby(track.coordinate(at:0),zoom:12,meters:20).first)
        // Simulate an eastward climb of one metre per Terrarium pixel.
        let image = try XCTUnwrap(CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:1024,
                                             space:CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try XCTUnwrap(image.data).assumingMemoryBound(to:UInt8.self)
        for i in 0..<65536 {
            pixels[4*i] = 128
            pixels[4*i+1] = UInt8(i%256)
            pixels[4*i+2] = 0
        }
        let png = NSMutableData()
        let out = try XCTUnwrap(CGImageDestinationCreateWithData(png,"public.png" as CFString,1,nil))
        CGImageDestinationAddImage(out,try XCTUnwrap(image.makeImage()),nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        let tile = try RealHeightTile(data:png as Data)
        let road = street([P(-180,0),P(320,0)])
        func load(_ x: Double) throws -> RoamSurface {
            let pose = RoamPose(xy:P(x,0),elevation:0,bearing:.pi/2,grade:0,curvature:0)
            let page = RealSceneryMesh.build(track:track,distance:0,features:[road],tiles:[key:tile],
                                             mapped:true,partial:false,revision:1,roam:pose)
            return try XCTUnwrap(page?.roamSurface)
        }
        let a = try load(0), b = try load(115)
        let low = try XCTUnwrap(a.height(at:P(-5,0)))
        let high = try XCTUnwrap(a.height(at:P(5,0)))
        XCTAssertGreaterThan(high - low,0.40)
        XCTAssertLessThan(high - low,0.48)
        XCTAssertEqual(try XCTUnwrap(b.height(at:P(5,0))),high,accuracy:0.0001)
        XCTAssertEqual(try XCTUnwrap(b.height(at:P(-5,0))),low,accuracy:0.0001)
    }

    func testRecenteringUsesPositionAndKeepsHeightsStable() throws {
        let track = try anchor()
        let road = street([P(-400,20),P(950,20)])
        let first = try XCTUnwrap(patch(track,features:[road]).roamSurface)
        let second = try XCTUnwrap(patch(track,features:[road],position:P(220,20)).roamSurface)
        for x in stride(from:105.0,through:240,by:5) {
            let at = P(x,20)
            XCTAssertTrue(first.contains(at))
            XCTAssertEqual(first.height(at:at),second.height(at:at))
        }
        let far = P(520,20)
        XCTAssertFalse(first.contains(far))
        XCTAssertNil(first.height(at:far))
        XCTAssertTrue(second.contains(far))
        XCTAssertFalse(second.contains(P(.nan,0)))
        XCTAssertNil(second.nearestRoad(to:.zero,within:.infinity))
        XCTAssertNil(second.nearestRoad(to:.zero,within:-1))
        XCTAssertNil(RealSceneryMesh.build(track:track,distance:0,features:[],tiles:[:],
                                           mapped:false,partial:true,revision:2))
        XCTAssertNil(RealSceneryMesh.build(track:track,distance:0,features:[],tiles:[:],
                                           mapped:true,partial:false,revision:3))
    }
}

import XCTest
import simd
import ImageIO
@testable import OpenZwift

final class RealSceneryTests: XCTestCase {
    private func route() throws -> RealTrack {
        try RealTrack(name:"Terrain test",coordinates:[
            GeoPoint(latitude:53.55,longitude:9.993,elevation:10),
            GeoPoint(latitude:53.556,longitude:9.993,elevation:10)])
    }

    private func ring(_ x: Double,_ y: Double,_ size: Double) -> [SceneryPoint] {
        [SceneryPoint(x,y),SceneryPoint(x,y+size),SceneryPoint(x+size,y+size),SceneryPoint(x+size,y)]
    }

    func testTileKeysWrapAndProject() throws {
        let track = try route(), p = track.coordinate(at:0)
        let keys = RealTileID.nearby(p,zoom:14,meters:495)
        let key = try XCTUnwrap(keys.first)
        XCTAssertEqual(key,RealTileID(z:14,x:8646,y:5295))
        let local = RealTileID.position(p,zoom:14)-SceneryPoint(Double(key.x),Double(key.y))
        XCTAssertLessThan(length(key.project(local,track:track)),0.0001)
        let dateLine = GeoPoint(latitude:0,longitude:180,elevation:0)
        let adjacent = RealTileID.nearby(dateLine,zoom:14,meters:495)
        XCTAssertEqual(adjacent.count,4)
        XCTAssertEqual(Set(adjacent.map(\.x)),[0,16383])
    }

    func testTerrariumHeightUsesAllThreeRGBChannels() throws {
        // Tiny generated fixture. North of the middle of the tile is high,
        // south of it is below sea level. No remote request is needed.
        let context = try XCTUnwrap(CGContext(data:nil,width:256,height:256,bitsPerComponent:8,
                                               bytesPerRow:1024,space:CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        for i in 0..<65536 {
            pixels[4*i] = i<32768 ? 128 : 127
            pixels[4*i+1] = i<32768 ? 12 : 253
            pixels[4*i+2] = 128
        }
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png,"public.png" as CFString,1,nil))
        CGImageDestinationAddImage(dest,try XCTUnwrap(context.makeImage()),nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let tile = try RealHeightTile(data:png as Data)
        XCTAssertEqual(tile.heights[0],12.5)
        XCTAssertEqual(tile.heights[65535],-2.5)
        let source = RealTerrainSource(tiles:[RealTileID(z:12,x:2048,y:2048):tile])
        let north = GeoPoint(latitude:-0.02,longitude:0.02,elevation:0)
        let south = GeoPoint(latitude:-0.06,longitude:0.02,elevation:0)
        XCTAssertEqual(source.elevation(north),12.5)
        XCTAssertEqual(source.elevation(south),-2.5)
        XCTAssertThrowsError(try RealHeightTile(data:Data([0,1,2])))
    }

    func testVectorMultipolygonAndMalformedInputs() throws {
        func field(_ key: UInt8,_ bytes: [UInt8]) -> [UInt8] { [key,UInt8(bytes.count)]+bytes }
        // Two separate 20x20 exteriors in one clockwise-in-tile-space path.
        let path: [UInt8] = [9,20,20,26,40,0,0,40,39,0,15,9,80,39,26,40,0,0,40,39,0,15]
        let feature: [UInt8] = field(18,[0,0])+[24,3]+field(34,path)
        var layer = field(10,Array("building".utf8))
        layer += field(18,feature)
        layer += field(26,Array("render_height".utf8))
        layer += field(34,[40,13])
        layer += [120,2]
        let key = RealTileID(z:14,x:8646,y:5295)
        let track = try route()
        let features = try RealVectorTile.decode(Data(field(26,layer)),tile:key,track:track)
        XCTAssertEqual(features.count,2)
        XCTAssertEqual(features.first?.tags["render_height"],"13")
        XCTAssertEqual(features.last?.paths.first?.count,4)
        for broken in [Data(),Data([26,200]),Data([26,1,255]),Data(repeating:255,count:12)] {
            XCTAssertThrowsError(try RealVectorTile.decode(broken,tile:key,track:track))
        }
    }

    func testRoofKeepsCourtyardOpen() {
        var mesh = WorldMesh()
        RealSceneryMesh.roof([ring(0,0,20),ring(5,5,10).reversed()],y:35,tint:0xffff00,into:&mesh)
        let v = mesh.vertices
        var area: Float = 0
        for i in stride(from:0,to:v.count,by:3) {
            let a = SIMD2(v[i+1].x-v[i].x,v[i+1].z-v[i].z)
            let b = SIMD2(v[i+2].x-v[i].x,v[i+2].z-v[i].z)
            area += abs(a.x*b.y-a.y*b.x)*0.5
        }
        XCTAssertEqual(area,300,accuracy:0.001)
        XCTAssertTrue(v.allSatisfy { $0.y == 35 && $0.normal.y > 0 })
    }

    func testSceneFitsGPXHeightAndUsesOnlyMappedFeatures() throws {
        let track = try route()
        let street = [SceneryPoint(-45,20),SceneryPoint(45,20)]
        let building = RealMapFeature(layer:"building",kind:3,tags:["render_height":"22"],paths:[ring(40,40,25)])
        let conflict = RealMapFeature(layer:"building",kind:3,tags:["render_height":"90"],paths:[ring(-6,33,12)])
        let features = [
            building,building,conflict,
            RealMapFeature(layer:"transportation",kind:2,tags:["class":"primary"],paths:[street]),
            RealMapFeature(layer:"place",kind:1,tags:["name":"Alster"],paths:[[SceneryPoint(7,15)]]),
            RealMapFeature(layer:"water",kind:3,tags:[:],paths:[ring(-58,30,30)]),
            RealMapFeature(layer:"landcover",kind:3,tags:["class":"wood"],paths:[ring(-85,75,45)])
        ]
        let scene = try XCTUnwrap(RealSceneryMesh.build(track:track,distance:0,features:features,tiles:[:],
                                                       mapped:true,partial:true,revision:83))
        XCTAssertEqual(scene.revision,83)
        XCTAssertEqual(scene.areaLabel,"Alster")
        XCTAssertEqual(scene.trackID,track.id)
        XCTAssertEqual(scene.buildingCount,1)
        XCTAssertEqual(scene.mapRoads,[street])
        XCTAssertGreaterThan(scene.shadowStart,0)
        let v = scene.context.vertices
        XCTAssertTrue(v.prefix(scene.shadowStart).contains { $0.rgb == RealSceneryTerrain.Cover.water.rgb })
        XCTAssertTrue(v.dropFirst(scene.shadowStart).contains { $0.rgb == 0x785442 })
        XCTAssertTrue(v.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.normal.w == 0 })
        let maxY = try XCTUnwrap(v.map(\.y).max())
        XCTAssertEqual(maxY,32,accuracy:0.08)
        let (online,start) = scene.segment(0,track:track)
        let (offline,_) = RealScenerySnapshot.fallback(0,track:track)
        XCTAssertEqual(online.vertices.count,start)
        XCTAssertLessThan(online.vertices.count,offline.vertices.count)
        XCTAssertTrue(offline.vertices.allSatisfy { $0.y <= 10.001 })
        XCTAssertEqual(try XCTUnwrap(online.vertices.first).y,10,accuracy:0.01)
        let before = RealScenerySnapshot.fallback(-1,track:track).0.vertices
        XCTAssertTrue(before.contains { abs($0.z)<0.001 && $0.y == 10 })
    }

    @MainActor func testOfflineControllerNeverNeedsNetwork() throws {
        let scenery = RealScenery()
        scenery.update(track:try route(),distance:0,online:false)
        XCTAssertNil(scenery.snapshot)
        XCTAssertEqual(scenery.status,"GPX only")
        scenery.stop()
    }
}

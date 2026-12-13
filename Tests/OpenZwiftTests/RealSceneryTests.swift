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

    func testEnvelopeColourGlazingAndFacadeBudget() throws {
        let track = try route()
        let land = RealSceneryTerrain(track:track,distance:0,at:.zero,tiles:[:],areas:[])
        let home = RealMapFeature(layer:"building",kind:3,tags:["render_height":"10","colour":"#B94338"],
                                  paths:[ring(18,18,14)])
        let base = land.ground((home.lo+home.hi)*0.5)
        var detailed = WorldMesh(), distant = WorldMesh()
        var budget = 118_000
        XCTAssertTrue(RealSceneryMesh.extrude(home,near:25,rider:.zero,on:land,detail:&budget,into:&detailed))
        let v = detailed.vertices
        XCTAssertGreaterThan(budget,0)
        XCTAssertLessThan(budget,118_000)
        XCTAssertTrue(v.contains { $0.rgb == 0xb94338 })
        XCTAssertTrue(v.contains { $0.rgb >> 24 == 6 })
        XCTAssertTrue(v.contains { $0.rgb >> 24 == 2 })
        XCTAssertTrue(v.contains { (80..<126).contains($0.normal.y) })
        XCTAssertEqual(try XCTUnwrap(v.map(\.y).max()),Float(base+10),accuracy:0.001)
        budget = 0
        XCTAssertTrue(RealSceneryMesh.extrude(home,near:25,rider:.zero,on:land,detail:&budget,into:&distant))
        XCTAssertLessThan(distant.vertices.count,v.count)
        XCTAssertTrue(distant.vertices.contains { $0.rgb == 0x04b94338 })
        XCTAssertEqual(budget,0)
    }

    func testStreetDecorationsUseTheRealWaysAndDoNotDuplicateMapRoads() throws {
        let track = try route()
        let road = [SceneryPoint(15,10),SceneryPoint(15,70)]
        let cycle = [SceneryPoint(28,0),SceneryPoint(28,70)]
        let bridge = [SceneryPoint(0,0),SceneryPoint(0,40)]
        let features = [
            RealMapFeature(layer:"transportation",kind:2,tags:["class":"minor"],paths:[road]),
            RealMapFeature(layer:"transportation_name",kind:2,tags:["class":"minor","name":"Alsterweg"],paths:[road]),
            RealMapFeature(layer:"transportation",kind:2,tags:["class":"path","subclass":"cycleway"],paths:[cycle]),
            RealMapFeature(layer:"transportation",kind:2,tags:["class":"path","brunnel":"bridge"],paths:[bridge]),
            RealMapFeature(layer:"poi",kind:1,tags:["subclass":"bus_stop"],paths:[[SceneryPoint(22,15)]])
        ]
        let scene = try XCTUnwrap(RealSceneryMesh.build(track:track,distance:0,features:features,tiles:[:],
                                                       mapped:true,partial:false,revision:0))
        XCTAssertEqual(scene.mapRoads.count,3)
        XCTAssertTrue(scene.context.vertices.prefix(scene.shadowStart).contains { $0.rgb == 0xb66553 })
        let objects = scene.context.vertices.dropFirst(scene.shadowStart)
        XCTAssertTrue(objects.contains { $0.rgb == 0xf4cb40 })
        XCTAssertTrue(objects.contains { $0.rgb == 0x194677 })
        XCTAssertTrue(objects.contains { $0.rgb == 0xfffaeb })
        XCTAssertTrue(objects.contains { $0.rgb == 0x7f9a99 })
        XCTAssertTrue(objects.allSatisfy { abs($0.x)>3.8 })
    }

    func testGroundCoverKeepsItsPositionWhenTerrainRecenters() throws {
        let track = try route()
        let garden = RealMapFeature(layer:"landcover",kind:3,tags:["class":"grass","subclass":"garden"],
                                    paths:[ring(20,30,40)])
        func vegetation(_ center: SceneryPoint, _ areas: [RealMapFeature]) -> [V3] {
            let land = RealSceneryTerrain(track:track,distance:0,at:center,tiles:[:],areas:areas)
            var mesh = WorldMesh()
            RealSceneryDetails(rider:.zero,land:land).vegetation(areas,into:&mesh)
            return mesh.vertices.map { V3($0.x,$0.y,$0.z) }
        }
        let plants = vegetation(.zero,[garden])
        XCTAssertFalse(plants.isEmpty)
        XCTAssertEqual(plants,vegetation(SceneryPoint(6.5,6.5),[garden]))
        XCTAssertTrue(vegetation(.zero,[]).isEmpty)
        let pitch = RealMapFeature(layer:"landuse",kind:3,tags:["class":"pitch"],paths:garden.paths)
        XCTAssertTrue(vegetation(.zero,[garden,pitch]).isEmpty)
    }

    func testFineGPXShorelineAndNarrowVergeSkipInteriorSeams() throws {
        let track = try route()
        let west = RealMapFeature(layer:"water",kind:3,tags:[:],paths:[ring(16,16,20)])
        let east = RealMapFeature(layer:"water",kind:3,tags:[:],paths:[ring(36,16,20)])
        let bed = RealMapFeature(layer:"landcover",kind:3,tags:["subclass":"flowerbed"],paths:[ring(13,19.5,2)])
        let land = RealSceneryTerrain(track:track,distance:0,at:.zero,tiles:[:],areas:[west,east,bed])
        XCTAssertEqual(land.material(SceneryPoint(14,20)),.flowers)
        XCTAssertEqual(land.material(SceneryPoint(15.4,20)),.open)
        XCTAssertEqual(land.material(SceneryPoint(16.7,20)),.water)
        var mesh = WorldMesh()
        RealSceneryDetails(rider:.zero,land:land).edges([west,east],into:&mesh)
        XCTAssertFalse(mesh.vertices.isEmpty)
        XCTAssertFalse(mesh.vertices.contains { abs($0.x-36)<1 && abs($0.z+26)<8 })
    }

    func testPavementStopsAtTheCrossingButContinuesOverItsOwnSegments() throws {
        let track = try route()
        let land = RealSceneryTerrain(track:track,distance:0,at:.zero,tiles:[:],areas:[])
        let points = [SceneryPoint(0,-3),SceneryPoint(0,3)]
        let feature = RealMapFeature(layer:"transportation",kind:2,tags:["class":"path"],paths:[points])
        let path = try XCTUnwrap(RealSceneryMesh.Way(feature))
        var street = RealSceneryDetails(rider:.zero,land:land)
        street.record(points[0],points[1],way:path,wayID:0,lamp:false)
        XCTAssertEqual(street.exposed(-east*2,east*2,ignoring:0),[0...1])
        XCTAssertEqual(street.exposed(-east*2,east*2,ignoring:1),[0...0.25,0.75...1])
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

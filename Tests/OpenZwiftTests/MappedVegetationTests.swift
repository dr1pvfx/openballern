import XCTest
import simd
@testable import OpenZwift

final class MappedVegetationTests: XCTestCase {
    private typealias P = SceneryPoint
    private let trunk: UInt32 = 0x785442

    private func area(_ type: String,_ x: Double,_ y: Double,_ w: Double, subtype: String? = nil) -> RealMapFeature {
        var tags = ["class":type]
        tags["subclass"] = subtype
        let ring = [P(x,y), P(x,y+w), P(x+w,y+w), P(x+w,y)]
        return RealMapFeature(layer:type == "water" ? "water" : "landuse",kind:3,tags:tags,paths:[ring])
    }

    private func tree(_ p: P,_ traits: [String:String] = [:]) -> RealMapFeature {
        RealMapFeature(layer:"poi",kind:1,tags:traits.merging(["class":"tree"]) { _, rhs in rhs },paths:[[p]])
    }

    private func line(_ type: String,_ points: [P]) -> RealMapFeature {
        RealMapFeature(layer:"vegetation",kind:2,tags:["class":type],paths:[points])
    }

    private func street(_ items: [RealMapFeature], center: P = .zero) throws -> RealSceneryDetails {
        let track = try RealTrack(name:"Field",coordinates:[
            GeoPoint(latitude:53.55,longitude:9.993,elevation:10),
            GeoPoint(latitude:53.556,longitude:9.993,elevation:10)])
        let land = RealSceneryTerrain(track:track,distance:0,at:center,tiles:[:],areas:items)
        return RealSceneryDetails(rider:.zero,land:land)
    }

    private func vertices(_ items: [RealMapFeature], center: P = .zero) throws -> [WorldVertex] {
        var m = WorldMesh()
        try street(items,center:center).vegetation(items,into:&m)
        return m.vertices
    }

    func testMeasuredDimensionsAndTypeWinOverDuplicates() throws {
        let p = P(30,40)
        let measured = tree(p,["height":"20 m","diameter_crown":"8","leaf_type":"needleleaved"])
        let fir = try vertices([tree(p),measured,measured])
        let broad = try vertices([tree(p,["height":"20","diameter_crown":"8","leaf_type":"broadleaved"])])
        XCTAssertEqual(fir.count,try vertices([measured]).count)
        XCTAssertLessThan(fir.count,broad.count)
        XCTAssertEqual(try XCTUnwrap(fir.map(\.x).max()),34,accuracy:0.01)
        let expected = try street([]).land.point(p,20).y
        XCTAssertEqual(try XCTUnwrap(fir.map(\.y).max()),expected,accuracy:0.01)
        XCTAssertEqual(try XCTUnwrap(broad.map(\.y).max()),expected,accuracy:0.01)
        let invalid = try vertices([tree(p,["height":"nan","diameter_crown":"1e9999"])])
        XCTAssertTrue(invalid.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        XCTAssertLessThan(try XCTUnwrap(invalid.map(\.y).max()),25)
    }

    func testExplicitRowsCarrySpacingThroughBendsAndRespectExclusions() throws {
        let row = line("tree_row",[P(20,0),P(30,0),P(30,20)])
        let v = try vertices([row])
        let trunks = v.filter { $0.rgb == trunk }
        for p in [P(23.75,0),P(30,1.25),P(30,8.75),P(30,16.25)] {
            XCTAssertTrue(trunks.contains { abs(Double($0.x)-p.x)<0.4 && abs(Double($0.z)+p.y)<0.4 })
        }
        let items = [area("water",15,-5,10),area("pitch",35,-5,10)]
        var scene = try street(items)
        let building = RealMapFeature(layer:"building",kind:3,tags:[:],paths:area("city",55,-5,10).paths)
        var occupied = RoamSurface(land:scene.land)
        occupied.addObstacle(building)
        scene.occupied = occupied
        for (x,type) in [(80.0,"minor"),(100.0,"river")] {
            let path = [P(x,-10),P(x,10)]
            let road = RealMapFeature(layer:type == "river" ? "waterway" : "transportation",
                                      kind:2,tags:["class":type],paths:[path])
            let way = try XCTUnwrap(RealSceneryMesh.Way(road))
            scene.record(path[0],path[1],way:way,wayID:1,lamp:false)
        }
        var mesh = WorldMesh()
        let blocked = stride(from:0.0,through:100,by:20).map { tree(P($0,0)) }
        scene.vegetation(blocked+[line("hedge",[P(80,-10),P(80,10)])],into:&mesh)
        XCTAssertTrue(mesh.vertices.isEmpty)
        let hedge = try vertices([line("hedge",[P(50,0),P(50,15)])])
        XCTAssertFalse(hedge.isEmpty)
        XCTAssertTrue(hedge.allSatisfy { $0.y < 12 && abs($0.x-50) < 1 })
    }

    func testCropRowsAndDistinctMeadowAndReedBeds() throws {
        let orchard = area("wood",20,0,40,subtype:"orchard")
        let vineyard = area("vineyard",20,0,40)
        let meadow = area("meadow",20,0,40)
        let marsh = area("grass",20,0,40,subtype:"marsh")
        let same = try vertices([orchard],center:P(6.5,6.5))
        let fruit = try vertices([orchard])
        XCTAssertEqual(fruit.map(\.x),same.map(\.x))
        XCTAssertEqual(fruit.map(\.z),same.map(\.z))
        XCTAssertTrue(fruit.contains { $0.rgb == trunk })
        XCTAssertTrue(fruit.filter { $0.rgb == trunk }.allSatisfy { abs(($0.x/6.5).truncatingRemainder(dividingBy:1)-0.5)<0.1 })
        let vines = try vertices([vineyard])
        XCTAssertTrue(vines.contains { $0.rgb == 0x658734 })
        XCTAssertLessThan(try XCTUnwrap(vines.map(\.y).max()),12)
        let field = try vertices([meadow]), reeds = try vertices([marsh])
        XCTAssertFalse(field.isEmpty)
        XCTAssertGreaterThan(try XCTUnwrap(reeds.map(\.y).max()),try XCTUnwrap(field.map(\.y).max()))
        XCTAssertTrue(try vertices([orchard,area("grass",20,0,40,subtype:"pitch")]).isEmpty)
    }

    func testDistantTreesUseLessGeometryAndDenseCoverageStaysWithinBudget() throws {
        let near = try vertices([tree(P(15,35))])
        let far = try vertices([tree(P(190,35))])
        XCTAssertGreaterThan(near.count,far.count)
        XCTAssertFalse(far.isEmpty)
        let hedge = line("hedge",[P(-2000,-10),P(2000,-10)])
        let v = try vertices([area("forest",-300,-300,600),hedge,tree(P(235,0),["height":"29"])])
        XCTAssertLessThanOrEqual(v.count,119_000)
        XCTAssertTrue(v.contains { abs($0.x-235)<1 && abs($0.y-39)<0.1 })
        XCTAssertTrue(v.allSatisfy { $0.normal.w == 0 && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    func testLiveTilesRetainHedgesAndTreeMeasurements() throws {
        func field(_ key: UInt8,_ bytes: [UInt8]) -> [UInt8] { [key,UInt8(bytes.count)]+bytes }
        func feature(_ name: String,_ tags: [(String,String)],_ shape: UInt8,_ path: [UInt8]) -> [UInt8] {
            var layer = field(10,Array(name.utf8)), pairs = [UInt8]()
            for (i,pair) in tags.enumerated() {
                layer += field(26,Array(pair.0.utf8))
                layer += field(34,field(10,Array(pair.1.utf8)))
                pairs += [UInt8(i),UInt8(i)]
            }
            layer += field(18,field(18,pairs)+[24,shape]+field(34,path))
            return field(26,layer)
        }
        var data = feature("poi",[("class","tree"),("leaf_type","needleleaved"),("height","13")],1,[9,20,20])
        data += feature("barrier",[("class","hedge")],2,[9,20,20,10,20,0])
        data += feature("landcover",[("subclass","tree_row")],2,[9,20,20,10,30,0])
        data += feature("poi",[("class","tree"),("indoor","true")],1,[9,20,20])
        let track = try street([]).land.track
        let decoded = try RealVectorTile.decode(Data(data),tile:RealTileID(z:14,x:8646,y:5295),track:track)
        XCTAssertEqual(decoded.map(\.layer),["poi","vegetation","vegetation"])
        XCTAssertEqual(decoded.map(\.category),["tree","hedge","tree_row"])
        XCTAssertEqual(decoded.first?.tags["height"],"13")
        XCTAssertEqual(decoded.first?.tags["leaf_type"],"needleleaved")
    }
}

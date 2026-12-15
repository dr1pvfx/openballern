import AppKit
import Metal
import XCTest
@testable import OpenZwift

final class AtlasTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let id = RealTileID(z:14,x:8192,y:8192)
    private var file: URL { directory.appendingPathComponent("8192/8192.atlas") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:directory.path) { try FileManager.default.removeItem(at:directory) }
    }

    private func fixture(tree: String = "[0.51,0.5,12,6]") -> Data {
        let grid = Array(repeating:"10",count:4225).joined(separator:",")
        return Data("""
        {"version":1,"credits":["Survey fixture"],"look":["mixed","concrete","plaster","brick"],
         "tile":{"x":8192,"y":8192,"style":"game","version":1,"credit":"Fixture","heights":[\(grid)],
           "objects":[{"kind":"road","points":[[0.4,0.5],[0.6,0.5]]},
                      {"kind":"building","height":5,"points":[[0.52,0.52],[0.53,0.52],[0.52,0.53]]}]},
         "trees":[\(tree)],"lamps":[[0.51,0.51]],"ways":[["residential",4.4,[[0.5,0.45],[0.5,0.55]]],["hedge",0.6,[[0.6,0.5],[0.6,0.6]]]],
         "solids":[[[[51000,51000,0],[51500,51000,0],[51500,51500,0]],
                  [[[[51000,51000,400],[51500,51000,400],[51500,51500,600]]]],
                  [[[[51000,51000,0],[51500,51000,0],[51500,51000,400],[51000,51000,400]]]],"#784138"]]}
        """.utf8)
    }

    func testInvalidCoordinatesAndWrongCellAreRejected() throws {
        XCTAssertThrowsError(try AtlasTile.decode(fixture(tree:"[0,2,4,6]"),for:id))
        XCTAssertThrowsError(try AtlasTile.decode(fixture(),for:RealTileID(z:14,x:8192,y:0)))
        XCTAssertThrowsError(try AtlasTile.decode(fixture(tree:"[0,0,9,-1]"),for:id))
    }

    func testOfflineAtlasPrecedenceGeometryAndPrivateStorage() async throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try (fixture() as NSData).compressed(using:.zlib).write(to:file)
        let track = try RealTrack(name:"Fixture",coordinates:[
            GeoPoint(latitude:-0.011,longitude:0.011,elevation:10),
            GeoPoint(latitude:-0.009,longitude:0.011,elevation:10)])
        let library = MapLibrary(directory:directory.appendingPathComponent("imports"),atlasDirectory:directory)
        let load = await library.atlas(id,style:.normal)
        let atlas = try XCTUnwrap(load?.1)
        let features = atlas.features(track:track,near:track.coordinate(at:0))
        let houses = features.filter { $0.layer == "building" }
        XCTAssertEqual(houses.count,1)
        XCTAssertEqual(houses.first?.atlas?.1.height,6)
        XCTAssertEqual(houses.first?.tags["atlasMaterial"],"brick")
        XCTAssertEqual(features.first(where:{ $0.isMappedTree })?.tags["height"],"12.0")
        XCTAssertEqual(features.compactMap(RealSceneryMesh.Way.init).map(\.width),[4.4])
        let high = await library.atlas(id,style:.high)
        XCTAssertNil(high)
        let region = MapRegion(track:track)
        let records = await library.records(in:region,style:.normal)
        XCTAssertTrue(records.isEmpty)
        let source = RealScenerySource(library:library,offline:OfflineMaps(directory:directory))
        let frame = await source.load(track:track,distance:0,revision:1,online:false)
        XCTAssertEqual(frame?.description,"Atlas · Game · Normal")
        XCTAssertTrue(frame?.mapCredits.contains("Survey fixture") == true)
        XCTAssertEqual(frame?.buildingCount,1)
        XCTAssertTrue(frame?.context.vertices.contains(where:{ $0.rgb == 0x784138 }) == true)
        let custom = directory.appendingPathComponent("custom.json")
        try JSONEncoder().encode(atlas.tile).write(to:custom)
        _ = try await library.install([custom],in:region,style:.normal)
        let manual = await source.load(track:track,distance:0,revision:2,online:false)
        XCTAssertEqual(manual?.description,"AI · Game · Normal")
        XCTAssertFalse(manual?.mapCredits.contains("Survey fixture") ?? true)
        try Data([0,1]).write(to:file)
        let corrupted = await library.atlas(id,style:.normal)
        XCTAssertNil(corrupted)
    }

    /// Opt in with an installed Atlas and a local GPX. Only write images to
    /// the specified private folder. No app profile or live provider is used.
    @MainActor
    func testPrivateRidePreview() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OPENBALLERN_ATLAS_GPX"], let out = env["OPENBALLERN_ATLAS_PREVIEWS"],
              MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires a local Atlas, GPX and Metal") }
        _ = NSApplication.shared
        let track = try await RealTrack.parse(Data(contentsOf:URL(fileURLWithPath:path)),name:"Atlas",online:false)
        let root = env["OPENBALLERN_ATLAS_DIRECTORY"].map { URL(fileURLWithPath:$0) }
            ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("OpenZwift/Atlas")
        let library = MapLibrary(directory:directory,atlasDirectory:root)
        var count = 0
        for path in try FileManager.default.subpathsOfDirectory(atPath:root.path) where path.hasSuffix(".atlas") {
            let ids = path.dropLast(6).split(separator:"/").compactMap { Int($0) }
            guard ids.count == 2 else { XCTFail("Unexpected tile path"); continue }
            let tile = RealTileID(z:14,x:ids[0],y:ids[1])
            let decoded = await library.atlas(tile,style:.normal)
            let atlas = try XCTUnwrap(decoded?.1)
            if atlas.ground != nil {
                let high = await library.atlas(tile,style:.high)
                XCTAssertEqual(high?.0.photo?.count,196608)
            }
            count += 1
        }
        print("Verified",count,"installed Atlas tiles")
        let source = RealScenerySource(library:library,offline:OfflineMaps(directory:directory))
        let view = RideSceneView(frame:NSRect(x:0,y:0,width:1280,height:720))
        view.world = .real(track)
        view.cameraMode = 1
        for i in 0...8 {
            let distance = track.length * Double(i)/8
            let frame = await source.load(track:track,distance:distance,revision:i,online:false)
            let scene = try XCTUnwrap(frame)
            XCTAssertTrue(scene.description.hasPrefix("Atlas"))
            XCTAssertFalse(scene.partial)
            XCTAssertFalse(scene.mapRoads.isEmpty)
        }
        for (i,style) in MapStyle.allCases.enumerated() {
            let distance = min(110,track.length/2)
            let frame = await source.load(track:track,distance:distance,revision:i,online:false,style:style)
            let scene = try XCTUnwrap(frame)
            XCTAssertTrue(scene.description.hasPrefix("Atlas"))
            XCTAssertFalse(scene.mapRoads.isEmpty)
            XCTAssertGreaterThan(scene.buildingCount,0)
            XCTAssertFalse(scene.context.plantings.isEmpty)
            view.scenery = scene
            view.update(distance:distance,speed:9,cadence:80,grade:track.grade(at:distance))
            for aerial in [false,true] {
                view.aerialPreview = aerial
                let tiff = try XCTUnwrap(view.snapshot().tiffRepresentation)
                let png = try XCTUnwrap(NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]))
                let name = style.rawValue + (aerial ? "-aerial" : "-road") + ".png"
                try png.write(to:URL(fileURLWithPath:out).appendingPathComponent(name))
            }
        }
    }
}

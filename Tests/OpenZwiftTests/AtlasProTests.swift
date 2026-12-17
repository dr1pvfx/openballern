import AppKit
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

    func testAutomaticProPhotoForStreamDownloadAndInstall() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("8192/8192.atlas")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let jpg = try XCTUnwrap(image.representation(using: .jpeg, properties: [:]))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture()) as? [String:Any])
        json["ground"] = jpg.base64EncodedString()
        let data = try JSONSerialization.data(withJSONObject: json)
        let atlas = try AtlasTile.decode(data, for: id)
        XCTAssertEqual(atlas.base(nil).style, .high)
        XCTAssertEqual(AtlasStream.Cell(atlas: atlas).base(nil).style, .high)
        XCTAssertEqual(atlas.base(.normal).style, .normal)
        try ((data as NSData).compressed(using: .zlib) as Data).write(to: file)
        let library = MapLibrary(directory: root, atlasDirectory: root)
        let automatic = await library.atlas(id, style: nil)
        XCTAssertEqual(automatic?.0.style, .high)
        XCTAssertNotNil(automatic?.1.pro)
        json["ground"] = "AQI="
        let damaged = try JSONSerialization.data(withJSONObject: json)
        try ((damaged as NSData).compressed(using: .zlib) as Data).write(to: file, options: .atomic)
        let fallback = await library.atlas(id, style: nil)
        XCTAssertEqual(fallback?.0.style, .normal)
        XCTAssertNotNil(fallback?.1.pro)
    }

    /// Optional local acceptance check for a complete PRO route. No service is required.
    func testPrivateProPreloadAndRide() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OPENBALLERN_PRO_GPX"] else { throw XCTSkip("Requires a local PRO route") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let track = try await RealTrack.parse(Data(contentsOf: URL(fileURLWithPath: path)), name: "PRO", online: false)
        let library = env["OPENBALLERN_ATLAS_DIRECTORY"].map {
            MapLibrary(directory: tmp, atlasDirectory: URL(fileURLWithPath: $0))
        } ?? MapLibrary.shared
        let store = OfflineMaps(directory: tmp, library: library, requestLimit: 0)
        try await store.prepare(track, server: .defaultMaps)
        let state = await store.status(for: track, server: .defaultMaps)
        XCTAssertTrue(state.complete)
        XCTAssertEqual(state.installedPro, state.total)
        XCTAssertEqual(state.bytes, 0)
        print("Verified offline preload of", state.installedPro, "PRO tiles")
        let source = RealScenerySource(library: library, offline: store)
        for step in 0...16 {
            let frame = await source.load(track: track, distance: track.length * Double(step)/16,
                                          revision: step, online: false)
            let scene = try XCTUnwrap(frame)
            XCTAssertFalse(scene.partial)
            XCTAssertEqual(scene.atlasLabel, "Atlas PRO")
            XCTAssertTrue(scene.description.contains("High") || scene.description.contains("Mixed"))
            XCTAssertFalse(scene.mapRoads.isEmpty)
        }
    }

    func testSurveyPaintFollowsSolidAndRejectsBadIndices() throws {
        let raw = String(decoding: fixture(), as: UTF8.self)
            .replacingOccurrences(of: #""solids":[]"#, with: """
            "solids":[[[[51000,51000,0],[51500,51000,0],[51500,51500,0]],
                  [[[[51000,51000,400],[51500,51000,400],[51500,51500,600]]]],
                  [[[[51000,51000,0],[51500,51000,0],[51500,51000,400],[51000,51000,400]]]],"#784138"]]
            """)
        func decode(_ index: Int) throws -> AtlasTile {
            let style = ##""solidFacades":[{"index":\##(index),"paint":"#ddccbb","material":"brick"}],"facades""##
            return try AtlasTile.decode(Data(raw.replacingOccurrences(of: #""facades""#, with: style).utf8), for: id)
        }
        let track = try RealTrack(name: "Fixture", coordinates: [
            GeoPoint(latitude: -0.011, longitude: 0.011, elevation: 10),
            GeoPoint(latitude: -0.009, longitude: 0.011, elevation: 10)])
        let houses = try decode(0).features(track: track, near: track.coordinate(at: 0)).filter { $0.layer == "building" }
        XCTAssertEqual(houses.count, 1)
        XCTAssertEqual(houses.first?.tags["colour"], "#784138")
        XCTAssertEqual(houses.first?.tags["atlasPaint"], "#ddccbb")
        XCTAssertEqual(houses.first?.tags["atlasMaterial"], "brick")
        XCTAssertThrowsError(try decode(1))
    }

    func testLargeSurveyBlockKeepsFaceAndBuildingLimits() throws {
        func decode(_ count: Int, face: Int = 3) throws {
            let ring = (0..<count).map { [$0, $0 % 2, 0] }
            let polygon = [Array(ring.prefix(face))]
            let solid: [Any] = [ring, [polygon], Array(repeating: polygon, count: count), NSNull()]
            let data = try JSONSerialization.data(withJSONObject: solid)
            _ = try JSONDecoder().decode(AtlasTile.Solid.self, from: data)
        }
        try decode(347)
        XCTAssertThrowsError(try decode(513))
        XCTAssertThrowsError(try decode(347, face: 257))
        XCTAssertThrowsError(try decode(400, face: 21))
    }

    func testRejectsBrokenReferencesAndCoordinates() {
        for invalid in [fixture(street:1),fixture(building:0),fixture(position:1.1)] {
            XCTAssertThrowsError(try AtlasTile.decode(invalid,for:id))
        }
    }
}

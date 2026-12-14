import Foundation
import XCTest
@testable import OpenZwift

final class OfflineSceneryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func testEveryCourseHasReadableVegetationCompanions() async throws {
        let library = MapLibrary(directory: directory)
        let tracks = RealTrack.premade()
        let routes = tracks.reduce(into: Set<RealTileID>()) { $0.formUnion(MapRegion(track: $1).ids) }
        // The builder leaves a slightly wider margin than the moving camera.
        let root = RealResources.url("README.md", in: "Vegetation").deletingLastPathComponent()
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".veg") }
        let ids = try Set(names.map { name -> RealTileID in
            let parts = name.dropLast(4).split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2 else { throw RealTileError.malformed }
            return RealTileID(z: 14, x: parts[0], y: parts[1])
        })
        XCTAssertEqual(ids.count, 249)
        XCTAssertTrue(routes.isSubset(of: ids))
        var kinds = Set<MappedDetails.Kind>()
        var trees = 0, measured = 0
        for id in ids {
            let resource = await library.vegetation(id)
            let tile = try XCTUnwrap(resource, "Missing or malformed vegetation at \(id)")
            for object in tile.objects {
                kinds.insert(object.kind)
                if object.kind == .tree {
                    trees += 1
                    if object.diameter_crown != nil { measured += 1 }
                }
            }
        }
        XCTAssertGreaterThan(trees, 70_000)
        XCTAssertGreaterThan(measured, 50_000)
        XCTAssertTrue(kinds.isSuperset(of: [.tree_row, .hedge, .orchard, .scrub, .garden, .meadow,
                                            .bench, .bus_stop, .bicycle_parking]))
    }

    func testLocalExtractCanExtendTheMapWithoutModifyingPremadeOrShareableTiles() async throws {
        let library = MapLibrary(directory: directory.appendingPathComponent("imports"), detailsDirectory: directory)
        let id = RealTileID(z: 14, x: 8646, y: 5292)
        let resource = await library.vegetation(id)
        let original = try XCTUnwrap(resource)
        let file = directory.appendingPathComponent("8646-5292.veg")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let raw = Data(#"{"version":1,"x":8646,"y":5292,"objects":[{"kind":"tree","points":[[0.4,0.3]]}]}"#.utf8)
        let packed = try (raw as NSData).compressed(using: .zlib) as Data
        try packed.write(to: file)
        let custom = await library.vegetation(id)
        XCTAssertEqual(custom?.objects.count, 1)
        let publishable = await library.local(id, style: .normal)
        XCTAssertNil(publishable)
        try Data([0, 1]).write(to: file)
        let restored = await library.vegetation(id)
        XCTAssertEqual(restored?.objects.count, original.objects.count)
        try FileManager.default.removeItem(at: file)
        let after = await library.vegetation(id)
        XCTAssertEqual(after?.objects.count, original.objects.count)
    }

    func testSurveyProjectionPreservesMeasurementsAndRejectsBadCoordinates() throws {
        let id = RealTileID(z: 14, x: 8646, y: 5292)
        func decode(_ object: String) throws -> MappedDetails {
            try MappedDetails.decode(Data(#"{"version":1,"x":8646,"y":5292,"objects":[\#(object)]}"#.utf8), for: id)
        }
        let tile = try decode(#"{"kind":"tree","points":[[0.4,0.3]],"height":17,"diameter_crown":10,"leaf_type":"broadleaved"}"#)
        let track = try XCTUnwrap(RealTrack.premade().last)
        let tree = try XCTUnwrap(tile.features(track: track).first)
        XCTAssertEqual(tree.layer, "poi")
        XCTAssertEqual(tree.category, "tree")
        XCTAssertEqual(tree.paths, [[id.project(SIMD2(0.4,0.3), track: track)]])
        XCTAssertEqual(tree.tags["height"], "17.0")
        XCTAssertEqual(tree.tags["diameter_crown"], "10.0")
        XCTAssertEqual(tree.tags["leaf_type"], "broadleaved")
        for bad in [
            #"{"kind":"tree","points":[[1.2,0.3]]}"#,
            #"{"kind":"tree","points":[[0.4,0.3]],"diameter_crown":-1}"#,
            #"{"kind":"tree_row","points":[[0.4,0.3]]}"#,
            #"{"kind":"bench","points":[[0.4,0.3],[0.2,0.3]]}"#,
            #"{"kind":"hedge","points":[[0,0],[0,0]]}"#
        ] { XCTAssertThrowsError(try decode(bad)) }
    }

    // Opt in for a provider smoke test with a short, synthetic line at the
    // public Berlin start. No user GPX, credentials or shared caches involved.
    func testDownloadAndRideBerlinOffline() async throws {
        guard ProcessInfo.processInfo.environment["OPENBALLERN_TEST_OFFLINE_MAPS"] == "1" else {
            throw XCTSkip("Set OPENBALLERN_TEST_OFFLINE_MAPS=1 to fetch public Berlin scenery")
        }
        let track = try RealTrack(name: "Berlin", coordinates: [
            GeoPoint(latitude: 52.516999, longitude: 13.386507, elevation: 35),
            GeoPoint(latitude: 52.51714, longitude: 13.3894, elevation: 35)
        ])
        let store = OfflineMaps(directory: directory)
        try await store.prepare(track)
        let reverse = try track.reversed()
        let status = await store.status(for: reverse)
        XCTAssertTrue(status.complete)
        let source = RealScenerySource(library: MapLibrary(directory: directory), offline: store)
        for route in [track, reverse] {
            let scene = await source.load(track: route, distance: 0, revision: 1, online: false)
            let snapshot = try XCTUnwrap(scene)
            XCTAssertEqual(snapshot.trackID, route.id)
            XCTAssertEqual(snapshot.description, "Offline · Game · Normal")
            XCTAssertFalse(snapshot.partial)
            XCTAssertGreaterThan(snapshot.buildingCount, 0)
            XCTAssertFalse(snapshot.mapRoads.isEmpty)
            XCTAssertFalse(snapshot.mapCredits.isEmpty)
        }
        try await store.remove(track)
        let absent = await source.load(track: reverse, distance: 0, revision: 2, online: false)
        XCTAssertNil(absent)
    }
}

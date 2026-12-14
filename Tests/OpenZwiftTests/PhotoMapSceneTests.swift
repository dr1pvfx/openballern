import MetalKit
import XCTest
@testable import OpenZwift

final class PhotoMapSceneTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func testPack(for track: RealTrack) throws -> URL {
        let start = track.coordinate(at: 0)
        let json = try JSONSerialization.data(withJSONObject: [
            "version": 1, "name": "City", "credit": "Local survey",
            "tiles": [["latitude": start.latitude, "longitude": start.longitude, "altitude": 14]]
        ] as [String: Any])
        try json.write(to: directory.appendingPathComponent("manifest.json"))
        var mesh = Data()
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { mesh.append(contentsOf: $0) }
        }
        word(4)
        word(2)
        let vertices: [Float] = [
            0, 0, 4, 0.5, 0.5, -30, -10, 4, 0, 1, 30, -10, 2, 1, 1, 30, 30, 8, 1, 0
        ]
        for value in vertices { word(value.bitPattern) }
        for index: UInt32 in [0,1,2,0,2,3] { word(index) }
        try mesh.write(to: directory.appendingPathComponent("0.mesh"))
        let jpeg = try Data(contentsOf: RealResources.url("8634-5279.jpg", in: "RSVE/Maps"))
        try jpeg.write(to: directory.appendingPathComponent("0.jpg"))
        return directory
    }

    func testRealisticProjectsCoordinatesReusesTexturesAndKeepsTheLaneClear() async throws {
        let track = try RealTrack(name: "Test", coordinates: [
            GeoPoint(latitude: 53.55, longitude: 10, elevation: 10),
            GeoPoint(latitude: 53.555, longitude: 10, elevation: 10)
        ])
        let library = PhotoMapLibrary(directory: directory.appendingPathComponent("store"))
        let pack = try await library.install(testPack(for: track), for: track)
        let scene = PhotoMapScene(library: library)
        let start = await scene.load(track: track, distance: 0)
        let surface = try XCTUnwrap(start?.surfaces.first)
        XCTAssertEqual(start?.credits, ["Local survey"])
        XCTAssertEqual(surface.width, 256)
        XCTAssertEqual(surface.rgba.count, 256 * 256 * 4)
        XCTAssertGreaterThan(surface.indices.count, 6)
        for vertex in surface.vertices where abs(vertex.position.x) < 3 && vertex.position.z < 0 {
            XCTAssertEqual(vertex.position.y, 9.85, accuracy: 0.02)
        }
        XCTAssertEqual(surface.vertices[0].position.y, 9.85, accuracy: 0.01)
        XCTAssertEqual(surface.vertices[3].position.x, 30, accuracy: 0.2)
        XCTAssertEqual(surface.vertices[3].position.y, 22, accuracy: 0.01)
        XCTAssertEqual(surface.vertices[3].position.z, -30, accuracy: 0.2)
        XCTAssertEqual(surface.vertices[3].uv, SIMD2(1,0))
        let moved = await scene.load(track: track, distance: 5)
        XCTAssertTrue(moved?.surfaces.first === surface)
        let elsewhere = await scene.load(track: track, distance: 100)
        XCTAssertNil(elsewhere, "A nearby tile must not hide the rest of the world outside its bounds")
        let source = RealScenerySource(library: MapLibrary(directory: directory), photoMaps: library)
        let original = await source.load(track: track, distance: 0, revision: 1, online: true, look: .realistic)
        XCTAssertEqual(original?.context.photogrammetry.count, 1)
        XCTAssertEqual(original?.mapCredits.first, pack.credit)
        let game = await source.load(track: track, distance: 0, revision: 2, online: false, look: .game(.high))
        XCTAssertTrue(game?.context.photogrammetry.isEmpty ?? true)
        try await library.remove(pack)
        let removed = await scene.load(track: track, distance: 0)
        XCTAssertNil(removed)
    }

    func testPhotoBuilderUsesOnlyUnorderedAreasAndTheLocalFormat() throws {
        let track = try XCTUnwrap(RealTrack.premade().first)
        let region = MapRegion(track: track)
        XCTAssertEqual(region.photoPrompt, MapRegion(track: try track.reversed()).photoPrompt)
        let folder = try region.savePhotoBuilder(in: directory)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.sorted(), ["photo-map.py", "prompt.txt", "tiles.json"])
        let prompt = try String(contentsOf: folder.appendingPathComponent("prompt.txt"), encoding: .utf8)
        XCTAssertTrue(prompt.hasSuffix(region.photoPrompt))
        XCTAssertTrue(prompt.contains("manifest.json"))
        XCTAssertFalse(prompt.contains(track.name))
        XCTAssertFalse(prompt.contains(track.id))
        let json = try Data(contentsOf: folder.appendingPathComponent("tiles.json"))
        XCTAssertEqual(try JSONDecoder().decode([[Int]].self, from: json), region.sorted.map { [$0.x, $0.y] })
        XCTAssertEqual(MapStyle.allCases, [.normal, .high])
        XCTAssertEqual(MapStyle(rawValue: "realistic"), .high)
        XCTAssertNil(RideMapLook.realistic.quality)
    }

    @MainActor
    func testRealisticRidePagesFromLocalStorageAndResetsOnGameSelection() async throws {
        let track = try RealTrack(name: "Profile", coordinates: [
            GeoPoint(latitude: 53.55, longitude: 10, elevation: 10),
            GeoPoint(latitude: 53.555, longitude: 10, elevation: 10)
        ])
        let library = PhotoMapLibrary(directory: directory.appendingPathComponent("store"))
        _ = try await library.install(testPack(for: track), for: track)
        let source = RealScenerySource(library: MapLibrary(directory: directory), photoMaps: library)
        let controller = RealScenery(source: source)
        defer { controller.stop() }
        controller.mapStyle = .realistic
        controller.update(track: track, distance: 0, online: false)
        for _ in 0..<200 {
            if controller.snapshot != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let shot = try XCTUnwrap(controller.snapshot)
        XCTAssertEqual(shot.context.photogrammetry.count, 1)
        XCTAssertEqual(controller.status, "Realistic · Local 3D")
        XCTAssertFalse(shot.segment(0, track: track).0.vertices.isEmpty)
        controller.mapStyle = .game(.high)
        XCTAssertNil(controller.snapshot)
        XCTAssertEqual(controller.status, "GPX only")
    }

    /// Optional local integration exercise. Survey data is never part of the checkout.
    @MainActor
    func testLocalHamburgSurvey() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["OPENBALLERN_PHOTO_PACK"] else { throw XCTSkip("Set OPENBALLERN_PHOTO_PACK for a local Hamburg survey") }
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let track = try XCTUnwrap(RealTrack.premade().first { $0.name == "Hamburg · Außenalster" })
        let library = PhotoMapLibrary(directory: directory.appendingPathComponent("test-store"))
        let pack = try await library.install(URL(fileURLWithPath: input, isDirectory: true), for: track)
        let start = await library.firstDistance(on: track)
        XCTAssertEqual(start, 0)
        let source = RealScenerySource(library: MapLibrary(directory: directory), photoMaps: library)
        let view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 1240, height: 740))
        view.world = .real(track)
        view.cameraMode = 1
        for meters in [0, 180, 350, 475, 830, 1300, 2620, 4410, 5250, 5780, 5990, 7220, 7950] {
            let d = Double(meters)
            let frame = await source.load(track: track, distance: d, revision: meters + 1, online: false, look: .realistic)
            let snapshot = try XCTUnwrap(frame)
            XCTAssertTrue(PhotogrammetrySurface.fits(snapshot.context.photogrammetry))
            XCTAssertEqual(snapshot.mapCredits.first, pack.credit)
            view.scenery = snapshot
            view.update(distance: d, speed: 9, cadence: 80, grade: track.grade(at: d))
            for aerial in [true, false] {
                view.aerialPreview = aerial
                try autoreleasepool {
                    let tiff = try XCTUnwrap(view.snapshot().tiffRepresentation)
                    if let path = env["OPENBALLERN_MAP_PREVIEWS"] {
                        let folder = URL(fileURLWithPath: path, isDirectory: true)
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
                        try png.write(to: folder.appendingPathComponent("scan-\(aerial ? "sky" : "road")-\(meters).png"))
                    }
                }
            }
        }
    }
}

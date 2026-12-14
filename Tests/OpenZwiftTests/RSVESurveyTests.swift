import MetalKit
import XCTest
@testable import OpenZwift

final class RSVESurveyTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private let stops: [String: [Int]] = [
        "Nikolausfahrt": [80, 2040, 4340],
        "Norden Hausrunde": [18400, 25200, 38100],
        "Deichrundfahrt": [8150, 19500, 29700],
        "Sonntagsrunde · 50 km": [1400, 19040, 36750],
        "Sonntagsrunde · 100 km": [16050, 59320, 81600]
    ]

    func testBundledMeasurementsMatchThePremadeFootprints() async throws {
        let root = RealResources.url("README.md", in: "Vegetation").deletingLastPathComponent()
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".detail") }
        let library = MapLibrary(directory: directory)
        var trees = 0, colors = 0, heights = 0
        var ids = Set<RealTileID>()
        for name in names {
            let pair = name.dropLast(7).split(separator: "-").compactMap { Int($0) }
            guard pair.count == 2 else { throw RealTileError.malformed }
            let id = RealTileID(z: 14, x: pair[0], y: pair[1])
            ids.insert(id)
            let survey = await library.survey(id)
            let details = try XCTUnwrap(survey, name)
            trees += details.trees.count
            let resource = await library.bundled(id)
            let tile = try XCTUnwrap(resource)
            for roof in details.roofs {
                guard tile.objects.indices.contains(roof.index) else { throw RealTileError.malformed }
                let object = tile.objects[roof.index]
                let lo = object.points.reduce(SceneryPoint(repeating: 1), simd_min)
                let hi = object.points.reduce(SceneryPoint.zero, simd_max)
                guard object.kind == .building, length((lo + hi) * 0.5 - roof.midpoint) < 1e-4 else {
                    return XCTFail("Stale roof in \(name) at \(roof.index)")
                }
                if roof.color != nil { colors += 1 }
                if roof.height != nil { heights += 1 }
            }
        }
        XCTAssertGreaterThan(trees, 10_000)
        XCTAssertGreaterThan(colors, 1_000)
        XCTAssertGreaterThan(heights, 1_000)
        let tracks = RealTrack.premade().filter { stops[$0.name] != nil }
        XCTAssertEqual(tracks.count, stops.count)
        for track in tracks {
            for distance in stops[track.name] ?? [] {
                let p = RealTileID.position(track.coordinate(at: Double(distance)), zoom: 14)
                XCTAssertTrue(ids.contains(RealTileID(z: 14, x: Int(p.x), y: Int(p.y))), track.name)
            }
        }
    }

    /// The multi-gigabyte local pack is opt-in. The default test suite never
    /// downloads it or accesses a rider's personal library.
    @MainActor
    func testLocalRSVERides() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["OPENBALLERN_RSVE_PACK"] else { throw XCTSkip("Set OPENBALLERN_RSVE_PACK") }
        let tracks = RealTrack.premade().filter { stops[$0.name] != nil }
        XCTAssertEqual(tracks.count, stops.count)
        let first = try XCTUnwrap(tracks.first)
        let photos = PhotoMapLibrary(directory: directory.appendingPathComponent("photos"))
        let pack = try await photos.install(URL(fileURLWithPath: input, isDirectory: true), for: first)
        let source = RealScenerySource(library: MapLibrary(directory: directory), photoMaps: photos)
        for (i, track) in tracks.enumerated() {
            for ride in [track, try track.reversed()] {
                let packs = await photos.packs(for: ride)
                XCTAssertTrue(packs.contains(pack), ride.name)
                let start = await photos.firstDistance(on: ride)
                XCTAssertEqual(start, 0, ride.name)
            }
            var view: RideSceneView?
            if env["OPENBALLERN_MAP_PREVIEWS"] != nil, MTLCreateSystemDefaultDevice() != nil {
                _ = NSApplication.shared
                view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 1240, height: 740))
                view?.world = .real(track)
                view?.cameraMode = 1
            }
            let distances = try XCTUnwrap(stops[track.name])
            for meters in [0] + distances + [Int(track.length) - 1] {
                let d = Double(meters)
                let looks: [RideMapLook] = distances.contains(meters)
                    ? [.realistic, .game(.normal), .game(.high)] : [.realistic]
                for (j, look) in looks.enumerated() {
                    let result = await source.load(track: track, distance: d, revision: 3 * meters + j,
                                                   online: false, look: look)
                    let scene = try XCTUnwrap(result)
                    let surfaces = scene.context.photogrammetry
                    let label = "\(track.name) at \(meters) m"
                    if look == .realistic {
                        XCTAssertEqual(scene.mapCredits.first, pack.credit, label)
                        XCTAssertFalse(surfaces.isEmpty, label)
                        XCTAssertTrue(PhotogrammetrySurface.fits(surfaces), label)
                    } else {
                        XCTAssertTrue(surfaces.isEmpty, label)
                        XCTAssertTrue(scene.mapCredits.contains(where: { $0.contains("WRI") }), label)
                    }
                    guard let view, let path = env["OPENBALLERN_MAP_PREVIEWS"], distances.contains(meters) else { continue }
                    view.scenery = scene
                    view.update(distance: d, speed: 9, cadence: 80, grade: track.grade(at: d))
                    for aerial in [true, false] {
                        view.aerialPreview = aerial
                        try autoreleasepool {
                            let tiff = try XCTUnwrap(view.snapshot().tiffRepresentation)
                            let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
                            let folder = URL(fileURLWithPath: path, isDirectory: true)
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            let style = ["realistic", "normal", "high"][j]
                            let name = "rsve-\(i)-\(meters)-\(style)-\(aerial ? "sky" : "road").png"
                            try png.write(to: folder.appendingPathComponent(name))
                        }
                    }
                }
            }
        }
    }
}

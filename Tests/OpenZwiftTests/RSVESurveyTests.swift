import simd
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
}

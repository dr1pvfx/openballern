import XCTest
import simd
@testable import OpenZwift

final class GrandPrixLandmarkTests: XCTestCase {
    private let venues = [
        "adelaide", "aida", "ain-diab", "aintree", "anderstorp", "austin", "avus", "bahrain",
        "baku", "brands-hatch", "bremgarten", "buddh", "buenos-aires", "bugatti", "caesars-palace", "catalunya",
        "clermont-ferrand", "dallas", "detroit", "dijon", "donington", "east-london", "estoril", "fuji",
        "hockenheimring", "hungaroring", "imola", "indianapolis", "interlagos", "istanbul", "jacarepagua", "jarama",
        "jeddah", "jerez", "kyalami", "las-vegas", "long-beach", "lusail", "madring", "magny-cours",
        "marina-bay", "melbourne", "mexico-city", "miami", "monaco", "monsanto", "montjuic", "montreal",
        "mont-tremblant", "monza", "mosport", "mugello", "nivelles", "nurburgring", "paul-ricard", "pedralbes",
        "pescara", "phoenix", "portimao", "porto", "reims", "riverside", "rouen", "sebring",
        "sepang", "shanghai", "silverstone", "sochi", "spa-francorchamps", "spielberg", "suzuka", "valencia",
        "watkins-glen", "yas-marina", "yeongam", "zandvoort", "zeltweg", "zolder"
    ]

    private func sample(_ station: Float) -> RoadPoint {
        RoadPoint(p: V3(0, 0, -station), forward: -south, right: east, phase: station / 5000)
    }

    private func mesh(_ venue: String, _ year: Int = 2026, from: Double = 0, to: Double = 5000,
                      clear: (V3, Float) -> Bool = { abs($0.x) >= $1 }) -> WorldMesh {
        var result = WorldMesh()
        GrandPrixLandmarks.populate(&result, venue: venue, year: year, length: 5000, from: from, to: to,
                                    sample: sample, clear: clear)
        return result
    }

    func testEveryVenueHasFiniteSceneryOutsideRidingEnvelope() {
        XCTAssertEqual(Set(venues).count, 78)
        for venue in venues {
            let vertices = mesh(venue).vertices
            XCTAssertFalse(vertices.isEmpty, venue)
            XCTAssertTrue(vertices.count.isMultiple(of: 3), venue)
            XCTAssertTrue(vertices.allSatisfy {
                $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.normal.w == 0
                    && (abs($0.x) >= 9 || $0.y >= 7)
            }, venue)
            let areas = GrandPrixLandmarks.exclusions(venue: venue, year: 2026, length: 5000, sample: sample)
            XCTAssertTrue(vertices.allSatisfy { vertex in
                areas.contains {
                    let x = $0.center.x - vertex.x, z = $0.center.z - vertex.z
                    return x * x + z * z <= $0.radius * $0.radius
                }
            }, "Model extends beyond its map exclusion at \(venue)")
        }
        XCTAssertTrue(mesh("other").vertices.isEmpty)
    }

    func testStreamingAtBoundariesDoesNotDuplicateOrDropGeometry() {
        for venue in ["monaco", "suzuka", "shanghai", "yas-marina", "austin", "las-vegas", "marina-bay"] {
            var count = 0
            for i in 0..<50 {
                let from = Double(i * 100)
                let chunk = mesh(venue, from: from, to: from + 100)
                XCTAssertLessThan(chunk.vertices.count, 30_000, venue)
                count += chunk.vertices.count
            }
            XCTAssertEqual(count, mesh(venue).vertices.count, venue)
        }
        XCTAssertTrue(mesh("austin", from: 4100, to: 4120).vertices.isEmpty)
        XCTAssertFalse(mesh("austin", from: 4120, to: 4200).vertices.isEmpty)
    }

    func testSiteSearchAndExclusionsAgreeNearAnotherStraight() {
        let courtyard: (V3, Float) -> Bool = { p, radius in p.x + radius <= -85 }
        let areas = GrandPrixLandmarks.exclusions(venue: "suzuka", year: 2026, length: 5000, sample: sample, clear: courtyard)
        XCTAssertEqual(areas.count, 1)
        XCTAssertTrue(mesh("suzuka", clear: courtyard).vertices.allSatisfy { $0.x < -85 })
        XCTAssertTrue(mesh("suzuka", clear: { _, _ in false }).vertices.isEmpty)
        XCTAssertTrue(mesh("shanghai", clear: { _, _ in false }).vertices.isEmpty)
    }

    func testMonacoOriginalTunnelIsShorterAndNewerArchitectureIsDateGated() {
        let old = mesh("monaco", 1950, from: 2385, to: 2450)
        let modern = mesh("monaco", 2025, from: 2385, to: 2450)
        XCTAssertTrue(old.vertices.isEmpty)
        XCTAssertTrue(modern.vertices.contains { $0.y > 7 && abs($0.x) < 6 })
        for venue in ["silverstone", "indianapolis", "catalunya", "mexico-city", "spielberg", "montreal"] {
            XCTAssertNotEqual(mesh(venue, 1970).vertices.count, mesh(venue).vertices.count, venue)
        }
    }
}

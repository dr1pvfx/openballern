import XCTest
import simd
@testable import OpenZwift

final class NordschleifeLandmarkTests: XCTestCase {
    private func straight(_ d: Float) -> RoadPoint {
        RoadPoint(p:-south*d,forward:-south,right:east,phase:0)
    }

    private func model(_ start: Int, _ end: Int) -> [WorldVertex] {
        var mesh = WorldMesh()
        NordschleifeLandmarks.draw(&mesh,start,end,sample:straight)
        return mesh.vertices
    }

    func testStreamingAndClearance() {
        let vertices = model(0,20832)
        XCTAssertFalse(vertices.isEmpty)
        XCTAssertTrue(vertices.count.isMultiple(of:3))
        XCTAssertTrue(vertices.allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.normal.w == 0
                && (abs($0.x) > 4.8 || $0.y >= 5 || $0.y <= -0.5)
        })
        var total = 0
        for start in stride(from:0,to:20832,by:100) {
            let count = model(start,min(start+100,20832)).count
            XCTAssertLessThan(count,30_000,"Landmark budget at \(start)")
            total += count
        }
        XCTAssertEqual(total,vertices.count)
        XCTAssertTrue(model(20832,20832).isEmpty)
    }

    func testDistinctOverpassesAndRoadDecks() {
        for station in [4061,18120,19852] {
            let vertices = model(station,station+1)
            XCTAssertTrue(vertices.contains { $0.y > 7 && abs($0.x) < 4 })
            XCTAssertTrue(vertices.allSatisfy { abs($0.x) > 7 || $0.y > 5 })
            XCTAssertTrue(model(station-1,station).isEmpty)
        }
        for range in [1898..<1962,8028..<8046,17918..<17946] {
            let vertices = model(range.lowerBound,range.upperBound)
            XCTAssertTrue(vertices.contains { $0.y < -6 })
            for side: Float in [-1,1] {
                XCTAssertTrue(vertices.contains { $0.x*side == 6.25 && $0.y > 0.9 })
            }
        }
    }

    func testT13TouristAccessAndCastleSightLines() {
        let stand = model(0,120)
        XCTAssertTrue(stand.contains { $0.x > 20 && $0.y > 10 })
        let panels = stand.filter { $0.rgb == 0x213553 || $0.rgb == 0x263e60 }
        XCTAssertEqual(panels.count,510*6)
        XCTAssertTrue(model(20780,20781).contains { $0.x < -32 && $0.y > 3 })
        for station in [19311,19368] {
            let access = model(station,station+1)
            XCTAssertTrue(access.allSatisfy { $0.x >= 6 })
            XCTAssertTrue(access.contains { $0.x > 14 && $0.y > 4 })
        }
        let castle = model(20060,20061)
        XCTAssertTrue(castle.allSatisfy { $0.x > 30 && $0.x < 220 })
        XCTAssertTrue(castle.contains { $0.y >= 66 })
    }

    func testSpectatorBanksOutsideCorners() {
        for station in [1027,5339,14345,14397,14444,15253,15335,15372] {
            let camp = model(station,station+1)
            XCTAssertTrue(camp.allSatisfy { $0.x <= -11 })
            XCTAssertTrue(camp.contains { $0.y >= 10 })
        }
    }
}

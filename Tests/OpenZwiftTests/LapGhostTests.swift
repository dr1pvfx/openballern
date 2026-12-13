import Foundation
import XCTest
@testable import OpenZwift

final class LapGhostTests: XCTestCase {
    private func point(_ second: Int, meters: Double, rpm: Int? = 90) -> RidePoint {
        RidePoint(second: second, watts: rpm == 0 ? 0 : 210, cadence: rpm, heart: 133,
                  distance: meters, speed: 10, grade: 1.2, gear: 9, erg: nil)
    }

    func testConstantSpeedPlaybackGapAndLapIndex() throws {
        let ghost = try XCTUnwrap(LapGhost(points: (1...800).map { point($0, meters: Double($0 * 10)) }))
        XCTAssertEqual(ghost.time, 800)
        let pose = try XCTUnwrap(ghost.pose(lap: 2, elapsed: 123.5))
        XCTAssertEqual(pose.distance, 17_235, accuracy: 0.0001)
        XCTAssertEqual(pose.speed, 10)
        XCTAssertEqual(pose.cadence, 90)
        XCTAssertEqual(pose.phase, .pi / 2, accuracy: 0.0001)
        XCTAssertEqual(ghost.delta(distance: 1235, elapsed: 120), -3.5, accuracy: 0.0001)
        XCTAssertEqual(ghost.delta(distance: 1235, elapsed: 130), 6.5, accuracy: 0.0001)
        XCTAssertEqual(ghost.delta(distance: 8000, elapsed: 805), 5)
        XCTAssertEqual(ghost.pose(lap: 2, elapsed: 800)?.distance, 24_000)
        XCTAssertNil(ghost.pose(lap: 1, elapsed: 800.001))
        XCTAssertNil(ghost.pose(lap: -1, elapsed: 0))
        XCTAssertNil(ghost.pose(lap: 0, elapsed: -.infinity))
    }

    func testFastestCompleteLapUsesInterpolatedCourseBoundaries() throws {
        let points = (1...1410).map { second in
            let d = second <= 801 ? second * 10 - 5 : 8005 + (second - 801) * 16
            return point(second, meters: Double(d), rpm: second <= 801 ? 75 : 96)
        }
        let ghost = try XCTUnwrap(LapGhost(points: points))
        XCTAssertEqual(ghost.time, try XCTUnwrap(RideAnalytics(points: points).bestLap))
        XCTAssertEqual(ghost.time, 500.1875, accuracy: 0.0001)
        let pose = try XCTUnwrap(ghost.pose(lap: 0, elapsed: 100))
        XCTAssertEqual(pose.distance, 1597, accuracy: 0.0001)
        XCTAssertEqual(pose.cadence, 96)
        XCTAssertEqual(ghost.delta(distance: pose.distance, elapsed: 100), 0, accuracy: 0.0001)
        let bytes = try JSONEncoder().encode(ghost)
        XCTAssertLessThan(bytes.count, 12_000)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("heart"))
        let restored = try JSONDecoder().decode(LapGhost.self, from: bytes)
        XCTAssertEqual(restored, ghost)
        XCTAssertEqual(restored.pose(lap: 0, elapsed: 100), pose)
    }

    func testStandstillBetweenCheckpointsDoesNotStretchAcrossMovingSections() throws {
        let points = (1...820).map { second in
            let held = min(20, max(0, second - 103))
            let idle = (104...123).contains(second)
            return point(second, meters: Double((second - held) * 10), rpm: idle ? 0 : 86)
        }
        let ghost = try XCTUnwrap(LapGhost(points: points))
        XCTAssertEqual(ghost.time, 820)
        let still = try XCTUnwrap(ghost.pose(lap: 0, elapsed: 110))
        XCTAssertEqual(still.distance, 1030)
        XCTAssertEqual(still.speed, 0)
        XCTAssertEqual(still.cadence, 0)
        XCTAssertEqual(still.phase, ghost.pose(lap: 0, elapsed: 119)?.phase)
        XCTAssertEqual(ghost.delta(distance: 1030, elapsed: 101), -2)
        XCTAssertEqual(ghost.delta(distance: 1030, elapsed: 110), 0)
        XCTAssertEqual(ghost.delta(distance: 1030, elapsed: 125), 2)
        XCTAssertEqual(ghost.pose(lap: 0, elapsed: 124)?.distance, 1040)
        XCTAssertEqual(ghost.delta(distance: 1040, elapsed: 124), 0)
    }

    func testPartialAndBrokenLapsAreExcluded() throws {
        XCTAssertNil(LapGhost(points: []))
        let complete = (1...1600).map { point($0, meters: Double($0 * 10)) }
        XCTAssertNil(LapGhost(points: Array(complete.prefix(799))))
        var broken = complete
        broken.remove(at: 42)
        XCTAssertNil(LapGhost(points: Array(broken.prefix(799))))
        let recovered = try XCTUnwrap(LapGhost(points: broken))
        XCTAssertEqual(recovered.time, RideAnalytics(points: broken).bestLap)
        XCTAssertThrowsError(try JSONDecoder().decode(LapGhost.self, from: Data("[]".utf8)))
    }
}

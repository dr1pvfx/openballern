import XCTest
import simd
@testable import OpenZwift

final class RouteTurnTests: XCTestCase {
    private func corner(_ side: Double) throws -> RideWorld {
        let points = (-6...6).map { i in
            SIMD3<Double>(side * Double(max(0, i)) * 4, 0, Double(max(0, -i)) * 4)
        }
        return .real(try RealTrack(name: "Corner", note: "", map: TrackMap(latitude: 0, longitude: 0),
                                   ids: ("forward", "reverse"), length: 48, samples: points))
    }

    func testCornerSmoothsYawAndLeanWithoutMovingCourse() throws {
        for side in [-1.0, 1.0] {
            let world = try corner(side)
            var rawYaw: Float = 0, smoothYaw: Float = 0
            var rawRoll: Float = 0, smoothRoll: Float = 0
            func originalBend(_ d: Float) -> Float {
                dot(world.sample(d + 5).forward, world.sample(d).right) / 5
            }
            func lean(_ bend: Float) -> Float {
                min(0.23, max(-0.23, bend * 6 * 6 / 9.81))
            }
            for frame in 1...240 {
                let d = 12 + Float(frame) / 10
                let before = world.riderTurn(at: d - 0.1)
                let turn = world.riderTurn(at: d)
                let raw = world.sample(d)
                XCTAssertEqual(turn.road.p, raw.p)
                XCTAssertEqual(length(turn.road.forward), 1, accuracy: 1e-5)
                XCTAssertEqual(dot(turn.road.right, turn.road.forward), 0, accuracy: 1e-5)
                rawYaw = max(rawYaw, distance(raw.right, world.sample(d - 0.1).right))
                smoothYaw = max(smoothYaw, distance(turn.road.right, before.road.right))
                rawRoll = max(rawRoll, abs(lean(originalBend(d)) - lean(originalBend(d - 0.1))))
                smoothRoll = max(smoothRoll, abs(lean(turn.bend) - lean(before.bend)))
            }
            XCTAssertLessThan(smoothYaw, rawYaw * 0.6)
            XCTAssertLessThan(smoothRoll, rawRoll * 0.6)
            XCTAssertGreaterThan(world.riderTurn(at: 24).bend * Float(side), 0.1)
            XCTAssertEqual(world.riderTurn(at: 0).bend, 0, accuracy: 1e-6)
            XCTAssertEqual(world.riderTurn(at: 48).bend, 0, accuracy: 1e-6)
        }
    }

    func testTurnsPreserveInclineAndWrapAtLapSeam() {
        for world in RideWorld.allCases {
            let start = world.riderTurn(at: 0)
            let end = world.riderTurn(at: Float(world.length))
            XCTAssertEqual(start.road.forward.y, world.sample(0).forward.y)
            XCTAssertLessThan(distance(start.road.forward, end.road.forward), 1e-5)
            XCTAssertEqual(start.bend, end.bend, accuracy: 1e-5)
        }
    }
}

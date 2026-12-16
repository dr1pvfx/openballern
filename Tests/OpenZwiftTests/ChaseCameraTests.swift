import AppKit
import XCTest
import simd
@testable import OpenZwift

final class ChaseCameraTests: XCTestCase {
    @MainActor
    func testChaseCentersTheBikeThroughCornersAndTurnarounds() throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else {
            throw XCTSkip("Set OPENZWIFT_WINDOW_TEST=1 on a Mac with a display.")
        }
        let view = RideSceneView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720))
        for side in [-1.0, 1.0] {
            let samples = (-6...6).map { i in
                SIMD3<Double>(side * Double(max(0, i)) * 4, 0, Double(max(0, -i)) * 4)
            }
            let leg = try RealTrack(name: "Bend", note: "", map: TrackMap(latitude: 0, longitude: 0),
                                    ids: ("forward", "reverse"), length: 48, samples: samples)
            let trip = leg.rideRoute()
            view.world = .real(trip)
            for meters in [8.0, 22, 24, 26, 40, 44, leg.length, trip.length / 2, trip.length - 44] {
                view.update(distance: meters, speed: 6, cadence: 80, grade: 0)
                let road = view.world.riderTurn(at: Float(meters)).road
                let rider = road.point(Float(Drafting.lane))
                let projection = view.rideProjection(aspect: 16.0 / 9)
                // Both wheel contacts must line up. An offset camera aimed
                // back at the rider can centre a single point on the bike.
                for wheel in [-0.5, 0.5] as [Float] {
                    let clip = projection * SIMD4<Float>(rider + road.forward * wheel, 1)
                    XCTAssertGreaterThan(clip.w, 0)
                    XCTAssertEqual(clip.x / clip.w, 0, accuracy: 0.0001)
                }
            }
        }
    }
}

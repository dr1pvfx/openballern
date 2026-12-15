import XCTest
import MetalKit
@testable import OpenZwift

final class RiderCigaretteTests: XCTestCase {
    func testRiderChoiceSharesAndSurvivesBikeChangesWithoutAffectingPhysics() throws {
        let stock = RiderKit.standard
        XCTAssertFalse(stock.hasCigarette)
        var kit = try DesignCatalog.applying(["cigarette": "Equipped"], to: stock)
        XCTAssertTrue(kit.hasCigarette)
        XCTAssertEqual(BikePhysics(kit: kit), BikePhysics(kit: stock))
        XCTAssertEqual(try DesignCatalog.applying(["cigarette": ""], to: kit), stock)
        kit.select(.retro)
        let data = try XCTUnwrap(SharedDesign.encode(kit))
        let decoded = try XCTUnwrap(SharedDesign.decode(data, bike: kit.model.rawValue))
        XCTAssertTrue(decoded.hasCigarette)
    }

    func testEmberFollowsHeadAndTrayStaysOnBars() throws {
        for bars in ["Compact", "Flat", "TT extensions"] {
            let kit = try DesignCatalog.applying(["cigarette": "Equipped", "bars": bars], to: .standard)
            let vertices = Cyclist.mesh(kit: kit).vertices
            let tip = vertices.filter { $0.rgb == RiderCigarette.ember }
            XCTAssertFalse(tip.isEmpty)
            XCTAssertTrue(tip.allSatisfy {
                Int($0.normal.w) == RiderCigarette.stickJoint && distance(V3($0.x,$0.y,$0.z), RiderCigarette.tip) < 0.007
            })
            let tray = vertices.filter { $0.rgb == RiderCigarette.enamel }
            XCTAssertFalse(tray.isEmpty)
            let grip = kit.model.fit.grip
            XCTAssertTrue(tray.allSatisfy {
                $0.normal.w == 4 && $0.x > 0 && $0.x < grip.x && abs($0.y-grip.y) < 0.10
            })
        }
        let stock = Cyclist.mesh(kit: .standard)
        XCTAssertFalse(stock.vertices.contains { $0.rgb == RiderCigarette.ember || $0.rgb == RiderCigarette.enamel })
    }

    @MainActor func testSmokeAnimation() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let view = RideSceneView(frame: CGRect(x: 0, y: 0, width: 720, height: 720))
        view.cameraMode = 3
        view.studioFocus = .head
        view.garageAzimuth = .pi / 2
        // This strip is clear of the rider and the cigarette. Only the plume
        // changes its pixels when the camera and pedal phase are fixed.
        func plume(at time: Float) throws -> [CGFloat] {
            view.setStudioPhase(1.84, time: time)
            let image = try XCTUnwrap(view.snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil))
            let bitmap = NSBitmapImageRep(cgImage: image)
            var samples = [CGFloat]()
            for y in stride(from: 200, to: 440, by: 8) {
                for x in stride(from: 560, to: 664, by: 8) {
                    samples.append(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).redComponent)
                }
            }
            return samples
        }

        view.kit = .standard
        let background = try plume(at: 0.4)
        view.kit = try DesignCatalog.applying(["cigarette": "Equipped"], to: .standard)
        let draw = try plume(at: 0.4)
        let exhale = try plume(at: 1.88)
        XCTAssertGreaterThan(zip(draw, background).filter { $0 - $1 > 0.05 }.count, 20)
        XCTAssertGreaterThan(zip(draw, exhale).filter { abs($0 - $1) > 0.05 }.count, 20)
        view.kit = .standard
        XCTAssertEqual(try plume(at: 0.4), background)
    }

    func testJointAddsTenWattsToMotionAndPreservesMeasurements() throws {
        let kit = try DesignCatalog.applying(["cigarette": "Joint (+10 W)"], to: .standard)
        let data = try XCTUnwrap(SharedDesign.encode(kit))
        XCTAssertEqual(SharedDesign.decode(data, bike: kit.model.rawValue)?.cigaretteStyle, .joint)
        var ride = Ride(rider: Rider(kit: kit), source: .bluetooth, mode: .free)
        var reference = Ride(rider: Rider(kit: .standard), source: .bluetooth, mode: .free)
        let sample = SensorSample(watts: 200, rpm: 85)
        ride.advance(seconds: 5, sample: sample)
        reference.advance(seconds: 5, sample: SensorSample(watts: 210, rpm: 85))
        XCTAssertEqual(ride.drivingWatts, 210)
        XCTAssertEqual(DesktopMetric(.power, ride: ride).value, "210")
        XCTAssertEqual(reference.drivingWatts, reference.watts)
        XCTAssertEqual(ride.speed, reference.speed, accuracy: 1e-6)
        XCTAssertGreaterThan(ride.speed, ride.unassistedSpeed)
        XCTAssertTrue(ride.assisted)
        XCTAssertEqual(ride.meanPower, 200)
        XCTAssertEqual(ride.peak, 200)
        XCTAssertEqual(ride.points.map(\.watts), Array(repeating: 200, count: 5))
        ride.advance(seconds: 1, sample: SensorSample())
        XCTAssertEqual(ride.drivingWatts, 0)
        ride.distance = ride.world.sprintStart - 10
        ride.advance(seconds: 1, sample: sample)
        XCTAssertEqual(ride.drivingWatts, 200)
        XCTAssertEqual(ride.speed, ride.unassistedSpeed)
        var test = Ride(rider: ride.rider, source: .bluetooth, mode: .ramp)
        test.advance(seconds: 1, sample: sample)
        XCTAssertEqual(test.drivingWatts, 200)
        var demo = Ride(rider: ride.rider, source: .demo, mode: .free)
        demo.advance(seconds: 1, sample: SensorSample())
        XCTAssertEqual(demo.drivingWatts, demo.watts + 10)
    }

    func testAshTapTransfersGripAndReturnsToMouth() throws {
        for model in ClubBike.allCases {
            var kit = try DesignCatalog.applying(["cigarette": "Equipped"], to: .standard)
            kit.select(model)
            let mount = try XCTUnwrap(AshTap(kit))
            for height: Double in [150, 178, 205] {
                let body = RiderBody(height: height, weight: 75)
                let size = Cyclist.Proportions(body)
                for step in 0...80 {
                    let t = 8 + Float(step) * 0.05
                    let bones = Cyclist.skeleton(matrix_identity_float4x4, phase: t*8, roll: t*13, activity: 1,
                                                model: model, body: body, time: t, ashTap: mount)
                    let bike = bones[0]
                    let hand = bones[14]
                    let stick = bones[RiderCigarette.stickJoint - 4]
                    let wrist = hand.point(Cyclist.wrist(1))
                    XCTAssertLessThan(distance(bones[13].point(up * Cyclist.forearm * size.arm), wrist), 0.0001)
                    XCTAssertLessThan(distance(bones[17].point(.zero), bike.point(model.fit.grip * V3(-1,1,1))), 0.0001)
                    if step == 0 || step == 80 {
                        XCTAssertEqual(stick, bones[11])
                        XCTAssertLessThan(distance(hand.point(.zero), bike.point(model.fit.grip)), 0.0001)
                    }
                    if (8.75...11.25).contains(t) {
                        let held = RiderCigarette.mouth + RiderCigarette.axis * 0.034
                        XCTAssertLessThan(distance(hand.point(mount.pinch), stick.point(held)), 0.0001)
                    }
                    if (9.65...10.35).contains(t) {
                        let tip = (bike.inverse * stick).point(RiderCigarette.tip)
                        XCTAssertEqual(tip.x, mount.rim.x, accuracy: 0.001)
                        XCTAssertEqual(tip.z, mount.rim.z, accuracy: 0.001)
                        XCTAssertTrue((0.039...0.083).contains(tip.y - mount.rim.y))
                    }
                }
            }
        }
    }

    func testAshDropsTwiceAndTheEmberMovesIndependentlyOfExhalations() throws {
        let kit = try DesignCatalog.applying(["cigarette": "Joint (+10 W)", "bars": "TT extensions"], to: .standard)
        let mount = try XCTUnwrap(AshTap(kit))
        for t: Float in [9.77, 10.13, 29.77, 30.13] {
            let joints = Array(repeating: matrix_identity_float4x4, count: 4) +
                Cyclist.skeleton(matrix_identity_float4x4, phase: 0, roll: 0, activity: 0, time: t+0.07, ashTap: mount)
            let ash = joints[RiderCigarette.ashJoint].point(.zero)
            let smoke = RiderCigarette.SmokeSource(joints: joints, speed: 8)
            XCTAssertEqual(ash.x, mount.rim.x, accuracy: 0.001)
            XCTAssertEqual(ash.z, mount.rim.z, accuracy: 0.001)
            XCTAssertTrue((mount.rim.y...smoke.tip.y).contains(ash.y))
            XCTAssertGreaterThan(smoke.mouth.y - smoke.tip.y, 0.15)
            XCTAssertEqual(smoke.tip.x, mount.rim.x, accuracy: 0.001)
        }
    }
}

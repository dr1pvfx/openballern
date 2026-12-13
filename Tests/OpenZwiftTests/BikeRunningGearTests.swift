import XCTest
import simd
@testable import OpenZwift

final class BikeRunningGearTests: XCTestCase {
    private func mesh(_ model: ClubBike, wheels: RiderKit.Wheels? = nil) -> WorldMesh {
        var kit = RiderKit()
        kit.select(model)
        if let wheels {
            kit.wheels = wheels
            kit.factoryWheels = false
        }
        var mesh = WorldMesh()
        mesh.joint = 9
        BikeRunningGear.append(to: &mesh, kit: kit)
        return mesh
    }

    func testEveryWheelsetFitsAllBikesAndPreservesJoint() {
        let options: [RiderKit.Wheels?] = [nil] + RiderKit.Wheels.allCases
        for model in ClubBike.allCases {
            let beadSquared = pow(model.fit.wheelRadius - model.tyre, 2)
            for option in options {
                let mesh = mesh(model, wheels: option)
                let label = "\(model.rawValue) / \(option?.rawValue ?? "stock")"
                XCTAssertEqual(mesh.joint, 9, label)
                XCTAssertEqual(mesh.vertices.count % 3, 0, label)
                XCTAssertLessThan(mesh.vertices.count, 50_000, label)
                var joints = Set<Int8>()
                var radiusSquared: [Float] = [0, 0]
                var halfWidth: [Float] = [0, 0]
                for vertex in mesh.vertices {
                    let joint = vertex.normal.w
                    guard vertex.x.isFinite, vertex.y.isFinite, vertex.z.isFinite else {
                        XCTFail("Non-finite vertex in \(label)")
                        return
                    }
                    joints.insert(joint)
                    if joint == 6 || joint == 7 {
                        let i = Int(joint) - 6
                        let r2 = vertex.y * vertex.y + vertex.z * vertex.z
                        radiusSquared[i] = max(radiusSquared[i], r2)
                        if r2 > beadSquared {
                            halfWidth[i] = max(halfWidth[i], abs(vertex.x))
                        }
                    }
                }
                var expected: Set<Int8> = [4, 6, 7, 8, 11, 14]
                if model != .kubikes && model != .zwiftRide {
                    expected.formUnion(model.singleSpeed ? 27...30 : 27...34)
                    expected.insert(35)
                }
                XCTAssertEqual(joints, expected, label)
                for i in 0...1 {
                    XCTAssertEqual(sqrt(radiusSquared[i]), model.fit.wheelRadius, accuracy: 0.00001, label)
                    XCTAssertEqual(halfWidth[i] * 2, model.tyre, accuracy: 0.00001, label)
                }
            }
        }
    }

    func testCranksReachEachPedalAndBodiesStayOnShoeJoints() {
        for model in ClubBike.allCases {
            let vertices = mesh(model).vertices
            let fit = model.fit
            for side: Float in [-1, 1] {
                let spindle = vertices.filter {
                    $0.normal.w == 8 && abs($0.y - side * fit.crankLength) < 0.008
                }
                XCTAssertTrue(spindle.contains { side * $0.x >= fit.pedalOffset }, model.rawValue)
                let pedal = vertices.filter { $0.normal.w == (side > 0 ? 11 : 14) }
                XCTAssertTrue(pedal.contains { $0.z < -0.02 }, model.rawValue)
                XCTAssertTrue(pedal.contains { $0.z > 0.02 }, model.rawValue)
            }
        }
    }

    func testChainMovesTowardsTheCrankAndFreewheelsAtRest() {
        for model in ClubBike.allCases {
            let world = matrix_identity_float4x4
            let joints = BikeRunningGear.driveJoints(model, phase: 0.04, bike: world)
            if model == .kubikes || model == .zwiftRide {
                XCTAssertTrue(joints.isEmpty)
                continue
            }
            XCTAssertEqual(joints.count, 9)
            XCTAssertLessThan(joints[1].columns.3.z, 0)
            XCTAssertGreaterThan(joints[model.singleSpeed ? 3 : 7].columns.3.z, 0)
            let stopped = Cyclist.skeleton(world, phase: 0.04, roll: 4, activity: 0, model: model)
            XCTAssertEqual(Array(stopped.suffix(9)), joints)
            let wrapped = BikeRunningGear.driveJoints(model, phase: 0.04 + 2 * .pi, bike: world)
            for (a, b) in zip(joints, wrapped) {
                XCTAssertLessThan(distance(a.columns.3, b.columns.3), 0.00001)
            }
        }
    }

    func testJockeyWheelsTurnInOppositeDirectionsWithChain() {
        let world = matrix_identity_float4x4
        for model in ClubBike.allCases where !model.singleSpeed {
            let joints = BikeRunningGear.driveJoints(model, phase: 0.04, bike: world)
            guard !joints.isEmpty else { continue }
            XCTAssertGreaterThan(joints[4].columns.1.z, 0)
            XCTAssertEqual(joints[4].columns.1.z, -joints[6].columns.1.z, accuracy: 1e-6)
            let vertices = mesh(model).vertices
            for wrap: Int8 in [31,33] {
                XCTAssertTrue(vertices.contains { $0.normal.w == wrap && $0.rgb == 0x141923 })
            }
        }
    }

    func testChainRunsFollowFrameAndSkipEnclosedAndBalanceDrives() {
        for model in ClubBike.allCases {
            let fit = model.fit
            let middle = (fit.rear.z + fit.crank.z) / 2
            let chain = mesh(model).vertices.filter {
                (27...34).contains($0.normal.w) && abs($0.z - middle) < 0.015 && $0.x > 0.04
            }
            if model == .kubikes || model == .zwiftRide {
                XCTAssertTrue(chain.isEmpty, model.rawValue)
            } else {
                XCTAssertTrue(chain.contains { $0.y > fit.crank.y }, model.rawValue)
                XCTAssertTrue(chain.contains { $0.y < fit.crank.y }, model.rawValue)
            }
        }
    }
}

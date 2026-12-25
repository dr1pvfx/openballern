import XCTest
import simd
@testable import OpenZwift

final class CyclistTests: XCTestCase {
    private func point(_ matrix: simd_float4x4, _ local: V3 = .zero) -> V3 {
        let v = matrix * SIMD4<Float>(local,1)
        return V3(v.x,v.y,v.z)
    }

    func testHandsAndCleatsRemainAttachedThroughFullRevolution() {
        var world = spin(0.24,south)*spin(-1.3,up)
        world.columns.3 = SIMD4<Float>(8,3,-7,1)
        for model in ClubBike.allCases {
            let fit = model.fit
            let length = Cyclist.legLengths(fit)
            for step in 0..<32 {
                for effort: Float in [0,0.5,1.6] {
                    let phase = Float(step)*Float.pi/16
                    let transforms = Cyclist.skeleton(world,phase:phase,roll:phase*2.7,
                              activity:effort == 0 ? 0 : 1.6,model:model,effort:effort)
                    func joint(_ i: Int) -> simd_float4x4 { transforms[i-4] }
                    func check(_ actual: V3, _ expected: V3, line: UInt = #line) {
                        XCTAssertLessThan(distance(actual,expected),0.00001,
                            "\(model), phase \(phase), effort \(effort)",line:line)
                    }
                    check(point(joint(6)),point(joint(4),fit.rear))
                    check(point(joint(7)),point(joint(4),fit.front))
                    for i in 0...1 {
                        let side: Float = i == 0 ? 1 : -1
                        let thigh = joint(9+3*i), shin = joint(10+3*i), shoe = joint(11+3*i)
                        let upper = joint(16+3*i), forearm = joint(17+3*i), hand = joint(18+3*i)
                        let pedal = V3(fit.pedalOffset*side,fit.crankLength*side,0)
                        check(point(shoe),point(joint(8),pedal))
                        check(point(thigh,up*length.thigh),point(shin))
                        check(point(joint(22+i)),point(shin))
                        check(point(shin,up*length.shin),point(shoe,Cyclist.ankle))
                        check(point(hand),point(joint(4),fit.grip*V3(side,1,1)))
                        check(point(upper,up*Cyclist.upperArm),point(forearm))
                        check(point(joint(24+i)),point(forearm))
                        check(point(forearm,up*Cyclist.forearm),point(hand,Cyclist.wrist(side)))
                        for bone in [upper,forearm,thigh,shin] {
                            XCTAssertEqual(simd_determinant(bone),1,accuracy:0.0001,
                                "Unexpected stretch on \(model), phase \(phase), effort \(effort)")
                        }
                    }
                }
            }
        }
    }

    func testPelvisCarriesBothHipsAndHeelsRiseDuringRecovery() {
        for body in [RiderBody.standard,RiderBody(height:152,weight:55),RiderBody(height:195,weight:105)] {
            let width = Cyclist.Proportions(body).hip
            var pitches = [Float]()
            for step in 0..<72 {
                let phase = Float(step)*2 * .pi / 72
                let joints = Cyclist.skeleton(matrix_identity_float4x4, phase:phase, roll:0,
                                               activity:1, effort:1.2, body:body)
                let pelvis = joints[22]
                for i in 0...1 {
                    let side: Float = i == 0 ? 1 : -1
                    let root = point(joints[5+3*i])
                    XCTAssertLessThan(distance(root,point(pelvis,east*side*width)),0.00001)
                }
                // Compare heel heights relative to each pedal and the bike's
                // up axis so roll and the circular pedal path cancel out.
                let shoe = joints[7]
                let heel = point(shoe,south*0.15)-point(shoe)
                pitches.append(dot(heel,point(joints[0],up)-point(joints[0])))
            }
            XCTAssertLessThan(abs(pitches[18]),0.008)
            XCTAssertGreaterThan(pitches[54],pitches[18]+0.035)
            XCTAssertGreaterThan(pitches[54],pitches[0])
            for i in pitches.indices {
                XCTAssertLessThan(abs(pitches[i]-pitches[(i+1)%72]),0.004)
            }
        }
    }

    func testStrokeRepeatsEachRevolutionAndMirrorsAtHalfTurns() {
        func pose(_ phase: Float) -> [simd_float4x4] {
            Cyclist.skeleton(matrix_identity_float4x4,phase:phase,roll:0,activity:1,effort:0.9)
        }
        let mirror = V3(-1,1,1)
        for step in 0..<16 {
            let phase = Float(step)*Float.pi/8
            let a = pose(phase), b = pose(phase + .pi), c = pose(phase + 2 * .pi)
            for i in [5,6,7,12,13,14] {
                for sample in [V3.zero,up*0.20,south*0.12] {
                    let p = point(a[i],sample)
                    XCTAssertLessThan(distance(p,point(c[i],sample)),0.00001)
                    XCTAssertLessThan(distance(p*mirror,point(b[i+3],sample)),0.00001)
                }
            }
        }
    }

    func testRiderSurfacesUseValidTransformsAndSharedHingeVertices() {
        for build in RiderKit.Build.allCases {
            var kit = RiderKit()
            kit.build = build
            kit.select(build == .lean ? .kubikes : .terraRace)
            let transforms = Cyclist.skeleton(matrix_identity_float4x4,phase:0,roll:0,activity:0,model:kit.model)
            var mesh = WorldMesh()
            RiderMesh(kit:kit).append(to:&mesh)
            XCTAssertFalse(mesh.vertices.isEmpty)
            XCTAssertEqual(mesh.vertices.count%3,0)
            XCTAssertTrue(mesh.vertices.allSatisfy {
                $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && transforms.indices.contains(Int($0.normal.w)-4)
            })
            // Each vertex on the shared ring belongs to three triangles
            // from each adjacent segment, with no gaps at the hinge.
            for joint: Int8 in 22...25 {
                let seam = mesh.vertices.filter { $0.normal.w == joint }
                let groups = Dictionary(grouping:seam) { V3($0.x,$0.y,$0.z) }
                XCTAssertGreaterThanOrEqual(groups.count,16)
                XCTAssertTrue(groups.values.allSatisfy { $0.count == 6 })
            }
        }
    }

    func testEffortLowersTheChestAndFlexesTheElbowsOnEachFrame() {
        for model in ClubBike.allCases {
            func pose(_ effort: Float) -> (chest: Float, bend: Float) {
                let joints = Cyclist.skeleton(matrix_identity_float4x4, phase:0, roll:0,
                                               activity:0, model:model, effort:effort)
                let arm = point(joints[12],up)-point(joints[12])
                let forearm = point(joints[13],up)-point(joints[13])
                let flexion = acos(dot(arm,forearm)) * 180 / Float.pi
                return (point(joints[1],up * 0.45).y, flexion)
            }
            let relaxed = pose(0), loaded = pose(1.6)
            XCTAssertTrue((25...40).contains(relaxed.bend), "\(model)")
            XCTAssertTrue((50...70).contains(loaded.bend), "\(model)")
            XCTAssertLessThan(loaded.chest,relaxed.chest)
        }
    }
}

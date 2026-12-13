import XCTest
import simd
@testable import OpenZwift

final class RiderAnatomyTests: XCTestCase {
    private let extremes: [RiderBody] = [
        RiderBody(height:120,weight:38,fat:8),
        RiderBody(height:148,weight:115,fat:48),
        RiderBody(height:185,weight:109,fat:11),
        RiderBody(height:225,weight:74,fat:21)
    ]

    private func point(_ matrix: simd_float4x4, _ local: V3 = .zero) -> V3 {
        let v = matrix * SIMD4<Float>(local,1)
        return V3(v.x,v.y,v.z)
    }

    func testEveryFrameFitsShortAndTallRidersThroughTheStroke() {
        for model in ClubBike.allCases {
            let fit = model.fit
            XCTAssertEqual(Cyclist.saddleOffset(fit,body:.standard), .zero)
            for body in extremes {
                let size = Cyclist.Proportions(body)
                let legs = Cyclist.legLengths(fit,body:body)
                let seat = fit.saddle + Cyclist.saddleOffset(fit,body:body)
                XCTAssertGreaterThanOrEqual(seat.y-fit.seat.y,0.05999)
                XCTAssertLessThan(length(cross(seat-fit.seat,fit.saddle-fit.seat)),0.00001)
                for step in 0..<24 {
                    for effort: Float in [0,1.6] {
                        let phase = Float(step)*Float.pi/12
                        let joints = Cyclist.skeleton(matrix_identity_float4x4,phase:phase,roll:0,
                                                     activity:1.6,model:model,effort:effort,body:body)
                        func joint(_ index: Int) -> simd_float4x4 { joints[index-4] }
                        for i in 0...1 {
                            let side: Float = i == 0 ? 1 : -1
                            let upper = joint(16+3*i), lower = joint(17+3*i), hand = joint(18+3*i)
                            let thigh = joint(9+3*i), shin = joint(10+3*i), foot = joint(11+3*i)
                            for bone in [upper,lower,thigh,shin] {
                                XCTAssertEqual(simd_determinant(bone),1,accuracy:0.0001)
                            }
                            let grip = fit.grip*V3(side,1,1)
                            let cleat = V3(fit.pedalOffset*side,fit.crankLength*side,0)
                            XCTAssertLessThan(distance(point(foot),point(joint(8),cleat)),0.00001)
                            XCTAssertLessThan(distance(point(hand),point(joint(4),grip)),0.00001)
                            XCTAssertLessThan(distance(point(thigh,up*legs.thigh),point(shin)),0.00001)
                            XCTAssertLessThan(distance(point(shin,up*legs.shin),point(foot,Cyclist.ankle)),0.00001)
                            let elbow = point(upper,up*Cyclist.upperArm*size.arm)
                            let wrist = point(lower,up*Cyclist.forearm*size.arm)
                            XCTAssertLessThan(distance(elbow,point(lower)),0.00001)
                            XCTAssertLessThan(distance(wrist,point(hand,Cyclist.wrist(side))),0.00001)
                        }
                    }
                }
            }
        }
    }

    func testCompositionChangesTheTailoringWithoutMovingTheBike() {
        let a = RiderBody(height:180,weight:88,fat:12)
        let b = RiderBody(height:180,weight:88,fat:34)
        let lean = RiderMesh(kit:.standard,body:a), soft = RiderMesh(kit:.standard,body:b)
        XCTAssertLessThan(lean.shape.abdomen,soft.shape.abdomen)
        XCTAssertGreaterThan(lean.shape.arm,soft.shape.arm)
        XCTAssertGreaterThan(lean.shape.thigh,soft.shape.thigh)
        XCTAssertEqual(Cyclist.saddleOffset(ClubBike.brff.fit,body:a),
                       Cyclist.saddleOffset(ClubBike.brff.fit,body:b))
        let heavier = RiderMesh(kit:.standard,body:RiderBody(height:180,weight:105,fat:34))
        XCTAssertGreaterThan(heavier.shape.waist,soft.shape.waist)
        var broadKit = RiderKit()
        broadKit.build = .broad
        XCTAssertGreaterThan(RiderMesh(kit:broadKit,body:b).shape.chest,soft.shape.chest)
    }

    func testShoesMeetCliplessAndPlatformPedals() throws {
        let flat = try DesignCatalog.applying(["clubBike":"muellrad"],to:.standard)
        let pedals = ["Look Keo","Shimano SPD-SL","Shimano SPD","Wahoo Speedplay","Race Face Chester"]
        let choices = try pedals.map { try DesignCatalog.applying(["pedals":$0],to:.standard) }
        for kit in [.standard,flat] + choices {
            var gear = WorldMesh()
            BikeRunningGear.append(to:&gear,kit:kit)
            for i: Int8 in 0...1 {
                var shoe = WorldMesh()
                RiderMesh(kit:kit).shoe(&shoe,i)
                let joint: Int8 = 11 + i*3
                XCTAssertTrue(shoe.vertices.allSatisfy { $0.normal.w == joint })
                let pedal = gear.vertices.filter { $0.normal.w == joint }
                let rail = try XCTUnwrap(pedal.map(\.y).max())
                let sole = shoe.vertices.filter { $0.y <= rail }
                XCTAssertTrue(sole.contains { $0.z < -0.02 })
                XCTAssertTrue(sole.contains { $0.z > 0.02 })
                XCTAssertTrue(sole.allSatisfy { $0.y >= 0 })
                if kit == flat || kit.designValue("pedals") == "Race Face Chester" {
                    XCTAssertTrue(sole.contains { abs($0.x) > 0.04 })
                }
            }
        }
    }

    func testStockBodyVertexBudget() {
        var mesh = WorldMesh()
        RiderMesh(kit:.standard).append(to:&mesh)
        XCTAssertLessThan(mesh.vertices.lazy.filter { $0.normal.w != 15 }.count,40_000)
    }

    func testHipBridgeHingeSeamsAndMaterialsSurviveCustomTailoring() throws {
        for (i,body) in extremes.enumerated() {
            let kit = try DesignCatalog.applying([
                "physique":i.isMultiple(of:2) ? "Slim" : "Strong",
                "sleeveLength":"Long","sleeveLogo":"Sun","sockHeight":"Ankle",
                "jerseyName":"FLY","jerseyNumber":"3","printColor":"#BF1564",
                "skinColor":"#123456","clubBike":i.isMultiple(of:2) ? "kubikes" : "brff"
            ], to:.standard)
            var mesh = WorldMesh()
            RiderMesh(kit:kit,body:body).append(to:&mesh)
            let vertices = mesh.vertices.filter { $0.normal.w != 15 }
            XCTAssertTrue(vertices.allSatisfy {
                $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && (5...26).contains($0.normal.w)
            })
            XCTAssertTrue(vertices.contains { $0.rgb == 0x40123456 })
            for joint: Int8 in [5,16,19] {
                XCTAssertTrue(vertices.contains { $0.normal.w == joint && $0.rgb == 0xbf1564 })
            }
            for joint: Int8 in 22...25 {
                let seam = vertices.filter { $0.normal.w == joint }
                let groups = Dictionary(grouping:seam) { V3($0.x,$0.y,$0.z) }
                XCTAssertGreaterThanOrEqual(groups.count,16)
                XCTAssertTrue(groups.values.allSatisfy { $0.count == 6 })
            }
            // Two triangles per segment connect the waist to the pelvis.
            var bridge = 0
            for n in stride(from:0,to:vertices.count,by:3) {
                let joints = vertices[n...n+2].map { $0.normal.w }
                if joints.contains(5) && joints.contains(26) { bridge += 1 }
            }
            XCTAssertEqual(bridge,64)
        }
    }
}

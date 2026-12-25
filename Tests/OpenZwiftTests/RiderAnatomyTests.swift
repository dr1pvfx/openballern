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

    func testSkinDoesNotFoldBackAcrossKneesOrElbows() throws {
        // A connected ring can still turn inside out. Project the two
        // adjacent rows onto each moving joint's bisector and check that
        // they stay on opposite sides, even at the top of the stroke.
        for model: ClubBike in [.terraRace, .kubikes, .muellrad] {
            var kit = RiderKit.standard
            kit.select(model)
            for body in extremes + [.standard] {
                let rider = RiderMesh(kit:kit,body:body)
                var mesh = WorldMesh()
                rider.arm(&mesh,0)
                rider.leg(&mesh,0)
                for (seam,upper) in [(22,9),(24,16)] {
                    var edges = [[V3:Float](),[V3:Float]()]
                    for i in stride(from:0,to:mesh.vertices.count,by:3) {
                        let tri = mesh.vertices[i...i+2]
                        let rim = tri.filter { $0.normal.w == seam }.map { abs($0.y) }
                        guard let extent = rim.max() else { continue }
                        for v in tri where v.normal.w != seam {
                            let side = Int(v.normal.w)-upper
                            guard edges.indices.contains(side) else { return XCTFail("Unexpected joint") }
                            let p = V3(v.x,v.y,v.z)
                            edges[side][p] = max(edges[side][p] ?? 0,extent)
                        }
                    }
                    XCTAssertGreaterThanOrEqual(edges[0].count,16)
                    XCTAssertEqual(edges[0].count,edges[1].count)
                    for step in 0..<24 {
                        let joints = Cyclist.skeleton(matrix_identity_float4x4, phase:Float(step) * .pi / 12,
                                                       roll:0, activity:1.25, model:model, effort:1.6, body:body)
                        let joint = joints[seam-4]
                        let axis = point(joint,up)-point(joint)
                        for side in edges.indices {
                            let bone = joints[upper-4+side]
                            let direction = side == 0 ? -axis : axis
                            let margin = edges[side].map { p, extent in
                                dot(point(bone,p)-point(joint),direction) - extent
                            }
                            XCTAssertGreaterThan(try XCTUnwrap(margin.min()),0.001,
                                                 "\(model), joint \(seam), phase \(step)")
                        }
                    }
                }
            }
        }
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

    func testEachExposedFingerIsClosedAtTheTip() throws {
        for model in ["terraRace","muellrad"] {
            let kit = try DesignCatalog.applying(["clubBike":model,"gloveStyle":"Half"],to:.standard)
            let rider = RiderMesh(kit:kit)
            var mesh = WorldMesh()
            rider.hand(&mesh,0)
            let skin = mesh.vertices.filter { $0.rgb == rider.skin }
            // Each finger is a disk with one boundary at the glove. An
            // uncapped tube instead has Euler characteristic zero.
            var points = [V3:Int]()
            var edges = Set<SIMD2<Int>>()
            for i in stride(from:0,to:skin.count,by:3) {
                let triangle = skin[i...i+2].map { v -> Int in
                    let p = V3(v.x,v.y,v.z)
                    if let id = points[p] { return id }
                    let id = points.count
                    points[p] = id
                    return id
                }
                for j in 0..<3 {
                    let a = triangle[j], b = triangle[(j+1)%3]
                    edges.insert(SIMD2(min(a,b),max(a,b)))
                }
            }
            XCTAssertEqual(points.count - edges.count + skin.count/3,5)
        }
    }

    func testMuscleReliefMirrorsAndFollowsBodyComposition() {
        let row = RiderMesh.Ring(0,50,50)
        let firm = RiderAnatomy(RiderBody(height:180,weight:86,fat:10),kit:.standard)
        let soft = RiderAnatomy(RiderBody(height:180,weight:86,fat:36),kit:.standard)
        for (segment,height,x,z) in [(RiderMesh.Limb.Segment.thigh,0.72,-0.74,0.67),
                                     (.shin,0.38,-0.56,-0.83),(.upperArm,0.55,-0.18,0.98),
                                     (.forearm,0.34,0.86,0.51)] {
            func sample(_ side: Float,_ shape: RiderAnatomy) -> (point: V3, flex: Float) {
                let profile = RiderMesh.Limb(segment,side:side,length:400,definition:shape.definition)
                var section = row
                section.y = Float(height)*400
                return profile.sample(section,side*Float(x),Float(z))
            }
            let right = sample(1,firm), left = sample(-1,firm)
            let softPoint = sample(1,soft)
            XCTAssertEqual(right.point*V3(-1,1,1),left.point)
            XCTAssertEqual(right.flex,left.flex)
            XCTAssertGreaterThan(right.flex,0.7)
            XCTAssertGreaterThan(distance(right.point,softPoint.point),0.0015)
        }
    }

    func testFlexWeightsTaperAwayFromHingesAndContactPoints() throws {
        for body in extremes + [.standard] {
            var mesh = WorldMesh()
            let rider = RiderMesh(kit:.standard,body:body)
            rider.leg(&mesh,0)
            rider.arm(&mesh,0)
            let lengths: [Int8:Float] = [
                9:Cyclist.legLengths(rider.kit.model.fit,body:body).thigh,
                10:Cyclist.legLengths(rider.kit.model.fit,body:body).shin,
                16:Cyclist.upperArm*rider.size.arm,17:Cyclist.forearm*rider.size.arm
            ]
            // A packed unit normal has length 124...126. Only shorter
            // vectors are displaced by the vertex shader.
            var moving = Set<Int8>()
            for v in mesh.vertices {
                let n = v.normal
                let magnitude = length(V3(Float(n.x),Float(n.y),Float(n.z)))
                guard magnitude < 124 else { continue }
                XCTAssertGreaterThan(magnitude,72)
                let span = try XCTUnwrap(lengths[n.w])
                XCTAssertTrue((0.07...0.90).contains(v.y/span))
                moving.insert(n.w)
            }
            XCTAssertEqual(moving,Set(lengths.keys))
        }
    }

    func testParkedMirrorSharingTheThighIndexHasNoFlexWeights() {
        for body in TrafficCar.Body.allCases {
            let car = TrafficCar(body:body,paint:0xff7813).mesh(parked:true)
            let mirror = car.vertices.filter { $0.normal.w == 9 }
            XCTAssertFalse(mirror.isEmpty)
            for vertex in mirror {
                let n = vertex.normal
                XCTAssertGreaterThanOrEqual(length(V3(Float(n.x),Float(n.y),Float(n.z))),124)
            }
        }
    }

    func testEachSeatEdgeJoinsTwoPanels() {
        for body in extremes + [.standard] {
            var mesh = WorldMesh()
            let rider = RiderMesh(kit:.standard,body:body)
            rider.append(to:&mesh)
            var edges = [Set<V3>:Int]()
            for i in stride(from:0,to:mesh.vertices.count,by:3) {
                let v = mesh.vertices[i...i+2].filter { $0.normal.w == 26 }
                guard v.count >= 2 else { continue }
                let points = v.map { V3($0.x,$0.y,$0.z) }
                for j in points.indices {
                    for k in points.indices where k > j {
                        edges[Set([points[j],points[k]]),default:0] += 1
                    }
                }
            }
            // Every hip and saddle edge appears once on each side of the
            // join. Check actual positions, including the shared gusset.
            for side: Float in [-1,1] {
                let rim = (0..<20).map { rider.bibEdge($0,side).0 }
                for j in rim.indices {
                    XCTAssertEqual(edges[Set([rim[j],rim[(j+1)%rim.count]])],2)
                }
            }
        }
    }

    func testBothSleevesShareTheJerseyBoundary() throws {
        for sleeve in ["Cap","Long"] {
            let kit = try DesignCatalog.applying(["sleeveLength":sleeve],to:.standard)
            var mesh = WorldMesh()
            RiderMesh(kit:kit).append(to:&mesh)
            var joins = [Int8:Set<V3>]()
            var edges = [Set<V3>:Int]()
            for i in stride(from:0,to:mesh.vertices.count,by:3) {
                let triangle = mesh.vertices[i...i+2]
                let chest = triangle.filter { $0.normal.w == 5 }.map { V3($0.x,$0.y,$0.z) }
                guard !chest.isEmpty else { continue }
                if let arm = triangle.first(where: { [16,19].contains($0.normal.w) }) {
                    joins[arm.normal.w,default:[]].formUnion(chest)
                }
                for j in chest.indices {
                    for k in chest.indices where k > j {
                        edges[Set([chest[j],chest[k]]),default:0] += 1
                    }
                }
            }
            for arm: Int8 in [16,19] {
                let rim = try XCTUnwrap(joins[arm])
                XCTAssertEqual(rim.count,18)
                let shared = edges.filter { $0.key.isSubset(of:rim) }
                XCTAssertEqual(shared.count,18)
                XCTAssertTrue(shared.values.allSatisfy { $0 == 2 })
            }
        }
    }

    func testHumanProfilesStayWithinTheirAnatomicalBounds() {
        for base in [RiderBase.upperArm,.forearm,.thigh,.shin] {
            var last: Float = 0
            for row in base.sections {
                XCTAssertEqual(row.count,21)
                XCTAssertGreaterThan(row[0],last)
                XCTAssertTrue(row.dropFirst().allSatisfy { (15...120).contains($0) })
                last = row[0]
            }
        }
        let arm = RiderBase.upperArm.radius(0.5,lateral:1,anterior:0)
        let wrist = RiderBase.forearm.radius(0.98,lateral:1,anterior:0)
        XCTAssertGreaterThan(arm,1.8*wrist)
        XCTAssertLessThan(arm,2.6*wrist)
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

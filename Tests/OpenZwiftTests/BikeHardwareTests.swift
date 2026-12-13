import XCTest
import simd
@testable import OpenZwift

final class BikeHardwareTests: XCTestCase {
    func testCassetteProgressionsCountAndChainline() throws {
        for (name,count,large,small) in [("11s · 11–30",11,30,11),("12s · 11–34",12,34,11),
                                         ("12s · 10–44",12,44,10),("13s · 10–46",13,46,10)] {
            let kit = try DesignCatalog.applying(["cassette":name],to:.standard)
            let stack = BikeTransmission.Stack(kit)
            for active in [21,25] {
                let teeth = (0..<stack.count).map { stack.teeth($0,active:active) }
                XCTAssertEqual(teeth.count,count)
                XCTAssertEqual(teeth.first,large)
                XCTAssertEqual(teeth.last,small)
                XCTAssertEqual(teeth[stack.engagedIndex(active:active)],active)
                XCTAssertTrue(zip(teeth,teeth.dropFirst()).allSatisfy { $0 > $1 })
            }
        }
    }

    func testSeatAndLuggageTravelWithoutMovingWheelsOrPedals() throws {
        func points(_ mesh: WorldMesh, matching color: UInt32) -> [V3] {
            mesh.vertices.compactMap { $0.rgb == color ? V3($0.x,$0.y,$0.z) : nil }
        }
        for model in [ClubBike.retro,.brff,.terraRace,.kubikes,.zwiftRide] {
            var kit = RiderKit.standard
            kit.select(model)
            kit = try DesignCatalog.applying(["saddleColor":"#7619AE","bag":"Saddle roll",
                                              "bagColor":"#B65613"],to:kit)
            var standard = WorldMesh()
            BikeMesh.append(to:&standard,kit:kit)
            for cm in [123.0,222.0] {
                let body = RiderBody(height:cm,weight:75)
                let offset = Cyclist.saddleOffset(model.fit,body:body)
                var mesh = WorldMesh()
                BikeMesh.append(to:&mesh,kit:kit,body:body)
                XCTAssertEqual(offset.x,0)
                XCTAssertGreaterThanOrEqual((model.fit.saddle+offset-model.fit.seat).y,0.0599)
                for color: UInt32 in [0x7619ae,0xb65613] {
                    let before = points(standard,matching:color)
                    let after = points(mesh,matching:color)
                    XCTAssertFalse(before.isEmpty)
                    XCTAssertEqual(before.count,after.count)
                    XCTAssertTrue(zip(before,after).allSatisfy { distance($0+offset,$1) < 0.00001 })
                }
                let fixed = standard.vertices.filter { $0.normal.w != 4 }
                XCTAssertTrue(fixed.elementsEqual(mesh.vertices.filter { $0.normal.w != 4 }) {
                    $0.x == $1.x && $0.y == $1.y && $0.z == $1.z && $0.normal == $1.normal
                })
            }
        }
    }

    func testGroupSpecificHardwareUsesFixedAndRotatingJoints() throws {
        var base = RiderKit.standard
        base.select(.terraRace)
        let axle = base.model.fit.rear+east*0.049
        let guide = axle+V3(0,-0.087,0.023)
        let tension = guide+V3(0,-0.092,-0.034)
        var variants = Set<[V3]>()
        for group in BikeGroupset.catalog {
            let kit = try DesignCatalog.applying(["groupset":group.name,"crankColor":"#79A330",
                                                  "cassetteColor":"#467AE1"],to:base)
            var parts = WorldMesh()
            parts.joint = 4
            BikeTransmission.rear(&parts,kit,axle:axle,guide:guide,tension:tension)
            XCTAssertEqual(parts.joint, 4)
            let hardware = Dictionary(grouping: parts.vertices) { $0.normal.w }
            XCTAssertEqual(Set(hardware.keys), [4,31,33])
            for (wrap, center): (Int8,V3) in [(31,guide),(33,tension)] {
                let pulley = try XCTUnwrap(hardware[wrap])
                // Only the two toothed wheels spin. The cage and bolts
                // remain attached to the fixed rear mechanism.
                XCTAssertTrue(pulley.allSatisfy {
                    let distance = hypot($0.y-center.y, $0.z-center.z)
                    return (0.0059...0.0251).contains(distance) && abs($0.x-center.x-0.002) < 0.00001
                })
                let fixed = try XCTUnwrap(hardware[4])
                XCTAssertTrue(fixed.contains { hypot($0.y-center.y,$0.z-center.z) < 0.005 })
            }
            variants.insert(parts.vertices.map { V3($0.x,$0.y,$0.z) })
            var full = WorldMesh()
            BikeRunningGear.append(to:&full,kit:kit)
            XCTAssertTrue(full.vertices.contains { $0.normal.w == 8 && $0.rgb == 0x79a330 })
            XCTAssertTrue(full.vertices.contains { $0.normal.w == 35 && $0.rgb == 0x467ae1 })
            XCTAssertTrue(full.vertices.contains { $0.rgb >> 24 == 16 })
            XCTAssertTrue(full.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
        XCTAssertGreaterThanOrEqual(variants.count,6)
    }
}

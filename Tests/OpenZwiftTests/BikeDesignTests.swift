import XCTest
import simd
@testable import OpenZwift

final class BikeDesignTests: XCTestCase {
    private func render(_ kit: RiderKit,gearOnly: Bool = false) -> [WorldVertex] {
        var mesh = WorldMesh()
        if gearOnly { BikeRunningGear.append(to:&mesh,kit:kit) }
        else { BikeMesh.append(to:&mesh,kit:kit) }
        return mesh.vertices
    }

    private func identical(_ a: [WorldVertex],_ b: [WorldVertex]) -> Bool {
        a.elementsEqual(b) {
            $0.x == $1.x && $0.y == $1.y && $0.z == $1.z && $0.rgb == $1.rgb && $0.normal == $1.normal
        }
    }

    func testEachBikeControlChangesActualMeshAndResetsCleanly() throws {
        let fields = DesignCatalog.bikeFields
        XCTAssertEqual(Set(fields.map(\.key)).count,fields.count)
        let base = RiderKit.standard
        let reference = render(base)
        for field in fields {
            let value: String
            switch field.kind {
            case .choice:
                let options = field.options
                XCTAssertEqual(Set(options).count,options.count)
                value = field.key == "seatpost" ? "Aero" : try XCTUnwrap(options.first)
            case .color: value = "#64EB17"
            case .text: value = "CYCLE"
            case .logo: value = KitDecal.openballern
            }
            let kit = try DesignCatalog.applying([field.key:value],to:base)
            let mesh = render(kit)
            XCTAssertFalse(identical(reference,mesh),"Invisible control \(field.key)")
            XCTAssertEqual(mesh.count%3,0)
            let reset = try DesignCatalog.applying([field.key:""],to:kit)
            XCTAssertEqual(reset,base)
        }
    }

    func testIndependentFrontAndRearWheelsWithCurvedLabels() throws {
        let base = RiderKit.standard
        let front = try DesignCatalog.applying(["frontWheel":"ENVE SES 6.7"],to:base)
        let rear = try DesignCatalog.applying(["rearWheel":"Zipp 858"],to:base)
        let stock = render(base,gearOnly:true)
        let a = render(front,gearOnly:true), b = render(rear,gearOnly:true)
        for joint: Int8 in [6,7] {
            let original = stock.filter { $0.normal.w == joint }
            XCTAssertEqual(identical(original,a.filter { $0.normal.w == joint }),joint == 6)
            XCTAssertEqual(identical(original,b.filter { $0.normal.w == joint }),joint == 7)
        }
        let mixed = try DesignCatalog.applying(["rearWheel":"Zipp 858","rimDecalColor":"#03FF49"],to:front)
        let result = render(mixed,gearOnly:true)
        for joint: Int8 in [6,7] {
            let labels = result.filter { $0.normal.w == joint && $0.rgb == 0x03ff49 }
            XCTAssertGreaterThan(labels.filter { $0.x > 0 }.count,100)
            XCTAssertGreaterThan(labels.filter { $0.x < 0 }.count,100)
            XCTAssertTrue(labels.allSatisfy { hypot($0.y,$0.z) < mixed.model.fit.wheelRadius })
        }
        XCTAssertThrowsError(try DesignCatalog.applying(["frontWheel":"Zipp Super-9"],to:base))
    }

    func testIndividualWordmarksOverrideTheSharedText() throws {
        let shared = try DesignCatalog.applying(["rimName":"NIGHT SHIFT","groupsetName":"NIGHT SHIFT"],to:.standard)
        let baseline = render(shared,gearOnly:true)
        let joints: [(String,Int8)] = [("frontRimName",7),("rearRimName",6),("crankName",8),("derailleurName",4)]
        for (key,joint) in joints {
            let custom = try DesignCatalog.applying([key:"FAST CLUB"],to:shared)
            let result = render(custom,gearOnly:true)
            XCTAssertFalse(identical(baseline.filter { $0.normal.w == joint },result.filter { $0.normal.w == joint }),key)
            XCTAssertTrue(identical(baseline.filter { $0.normal.w != joint },result.filter { $0.normal.w != joint }),key)
            let reset = try DesignCatalog.applying([key:""],to:custom)
            XCTAssertTrue(identical(baseline,render(reset,gearOnly:true)),key)
        }
    }

    func testDesignerBuildsKeepWheelAndChainContactGeometry() throws {
        for (i,rim) in BikeRim.catalog.enumerated() {
            var base = RiderKit.standard
            let model = ClubBike.allCases[i%ClubBike.allCases.count]
            base.select(model)
            let tyre = BikeTyre.catalog[i%BikeTyre.catalog.count]
            let group = BikeGroupset.catalog[i%BikeGroupset.catalog.count]
            let kit = try DesignCatalog.applying([
                "rearWheel":rim.name, "frontWheel":rim.disc ? "HED H3" : rim.name,
                "tyres":tyre.name,"groupset":group.name,"spokes":"Carbon 16",
                "brakes":i.isMultiple(of:2) ? "V-brake" : "Disc 180",
                "chainColor":"#F92AEC"
            ],to:base)
            let mesh = render(kit,gearOnly:true)
            XCTAssertTrue(mesh.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            for joint: Int8 in [6,7] {
                let radius = mesh.lazy.filter { $0.normal.w == joint }.map { hypot($0.y,$0.z) }.max()
                XCTAssertEqual(try XCTUnwrap(radius),model.fit.wheelRadius,accuracy:0.00001)
            }
            guard model != .kubikes && model != .zwiftRide else { continue }
            let chain = mesh.filter { (27...34).contains($0.normal.w) }
            XCTAssertTrue(chain.contains { $0.rgb == 0xf92aec })
            let original = render(base,gearOnly:true).filter { (27...34).contains($0.normal.w) }
            XCTAssertTrue(chain.elementsEqual(original) {
                $0.x == $1.x && $0.y == $1.y && $0.z == $1.z && $0.normal == $1.normal
            })
        }
    }

    func testCustomPaintSuppressesAndRestoresStockGradient() throws {
        let original = RiderKit.standard
        let custom = try DesignCatalog.applying(["frameColor":"#0371FC"],to:original)
        let painted = render(custom)
        XCTAssertTrue(painted.contains { $0.rgb == 0x0371fc })
        XCTAssertFalse(painted.contains { $0.rgb == 0x542597 })
        let reset = try DesignCatalog.applying(["frameColor":""],to:custom)
        XCTAssertTrue(identical(render(reset),render(original)))
    }
}

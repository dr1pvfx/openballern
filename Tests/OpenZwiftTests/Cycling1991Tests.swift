import Foundation
import XCTest
@testable import OpenZwift

final class Cycling1991Tests: XCTestCase {
    private let set = RiderKit.cycling1991Look

    func testIndependentUnlocksAndSharing() throws {
        for selection in [set, ["pattern": "1991 Cycling"], ["catalogueBike": "cycling1991"]] {
            let kit = try DesignCatalog.applying(selection, to: .starter)
            XCTAssertFalse(kit.isUnlocked(at: 66))
            XCTAssertTrue(kit.isUnlocked(at: 67))
            let wire = try XCTUnwrap(SharedDesign.encode(kit))
            XCTAssertEqual(SharedDesign.decode(wire, bike: kit.model.id), kit)
            XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: JSONEncoder().encode(kit)), kit)
        }
        let rewards = RiderKit.unlocks(at: 67)
        XCTAssertTrue(rewards.contains("1991 Cycling"))
        XCTAssertTrue(rewards.contains("1991 Cycling jersey"))
    }

    func testStockBuildAndJerseyReplacement() throws {
        let custom = try DesignCatalog.applying(["jerseyPattern": "Pulse", "jerseyColor": "#AA5577",
            "hair": "Curls", "frameColor": "#EEFFCC"], to: .standard)
        var kit = try DesignCatalog.applying(set, to: custom)
        XCTAssertEqual(kit.designValue("hair"), "Curls")
        XCTAssertEqual(kit.jerseyRGB, 0x202126)
        XCTAssertEqual(kit.paintRGB, 0x202126)
        XCTAssertTrue(kit.stockBike)
        XCTAssertEqual(kit.designRGB("helmetColor"), kit.paintRGB)
        XCTAssertEqual(kit.designRGB("helmetTrim"), kit.designRGB("graphicColor"))
        XCTAssertEqual(kit.designerRim(rear: false)?.blades, 3)
        XCTAssertEqual(kit.designerRim(rear: true)?.name, "Halvik Deep 60/90")
        XCTAssertEqual(kit.designerGroupset?.model, .blue)
        for (key, value) in CatalogueBike.cycling1991.stockParts {
            let field = try XCTUnwrap(DesignCatalog.bikeFields.first { $0.key == key })
            XCTAssertEqual(try field.validated(value), value)
        }
        kit.select(.huso)
        XCTAssertEqual(kit.requiredLevel, 67)
        XCTAssertNil(kit.designValue("rimName"))
        let changed = try DesignCatalog.applying(["jerseyPattern": "Prism"], to: kit)
        XCTAssertEqual(changed.requiredLevel, 1)
        XCTAssertEqual(changed.jerseyRGB, changed.jersey.rgb)
    }

    func testPrintsFollowTheTorsoSleevesAndFork() throws {
        let kit = try DesignCatalog.applying(set, to: .starter)
        let vertices = Cyclist.mesh(kit: kit).vertices
        XCTAssertTrue(vertices.contains { $0.normal.w == 5 && $0.z > 0 && $0.rgb == 0x39ff14 })
        XCTAssertTrue(vertices.contains { $0.normal.w == 5 && $0.z < 0 && $0.rgb == 0xf7f8fb })
        for joint: Int8 in [4,16,19] {
            XCTAssertTrue(vertices.contains { $0.normal.w == joint && $0.rgb == 0xe7eaf0 })
        }
    }
}

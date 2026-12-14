import XCTest
import simd
@testable import OpenZwift

final class BikeCosmeticUpgradeTests: XCTestCase {
    func testCosmeticsShareAndStayAvailableWithoutChangingEquippedHardware() throws {
        var bike = RiderKit.standard
        bike.select(.ballern67)
        let stock = try DesignCatalog.applying(["guards": "Full"], to: bike)
        let upgrades = [
            "underglow": "Mint", "wirelessChain": "Equipped", "kidTrailer": "Equipped",
            "poolNoodle": "Equipped", "mudguardLook": "Hidden", "singleSpeedLook": "Equipped",
            "noBrakeLook": "Equipped"
        ]
        let kit = try DesignCatalog.applying(upgrades, to: stock)
        XCTAssertEqual(BikePhysics(kit: kit), BikePhysics(kit: stock))
        XCTAssertEqual(kit.designValue("guards"), "Full")
        XCTAssertEqual(kit.designValue("brakes"), stock.designValue("brakes"))
        XCTAssertEqual(kit.designValue("groupset"), stock.designValue("groupset"))
        XCTAssertEqual(kit.catalogueBike, stock.catalogueBike)

        let payload = try XCTUnwrap(SharedDesign.encode(kit))
        let decoded = try XCTUnwrap(SharedDesign.decode(payload, bike: kit.model.rawValue))
        for (key, value) in upgrades {
            let field = try XCTUnwrap(DesignCatalog.bikeFields.first { $0.key == key })
            XCTAssertLessThanOrEqual(kit.partLevel(field, value: value), 1)
            XCTAssertEqual(decoded.designValue(key), value)
        }
    }

    func testWirelessChainSingleSpeedAndBrakelessLooksRemoveTheirOwnGeometry() throws {
        let settings = ["brakes": "Disc 160", "brakeColor": "#083CFA", "chainColor": "#F92AEC"]
        func render(_ overrides: [String: String] = [:]) throws -> [WorldVertex] {
            let kit = try DesignCatalog.applying(settings.merging(overrides) { _, override in override }, to: .standard)
            var mesh = WorldMesh()
            BikeMesh.append(to: &mesh, kit: kit)
            return mesh.vertices
        }

        let stock = try render()
        let wireless = try render(["wirelessChain": "Equipped"])
        let single = try render(["singleSpeedLook": "Equipped"])
        let noBrakes = try render(["noBrakeLook": "Equipped"])
        XCTAssertTrue(stock.contains { $0.rgb == 0xf92aec && $0.normal.w == 27 })
        XCTAssertFalse(wireless.contains { $0.rgb == 0xf92aec })
        XCTAssertTrue(wireless.contains { $0.normal.w == 33 })
        XCTAssertTrue(single.contains { $0.rgb == 0xf92aec && $0.normal.w == 4 })
        XCTAssertFalse(single.contains { $0.normal.w == 33 })
        XCTAssertTrue(stock.contains { $0.rgb == 0x083cfa })
        XCTAssertFalse(noBrakes.contains { $0.rgb == 0x083cfa })
        for joint: Int8 in [6, 7] {
            XCTAssertTrue(noBrakes.contains { $0.normal.w == joint })
        }
    }

    func testExtendedAccessoriesHaveLifeSizeGeometryAndMorePreviewRoom() throws {
        let kit = try DesignCatalog.applying(["kidTrailer": "Equipped", "poolNoodle": "Equipped"], to: .standard)
        let fit = kit.model.fit
        let cosmetics = BikeCosmetics(kit: kit)
        var mesh = WorldMesh()
        BikeMesh.cosmeticAccessories(&mesh, kit: kit)
        let noodle = mesh.vertices.filter { $0.rgb == 0xff6859 }
        let noodleWidth = try XCTUnwrap(noodle.map(\.x).max()) - XCTUnwrap(noodle.map(\.x).min())
        XCTAssertEqual(noodleWidth, 1.5, accuracy: 0.001)
        XCTAssertTrue(mesh.vertices.contains { $0.rgb == 0xff512a && $0.z > fit.rear.z + 1 && $0.y > 1 })

        let pose = [matrix_identity_float4x4]
        let stock = StudioFocus.full.shot(bikeOnly: true, fit: fit, skeleton: pose, angle: 0)
        let extended = StudioFocus.full.shot(bikeOnly: true, fit: fit, skeleton: pose, angle: 0, cosmetics: cosmetics)
        XCTAssertGreaterThan(extended.halfWidth, stock.halfWidth)
        XCTAssertLessThan(extended.target.x, stock.target.x)
    }
}

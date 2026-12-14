import XCTest
@testable import OpenZwift

final class ClubBikeTests: XCTestCase {
    func testEveryBonusBikeCanBeEquippedOnDayOne() throws {
        XCTAssertEqual(ClubBike.allCases.count, 14)
        XCTAssertEqual(Set(ClubBike.allCases.map(\.name)).count, 14)
        var kit = RiderKit()
        kit.jersey = .pearl
        kit.skin = .bronze
        for model in ClubBike.allCases {
            kit.frame = .gold
            kit.bike = .chrono
            kit.wheels = .disc
            kit.factoryPaint = false
            kit.factoryWheels = false
            kit.select(model, bonus: true)
            XCTAssertTrue(kit.isUnlocked(at: 1), model.name)
            XCTAssertEqual(kit.model, model)
            XCTAssertEqual(kit.bonusBike, model)
            XCTAssertEqual(kit.bikeName, model.name)
            XCTAssertTrue(kit.stockBike)
            XCTAssertEqual(kit.paintRGB, model.paint)
            XCTAssertNil(kit.customWheels)
            XCTAssertEqual(kit.skin, .bronze)
            XCTAssertEqual(kit.jersey, .pearl)
            let data = try JSONEncoder().encode(kit)
            XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: data), kit)
        }
    }

    func testBonusSelectionRoundTripsThroughDesignerAndRestoresStock() throws {
        let draft = try DesignCatalog.applying(["bonusBike": ClubBike.brff.rawValue, "frameColor": "#143256"], to: .starter)
        XCTAssertEqual(draft.bonusBike, .brff)
        XCTAssertNil(draft.catalogueBike)
        XCTAssertEqual(draft.paintRGB, 0x143256)
        let encoded = try XCTUnwrap(SharedDesign.encode(draft))
        XCTAssertEqual(SharedDesign.decode(encoded, bike: draft.model.rawValue), draft)

        var restored = draft
        restored.restoreStockBike()
        XCTAssertTrue(restored.stockBike)
        XCTAssertEqual(restored.bonusBike, .brff)
        XCTAssertEqual(restored.paintRGB, ClubBike.brff.paint)

        restored.select(.brff)
        XCTAssertNil(restored.bonusBike)
        XCTAssertEqual(restored.bikeName, "Custom bike")
        restored.select(.brff, bonus: true)
        restored.select(.colnavaJ1RS)
        XCTAssertNil(restored.bonusBike)
        XCTAssertFalse(restored.isUnlocked(at: 1))
    }

    func testOldKitKeepsItsPaintAndWheels() throws {
        let data = try JSONEncoder().encode(RiderKit(frame: .violet, bike: .aero, wheels: .tri))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("clubBike"))
        XCTAssertFalse(json.contains("factory"))
        let kit = try JSONDecoder().decode(RiderKit.self, from: data)
        XCTAssertEqual(kit.model, .terraRace)
        XCTAssertNil(kit.bonusBike)
        XCTAssertEqual(kit.paintRGB, RiderKit.Finish.violet.rgb)
        XCTAssertEqual(kit.customWheels, .tri)
        XCTAssertFalse(kit.stockBike)
    }

    @MainActor
    func testBikeFollowsTheLocalRiderAndSurvivesReload() throws {
        let game = Game(previewOnly: true)
        let first = game.library.rider.id
        var kit = RiderKit.standard
        kit.select(.intec, bonus: true)
        XCTAssertTrue(game.saveKit(kit))
        game.saveRider(Rider(name: "Other"))
        kit.select(.brff)
        game.saveKit(kit)
        let saved = try JSONEncoder().encode(game.library)
        let restored = try JSONDecoder().decode(Library.self, from: saved)
        let other = Game(previewOnly: true, previewLibrary: restored)
        XCTAssertEqual(other.ride.rider.kit?.model, .brff)
        XCTAssertNil(other.ride.rider.kit?.bonusBike)
        other.saveRider(try XCTUnwrap(restored.riders.first { $0.id == first }))
        XCTAssertEqual(other.ride.rider.kit?.model, .intec)
        XCTAssertEqual(other.library.rider.kit?.model, .intec)
        XCTAssertEqual(other.library.rider.kit?.bonusBike, .intec)
        XCTAssertEqual(other.library.rider.kit?.bikeName, ClubBike.intec.name)
    }

    @MainActor
    func testBikeShortcutAndRideCameraCycle() {
        let game = Game(previewOnly: true)
        game.openCareer(.garage, showBikes: true)
        XCTAssertTrue(game.showBikes)
        XCTAssertEqual(game.careerTab, .garage)
        game.close()
        game.openCareer(.garage)
        XCTAssertFalse(game.showBikes)
        game.close()
        for next in [1, 2, 4, 0] {
            game.nextCamera()
            XCTAssertEqual(game.camera, next)
        }
    }
}

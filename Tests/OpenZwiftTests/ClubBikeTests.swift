import XCTest
@testable import OpenZwift

final class ClubBikeTests: XCTestCase {
    func testEveryStockBikeCanBeEquippedOnDayOne() throws {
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
            kit.select(model)
            XCTAssertTrue(kit.isUnlocked(at: 1), model.name)
            XCTAssertEqual(kit.model, model)
            XCTAssertTrue(kit.stockBike)
            XCTAssertEqual(kit.paintRGB, model.paint)
            XCTAssertNil(kit.customWheels)
            XCTAssertEqual(kit.skin, .bronze)
            XCTAssertEqual(kit.jersey, .pearl)
            let data = try JSONEncoder().encode(kit)
            XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: data), kit)
        }
    }

    func testOldKitKeepsItsPaintAndWheels() throws {
        let data = try JSONEncoder().encode(RiderKit(frame: .violet, bike: .aero, wheels: .tri))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("clubBike"))
        XCTAssertFalse(json.contains("factory"))
        let kit = try JSONDecoder().decode(RiderKit.self, from: data)
        XCTAssertEqual(kit.model, .terraRace)
        XCTAssertEqual(kit.paintRGB, RiderKit.Finish.violet.rgb)
        XCTAssertEqual(kit.customWheels, .tri)
        XCTAssertFalse(kit.stockBike)
    }

    @MainActor
    func testBikeFollowsTheLocalRiderAndSurvivesReload() throws {
        let game = Game(previewOnly: true)
        let first = game.library.rider.id
        var kit = RiderKit.standard
        kit.select(.intec)
        game.saveKit(kit)
        game.saveRider(Rider(name: "Other"))
        kit.select(.brff)
        game.saveKit(kit)
        let saved = try JSONEncoder().encode(game.library)
        let restored = try JSONDecoder().decode(Library.self, from: saved)
        let other = Game(previewOnly: true, previewLibrary: restored)
        XCTAssertEqual(other.ride.rider.kit?.model, .brff)
        other.saveRider(try XCTUnwrap(restored.riders.first { $0.id == first }))
        XCTAssertEqual(other.ride.rider.kit?.model, .intec)
        XCTAssertEqual(other.library.rider.kit?.model, .intec)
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

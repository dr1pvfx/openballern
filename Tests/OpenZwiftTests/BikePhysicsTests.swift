import XCTest
@testable import OpenZwift

final class BikePhysicsTests: XCTestCase {
    private func build(_ model: ClubBike, _ changes: [String: String] = [:]) throws -> BikePhysics {
        var kit = RiderKit.standard
        kit.select(model)
        return BikePhysics(kit: try DesignCatalog.applying(changes, to: kit))
    }

    func testEveryStockBikeAndTyreCombinationIsUsable() throws {
        for model in ClubBike.allCases {
            for name in [""] + BikeTyre.catalog.map(\.name) {
                let bike = try build(model, ["tyres": name])
                XCTAssertTrue((6...20).contains(bike.mass), model.rawValue)
                XCTAssertTrue((0.7...2.6).contains(bike.rotatingMass), model.rawValue)
                XCTAssertTrue((0.95...1).contains(bike.efficiency))
                XCTAssertGreaterThan(bike.rolling(on: .paved), 0)
                XCTAssertLessThan(bike.rolling(on: .paved), bike.rolling(on: .hardpack))
                XCTAssertLessThan(bike.rolling(on: .hardpack), bike.rolling(on: .loose))
                XCTAssertLessThan(bike.rolling(on: .loose), 0.05)
            }
        }
        XCTAssertGreaterThan(try build(.intec).mass, try build(.brff).mass)
        XCTAssertGreaterThan(try build(.retro).mass, try build(.huso).mass)
    }

    func testTyreTradeoffAndNoBrandBonus() throws {
        let road = try build(.terraRace, ["tyres": "Continental GP 5000"])
        let gravel = try build(.terraRace, ["tyres": "Maxxis Rambler"])
        XCTAssertLessThan(road.mass, gravel.mass)
        XCTAssertLessThan(road.rotatingMass, gravel.rotatingMass)
        XCTAssertLessThan(road.rolling(on: .paved), gravel.rolling(on: .paved))
        XCTAssertGreaterThan(road.rolling(on: .hardpack), gravel.rolling(on: .hardpack))
        XCTAssertGreaterThan(road.rolling(on: .loose), gravel.rolling(on: .loose))
        let restyled = try build(.terraRace, ["tyres": "Michelin Power", "frameColor": "#123456",
                                             "groupset": "SRAM RED AXS", "rimName": "FAST"])
        XCTAssertEqual(road, restyled)
        // A 1x crank with a cassette still has a derailleur.
        XCTAssertEqual(road.efficiency, try build(.terraRace, ["groupset": "Shimano GRX"]).efficiency)
        XCTAssertLessThan(road.efficiency, try build(.muellrad).efficiency)
    }

    func testMeasuredWidthDoesNotSelectKnobbyTread() throws {
        XCTAssertEqual(try build(.terraRace).rolling(on: .paved), 0.0055)
        for width in [37, 38, 42, 44, 49, 55] {
            let fit = ["topTubeName": "@\(width)mm/170mm/9500g"]
            let measured = try build(.terraRace, fit)
            XCTAssertEqual(measured.rolling(on: .paved), 0.005)
            let smooth = try build(.terraRace, fit.merging(["tyres": "Veldran Road 28"]) { _, new in new })
            XCTAssertEqual(measured, smooth)
        }
        let fit = ["topTubeName": "@44mm/170mm/9500g", "tyreName": "Durvek Ridge 45"]
        XCTAssertEqual(try build(.terraRace, fit).rolling(on: .paved), 0.005)
        let knobby = try build(.terraRace, ["topTubeName": "@44mm/170mm/9500g", "tyres": "Torven Gravel 42"])
        XCTAssertEqual(knobby.rolling(on: .paved), 0.0065)
    }

    func testStockLoadAndGearAffectCarriedMassOnly() throws {
        let stock = try build(.terraRace)
        let explicit = try build(.terraRace, ["bottles": "Double", "bag": "Saddle roll", "computer": "Garmin Edge"])
        XCTAssertEqual(stock, explicit)
        let stripped = try build(.terraRace, ["bottles": "None", "bag": "None", "computer": "None"])
        XCTAssertEqual(stock.mass - stripped.mass, 1.55, accuracy: 1e-8)
        XCTAssertEqual(stock.rotatingMass, stripped.rotatingMass)
        XCTAssertEqual(stock.rolling(on: .paved), stripped.rolling(on: .paved))
    }

    func testIndependentWheelDeltasAndLegacyWheelsets() throws {
        let stock = try build(.terraRace)
        let front = try build(.terraRace, ["frontWheel": "ENVE SES 6.7"])
        let rear = try build(.terraRace, ["rearWheel": "Zipp Super-9"])
        let both = try build(.terraRace, ["frontWheel": "ENVE SES 6.7", "rearWheel": "Zipp Super-9"])
        XCTAssertGreaterThan(front.mass, stock.mass)
        XCTAssertGreaterThan(rear.rotatingMass, stock.rotatingMass)
        XCTAssertEqual(both.mass, front.mass + rear.mass - stock.mass, accuracy: 1e-8)
        XCTAssertEqual(both.rotatingMass, front.rotatingMass + rear.rotatingMass - stock.rotatingMass, accuracy: 1e-8)
        var kit = RiderKit.standard
        kit.factoryWheels = false
        kit.wheels = .light
        let light = BikePhysics(kit: kit)
        kit.wheels = .disc
        let disc = BikePhysics(kit: kit)
        XCTAssertGreaterThan(disc.mass, light.mass)
        XCTAssertGreaterThan(disc.rotatingMass, light.rotatingMass)
        XCTAssertLessThan(disc.rotatingMass - light.rotatingMass, disc.mass - light.mass)
        kit.select(.terraRace)
        XCTAssertEqual(BikePhysics(kit: kit), stock)
    }
}

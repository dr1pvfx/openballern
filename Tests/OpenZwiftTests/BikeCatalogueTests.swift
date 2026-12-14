import Foundation
import XCTest
@testable import OpenZwift

final class BikeCatalogueTests: XCTestCase {
    func testFreshRiderAndLevelMilestones() {
        let rider = Rider()
        XCTAssertEqual(rider.kit?.catalogueBike, .ballern67)
        let now = Date()
        func history(_ distance: Double) -> Progression {
            let item = RideSummary(date: now, riderID: rider.id, title: "Test", duration: 3600,
                                   distance: distance, ascent: 200, average: 180, peak: 320,
                                   kilojoules: 600, ftp: nil, input: RideInput.bluetooth.rawValue)
            return Progression(rider: rider, history: [item, item], now: now)
        }
        let thresholds = (1...Progression.maxLevel).map(Progression.distanceRequired)
        XCTAssertTrue(zip(thresholds, thresholds.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertEqual(history(149_999).level, 9)
        XCTAssertEqual(history(150_000).level, 10)
        XCTAssertEqual(history(350_000).level, 15)
        XCTAssertEqual(history(29_999_999).level, 99)
        XCTAssertEqual(history(30_000_000).level, 100)
        XCTAssertEqual(history(36_000_000).fraction(), 1)
    }

    func testPhysicalPartsAndFrameAreGatedAtEquipAndUnlockedInCustom() async throws {
        try await MainActor.run {
            let game = Game(previewOnly: true)
            let upgrade = try XCTUnwrap(BikeRim.catalog.first(where: \.disc)?.name)
            let patch = ["rearWheel": upgrade, "aeroSocks": "Equipped", "aeroBra": "Equipped",
                         "windbreakDiameter": "45"]
            let lockedParts = try DesignCatalog.applying(patch, to: .starter)
            XCTAssertGreaterThan(lockedParts.requiredLevel, 70)
            XCTAssertFalse(game.saveKit(lockedParts))
            let custom = try DesignCatalog.applying(patch, to: .standard)
            XCTAssertTrue(custom.isUnlocked(at: 1))
            var withoutAeroKit = custom
            withoutAeroKit.design?["aeroSocks"] = nil
            withoutAeroKit.design?["aeroBra"] = nil
            XCTAssertLessThan(BikePhysics(kit: custom).dragArea, BikePhysics(kit: withoutAeroKit).dragArea)
            XCTAssertTrue(game.saveKit(custom))
            let finale = try DesignCatalog.applying(["catalogueBike": CatalogueBike.colnavaJ1RS.rawValue], to: .starter)
            XCTAssertFalse(game.saveKit(finale))
            let encodedDesign = try XCTUnwrap(SharedDesign.encode(finale))
            XCTAssertEqual(SharedDesign.decode(encodedDesign, bike: finale.model.rawValue), finale)
            XCTAssertEqual(game.library.rider.kit, custom)
            XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: JSONEncoder().encode(finale)), finale)
        }
    }

    func testStockBuildsAreCompleteAtTheirListedLevels() throws {
        var kit = RiderKit.starter
        for model in CatalogueBike.allCases {
            kit.select(model)
            XCTAssertTrue(kit.isUnlocked(at: model.level))
            XCTAssertTrue(RiderKit.unlocks(at: model.level).contains(model.name))
            XCTAssertEqual(BikePhysics(kit: kit).mass, model.spec.mass, accuracy: 1e-8, model.name)
            XCTAssertEqual(try DesignCatalog.applying(DesignCatalog.values(kit), to: .standard), kit)
        }
        kit.select(.ballecernC420)
        XCTAssertEqual(try XCTUnwrap(kit.designerTyre).width, 0.028, accuracy: 1e-6)
        XCTAssertEqual(kit.designValue("brakes"), "Disc 160")
        kit.select(.ballern67)
        XCTAssertEqual(kit.designValue("brakes"), "Rim caliper")
        XCTAssertTrue(try XCTUnwrap(kit.designerGroupset?.name).contains("MiniShift"))
        for key in ["frontWheel", "rearWheel", "tyres", "groupset", "hubs", "bars", "fork"] {
            let field = try XCTUnwrap(DesignCatalog.bikeFields.first { $0.key == key })
            XCTAssertEqual(Set(field.options), Set(field.levels.keys))
        }
    }

    func testCanopyGeometryUsesTheSelectedDiameter() throws {
        var kit = RiderKit.starter
        kit.select(.kubeAerium)
        let model = Cyclist.mesh(kit: kit)
        let small = Cyclist.mesh(kit: try DesignCatalog.applying(["windbreakDiameter": "15"], to: kit))
        let large = Cyclist.mesh(kit: try DesignCatalog.applying(["windbreakDiameter": "45"], to: kit))
        let edge = try XCTUnwrap(model.vertices.map(\.z).max())
        let smallCloth = small.vertices.filter { $0.z > edge }.map(\.y)
        let largeCloth = large.vertices.filter { $0.z > edge }.map(\.y)
        let smallSpan = try XCTUnwrap(smallCloth.max()) - XCTUnwrap(smallCloth.min())
        let largeSpan = try XCTUnwrap(largeCloth.max()) - XCTUnwrap(largeCloth.min())
        XCTAssertGreaterThan(largeSpan, smallSpan)
    }

    func testCanopyPowerScalesWithProjectedWindDensityAndArea() {
        func road(_ diameter: Int, head: Double = 0, cross: Double = 0, density: Double = 1.225,
                  draftReduction: Double = 0) -> RoadLoad {
            RoadLoad(mass: 84, rotatingMass: 1.8, grade: 0, cda: 0.32, crr: 0.004,
                     air: RoadAir(density: density, head: head, cross: cross), draftReduction: draftReduction,
                     windbreakCda: Windbreak(diameter).dragArea)
        }
        let speed = 10.0
        let actual = road(30).windbreakWatts(at: speed)
        let expected = 0.5 * 1.225 * 1.15 * Double.pi * 0.15 * 0.15 * 1000
        XCTAssertEqual(actual, expected, accuracy: 1e-8)
        XCTAssertEqual(road(15).windbreakWatts(at: speed), actual / 4, accuracy: 1e-8)
        XCTAssertEqual(road(30, head: 5).windbreakWatts(at: speed), actual * 2.25, accuracy: 1e-8)
        XCTAssertEqual(road(30, cross: 5).windbreakWatts(at: speed), actual * hypot(10, 5) / 10, accuracy: 1e-8)
        XCTAssertEqual(road(30, head: -12, cross: 5).windbreakWatts(at: speed), 0)
        XCTAssertEqual(road(30, density: 1).windbreakWatts(at: speed), actual / 1.225, accuracy: 1e-8)
        XCTAssertEqual(road(30, draftReduction: 0.22).windbreakWatts(at: speed), actual)
        XCTAssertEqual((road(30).total(at: speed) - road(0).total(at: speed)) * speed, actual, accuracy: 1e-8)
        XCTAssertLessThan(road(30).step(speed: speed, wheelWatts: 200, seconds: 1).speed,
                          road(0).step(speed: speed, wheelWatts: 200, seconds: 1).speed)
    }

    func testRideUsesWeatherForLiveCanopyWatts() throws {
        let track = try RealTrack(name: "Wind test", coordinates: [
            .init(latitude: 53, longitude: 10, elevation: 0),
            .init(latitude: 53.1, longitude: 10, elevation: 0)
        ])
        let kit = try DesignCatalog.applying(["windbreakDiameter": "45"], to: .standard)
        var ride = Ride(rider: Rider(kit: kit), source: .bluetooth, mode: .free, world: .real(track))
        ride.speed = 10
        let still = try XCTUnwrap(ride.windbreakWatts)
        XCTAssertGreaterThan(ride.simulationGrade, ride.grade)
        XCTAssertLessThanOrEqual(ride.simulationGrade - ride.grade, 2.5)
        ride.gear = 1
        XCTAssertEqual(ride.simulationGrade, ride.grade)
        ride.gear = 12
        ride.weather = RideWeather(time: Date(), temperature: 15, pressure: 1013.25, precipitation: 0,
                                  clouds: 0, wind: 6, from: 0, code: 0, daylight: true)
        XCTAssertGreaterThan(try XCTUnwrap(ride.windbreakWatts), still)
        ride.weather = RideWeather(time: Date(), temperature: 15, pressure: 1013.25, precipitation: 0,
                                  clouds: 0, wind: 18, from: 180, code: 0, daylight: true)
        XCTAssertEqual(ride.windbreakWatts, 0)
        ride.weather = nil
        var control = Ride(rider: Rider(kit: .standard), source: .bluetooth, mode: .free, world: .real(track))
        control.speed = ride.speed
        let sample = SensorSample(watts: 200, rpm: 85)
        control.advance(seconds: 10, sample: sample)
        ride.advance(seconds: 10, sample: sample)
        XCTAssertLessThan(ride.speed, control.speed)
        XCTAssertNil(control.windbreakWatts)
    }

    func testBonanzaKeepsItsLightWeightAndIsSlowerThanStarter() {
        var flex = RiderKit.starter
        flex.select(.karkadiaBonanza)
        let novelty = SpeedModel(rider: Rider(kit: flex), source: .bluetooth)
        let starter = SpeedModel(rider: Rider(kit: .starter), source: .bluetooth)
        XCTAssertEqual(novelty.bikeKg, 2.5)
        for air in [RoadAir.standard, RoadAir(density: 1.225, head: -20, cross: 4)] {
            for grade: Double in [-20, -5, 0, 5, 20, 35] {
                XCTAssertLessThanOrEqual(novelty.steadySpeed(watts: 350, grade: grade, air: air),
                                         starter.steadySpeed(watts: 350, grade: grade, air: air))
            }
        }
    }
}

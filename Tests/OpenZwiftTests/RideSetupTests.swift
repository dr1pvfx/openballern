import XCTest
@testable import OpenZwift

final class RideSetupTests: XCTestCase {
    func testUnsavedMeasurementsAndPartsMatchNextRide() throws {
        let rider = Rider(kit: .standard)
        var body = BodyDraft(rider)
        body.weight = "68,75"
        body.height = "165"
        let kit = try DesignCatalog.applying([
            "rearWheel": "Kivaro Solid", "tyres": "Veldran Road 28",
            "bars": "TT extensions", "bottles": "Double", "bag": "Panniers"
        ], to: .standard)
        let preview = try XCTUnwrap(RideSetupPreview(rider, source: .bluetooth, body: body, kit: kit))
        var saved = rider
        XCTAssertTrue(body.apply(to: &saved))
        saved.kit = kit
        let live = Ride(rider: saved, source: .bluetooth, mode: .free).physics
        XCTAssertEqual(preview.model.mass, 68.75 + live.bikeKg)
        XCTAssertEqual(preview.model.mass, live.mass)
        XCTAssertEqual(preview.model.position, .aero)
        XCTAssertEqual(preview.stillAirCdA, live.cda, accuracy: 1e-12)
        XCTAssertEqual(preview.model.crr, live.crr)
        XCTAssertEqual(rider.weight, 75)
        XCTAssertEqual(rider.kit, .standard)
        body.weight = ""
        XCTAssertNil(RideSetupPreview(rider, source: .bluetooth, body: body, kit: kit))
    }

    func testCalibrationPostureAndPowerSource() throws {
        let rider = Rider(kit: .standard)
        var draft = SpeedDraft()
        draft.position = .upright
        let upright = try XCTUnwrap(RideSetupPreview(rider, source: .bluetooth, settings: draft.settings))
        draft.position = .drops
        let drops = try XCTUnwrap(RideSetupPreview(rider, source: .bluetooth, settings: draft.settings))
        XCTAssertEqual(drops.model.mass, upright.model.mass)
        XCTAssertLessThan(drops.stillAirCdA, upright.stillAirCdA)
        let demo = try XCTUnwrap(RideSetupPreview(rider, source: .demo, settings: draft.settings))
        XCTAssertEqual(demo.model.meter, .crank)
        XCTAssertLessThan(demo.model.steadySpeed(watts: 200, grade: 0), drops.model.steadySpeed(watts: 200, grade: 0))
        draft.bike = "9"
        draft.area = "0,32"
        draft.rolling = "0.004"
        let measured = try XCTUnwrap(RideSetupPreview(rider, source: .bluetooth, settings: draft.settings))
        XCTAssertEqual(measured.model.mass, 84)
        XCTAssertEqual(measured.stillAirCdA, 0.32, accuracy: 1e-12)
        XCTAssertEqual(measured.model.crr, 0.004)
        XCTAssertEqual(measured.bikeSource, .manual)
        XCTAssertEqual(measured.dragSource, .manual)
        XCTAssertEqual(measured.rollingSource, .manual)
        draft.area = "invalid"
        XCTAssertNil(RideSetupPreview(rider, source: .bluetooth, settings: draft.settings))
    }

    func testCanopyAndMinimumsMatchStillAirForce() throws {
        var kit = RiderKit.starter
        kit.select(.karkadiaBonanza)
        kit = try DesignCatalog.applying(["windbreakDiameter": "45"], to: kit)
        let settings = SpeedSettings(cda: 0.2, crr: 0.002)
        let preview = try XCTUnwrap(RideSetupPreview(Rider(kit: kit), source: .bluetooth, settings: settings))
        XCTAssertEqual(preview.dragSource, .minimum)
        XCTAssertEqual(preview.rollingSource, .minimum)
        XCTAssertGreaterThan(preview.stillAirCdA, preview.model.cda)
        let force = preview.model.load(grade: 0).drag(at: 10)
        XCTAssertEqual(force, 0.5 * RoadAir.standard.density * preview.stillAirCdA * 100, accuracy: 1e-10)
    }

    func testFlatPowerBalancesDragAndRollingLosses() throws {
        for source in [RideInput.demo, .bluetooth] {
            let model = try XCTUnwrap(RideSetupPreview(Rider(), source: source)).model
            let flat = model.steadySpeed(watts: 200, grade: 0)
            let road = model.load(grade: 0)
            let drag = road.drag(at: flat) * flat
            let rolling = (road.rolling + road.bearings(at: flat)) * flat
            XCTAssertEqual(drag + rolling, 200 * model.efficiency, accuracy: 1e-8)
        }
    }

    func testAppearanceGroupLeavesRoadPhysicsUnchanged() throws {
        let reference = SpeedModel(rider: Rider(kit: .standard), source: .bluetooth)
        for field in DesignCatalog.bikeFields where field.rideEffect == nil && field.kind == .choice {
            for option in field.options {
                let kit = try DesignCatalog.applying([field.key: option], to: .standard)
                let model = SpeedModel(rider: Rider(kit: kit), source: .bluetooth)
                XCTAssertEqual(model.mass, reference.mass, field.key)
                XCTAssertEqual(model.rotatingMass, reference.rotatingMass, field.key)
                XCTAssertEqual(model.cda, reference.cda, field.key)
                XCTAssertEqual(model.crr, reference.crr, field.key)
                XCTAssertEqual(model.efficiency, reference.efficiency, field.key)
            }
        }
    }
}

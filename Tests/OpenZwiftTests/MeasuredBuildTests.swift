import XCTest
import simd
@testable import OpenZwift

final class MeasuredBuildTests: XCTestCase {
    private func configured() throws -> RiderKit {
        try DesignCatalog.applying([
            "clubBike": "terraRace", "topTubeName": "@44mm/165mm/8800g",
            "frameName": "TEST", "tyreName": "TEST 44", "frontWheel": "Auvren Track 30",
            "rearWheel": "Auvren Track 30", "bottles": "Double", "bag": "Saddle roll",
            "lights": "Rear", "guards": "Clip-on"
        ], to: .starter)
    }

    func testMeasuredLoadAndWidthAreSpecificToTheCustomKit() throws {
        let kit = try configured()
        let normal = try DesignCatalog.applying(["topTubeName": ""], to: kit)
        XCTAssertNil(normal.measuredBuild)
        XCTAssertNil(normal.designerTyre)
        XCTAssertEqual(normal.crankLength, 0.172, accuracy: 1e-6)
        let bike = BikePhysics(kit: kit)
        XCTAssertEqual(bike.mass, 8.8)
        XCTAssertEqual(try XCTUnwrap(kit.designerTyre).width, 0.044, accuracy: 1e-6)
        XCTAssertNotEqual(bike.rotatingMass, BikePhysics(kit: normal).rotatingMass)
        let wider = try DesignCatalog.applying(["tyres": "Durvek Ridge 45"], to: normal)
        XCTAssertNotEqual(bike.rotatingMass, BikePhysics(kit: wider).rotatingMass)
        let styled = try DesignCatalog.applying(["tyres": "Durvek Ridge 45"], to: kit)
        XCTAssertEqual(try XCTUnwrap(styled.designerTyre).width, 0.044, accuracy: 1e-6)
        XCTAssertEqual(styled.designerTyre?.wall, wider.designerTyre?.wall)
        XCTAssertEqual(kit.designerTyre?.knobby, false)
        XCTAssertEqual(styled.designerTyre?.knobby, true)
        let knobby = BikePhysics(kit: styled)
        XCTAssertEqual(knobby.mass, bike.mass)
        XCTAssertGreaterThan(knobby.rotatingMass, bike.rotatingMass)
        XCTAssertGreaterThan(knobby.rolling(on: .paved), bike.rolling(on: .paved))
        XCTAssertLessThan(knobby.rolling(on: .loose), bike.rolling(on: .loose))
        var rider = Rider(kit: kit)
        let speed = SpeedModel(rider: rider, source: .demo)
        XCTAssertEqual(speed.bikeKg, 8.8)
        XCTAssertEqual(speed.mass, rider.weight + 8.8)
        XCTAssertEqual(speed.tyre, "Measured 44 mm")
        rider.speedSettings = SpeedSettings(bikeKg: 10.1)
        XCTAssertEqual(SpeedModel(rider: rider, source: .demo).bikeKg, 10.1)
        XCTAssertEqual(speed.bikeKg, 8.8)
        XCTAssertEqual(BikePhysics(kit: .standard).mass, 10.05, accuracy: 1e-6)
        XCTAssertNil(RiderKit.standard.measuredBuild)
    }

    func testBothWheelsAndCrankSpindlesUseMeasuredGeometry() throws {
        let kit = try configured()
        var mesh = WorldMesh()
        BikeRunningGear.append(to: &mesh, kit: kit)
        for joint: Int8 in [6, 7] {
            let outer = mesh.vertices.filter {
                $0.normal.w == joint && hypot($0.y, $0.z) > kit.model.fit.wheelRadius - 0.03
            }
            // Lettering sits slightly proud of the sidewall.
            let sidewall = outer.filter { $0.rgb == 0x232b36 }
            XCTAssertEqual(try XCTUnwrap(sidewall.map(\.x).max()), 0.022, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(sidewall.map(\.x).min()), -0.022, accuracy: 1e-6)
        }
        for side: Float in [-1, 1] {
            let spindle = mesh.vertices.filter { $0.normal.w == 8 && side * $0.x >= kit.model.fit.pedalOffset }
            let low = try XCTUnwrap(spindle.map(\.y).min())
            let high = try XCTUnwrap(spindle.map(\.y).max())
            XCTAssertEqual((low + high) / 2, side * 0.165, accuracy: 1e-5)
        }
    }

    func testCleatsFollowMeasuredCranksThroughoutRevolution() throws {
        let kit = try configured()
        for step in 0..<32 {
            let joints = Cyclist.skeleton(matrix_identity_float4x4, phase: Float(step) * .pi / 16,
                                          roll: 0, activity: 1, model: kit.model, crankLength: kit.crankLength)
            for i in 0...1 {
                let side: Float = i == 0 ? 1 : -1
                let spindle = joints[4] * SIMD4<Float>(kit.model.fit.pedalOffset * side, 0.165 * side, 0, 1)
                XCTAssertLessThan(distance(joints[7 + 3*i].columns.3, spindle), 1e-5)
                XCTAssertEqual(simd_determinant(joints[5 + 3*i]), 1, accuracy: 1e-4)
            }
        }
    }

    func testPrivateSavesRoundTripAndShareOnlyCosmetics() throws {
        let kit = try configured()
        let data = try JSONEncoder().encode(kit)
        XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: data), kit)
        let values = DesignCatalog.values(kit)
        let library = CompanionLibrary(profile: nil, garage: values, workouts: [], plans: [], routes: [],
                                       rides: [], versions: [:])
        let rider = try library.setup(for: Rider(), level: 1, profile: false, garage: true)
        XCTAssertEqual(rider.kit, kit)
        let sent = try XCTUnwrap(SharedDesign.encode(kit))
        let remote = try XCTUnwrap(SharedDesign.decode(sent, bike: kit.model.id))
        XCTAssertNil(remote.measuredBuild)
        XCTAssertNil(remote.design?["topTubeName"])
        XCTAssertEqual(remote.bikeName, kit.bikeName)
        let legacy = try JSONEncoder().encode(values).base64EncodedString()
        XCTAssertEqual(SharedDesign.decode(legacy, bike: kit.model.id), remote)
        var changed = kit
        changed.select(.terraRace)
        XCTAssertEqual(changed, RiderKit.standard)
    }

    func testFitBoundariesAndUnrelatedDecals() throws {
        for record in ["@23mm/145mm/4000g", "@55mm/175mm/60000g", "@32mm/170mm/10435g"] {
            let kit = try DesignCatalog.applying(["clubBike": "brff", "topTubeName": record], to: .starter)
            XCTAssertEqual(kit.measuredBuild?.record, record)
        }
        let ordinary = try DesignCatalog.applying(["topTubeName": "Race day"], to: .standard)
        let message = try XCTUnwrap(SharedDesign.encode(ordinary))
        XCTAssertEqual(SharedDesign.decode(message, bike: ordinary.model.id), ordinary)
        for bike in ["kubikes", "zwiftRide"] {
            let kit = try DesignCatalog.applying(["clubBike": bike, "topTubeName": "@30mm/170mm/7000g"], to: .standard)
            XCTAssertNil(kit.measuredBuild)
            let sent = try XCTUnwrap(SharedDesign.encode(kit))
            let seen = try XCTUnwrap(SharedDesign.decode(sent, bike: kit.model.id))
            XCTAssertNil(seen.design?["topTubeName"])
        }
    }

    func testNoAccidentalCalibration() throws {
        for text in ["44mm/165mm/8800g", "44/165/8800", "@4mm/165mm/8800g", "@44mm/185mm/8800g",
                     "@44mm/165mm/0g", "@44mm/165mm/60001g", "@44mm//8800g", "@44mm/165mm/8.8g",
                     "@44mm/165mm/8800x", "@44mm/165mm/08800g", "@44in/165mm/8800g"] {
            let kit = try DesignCatalog.applying(["topTubeName": text], to: .standard)
            XCTAssertNil(kit.measuredBuild, text)
            XCTAssertEqual(BikePhysics(kit: kit), BikePhysics(kit: .standard))
        }
        for key in ["bonusBike", "catalogueBike"] {
            let value = key == "bonusBike" ? "terraRace" : CatalogueBike.ballern67.rawValue
            let kit = try DesignCatalog.applying([key: value, "topTubeName": "@44mm/165mm/8800g"], to: .standard)
            XCTAssertNil(kit.measuredBuild)
        }
    }
}

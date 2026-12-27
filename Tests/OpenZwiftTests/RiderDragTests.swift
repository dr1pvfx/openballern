import XCTest
@testable import OpenZwift

final class RiderDragTests: XCTestCase {
    private func model(height: Int = 178, weight: Double = 75, fat: Double? = nil,
                       position: SpeedSettings.Position = .automatic, cda: Double? = nil,
                       preset: SpeedPreset? = nil) -> SpeedModel {
        let body = BodyProfile(height: height, source: fat == nil ? .proportions : .entered, percent: fat)
        let settings = SpeedSettings(position: position, cda: cda)
        return SpeedModel(rider: Rider(weight: weight, bodyProfile: body, speedSettings: settings, speedPreset: preset),
                          source: .bluetooth)
    }

    func testBuildAffectsDragAndPaintPreservesReferenceArea() throws {
        func cda(_ kit: RiderKit, manual: Double? = nil) -> Double {
            SpeedModel(rider: Rider(speedSettings: SpeedSettings(cda: manual), kit: kit), source: .bluetooth).cda
        }
        let stock = cda(.standard)
        XCTAssertEqual(stock, 0.32, accuracy: 1e-12)
        var lean = RiderKit.standard
        lean.build = .lean
        var broad = RiderKit.standard
        broad.build = .broad
        XCTAssertLessThan(cda(lean), stock)
        XCTAssertGreaterThan(cda(broad), stock)
        let slim = try DesignCatalog.applying(["physique":"Slim"], to: .standard)
        let strong = try DesignCatalog.applying(["physique":"Strong"], to: .standard)
        XCTAssertLessThan(cda(slim), cda(strong))
        XCTAssertEqual(cda(slim, manual: 0.31), cda(strong, manual: 0.31))
        var painted = RiderKit.standard
        painted.jersey = .lime
        painted.frame = .gold
        XCTAssertEqual(cda(painted), stock)
    }

    func testReferenceFitAndNeutralHeightScalingOutsideAvatarLimits() {
        for (pose, expected) in [(SpeedSettings.Position.upright, 0.40), (.hoods, 0.32), (.drops, 0.29), (.aero, 0.25)] {
            XCTAssertEqual(model(position: pose).cda, expected, accuracy: 1e-12)
            for h in [130, 145, 165, 190, 208, 221] {
                let size = pow(Double(h) / 178, 0.725)
                let realistic = model(height: h, position: pose, preset: .realistic)
                XCTAssertEqual(realistic.cda, 0.04 + (expected - 0.04) * size, accuracy: 1e-10)
                XCTAssertEqual(model(height: h, position: pose).cda,
                               0.04 + (expected - 0.04) * sqrt(size), accuracy: 1e-10)
            }
        }
    }

    func testCompositionChangesAreaAtEqualHeightAndWeightWithoutChangingMass() {
        let a = model(height: 180, weight: 84, fat: 12)
        let b = model(height: 180, weight: 84, fat: 34)
        XCTAssertNotEqual(a.cda, b.cda)
        XCTAssertEqual(a.mass, b.mass)
        XCTAssertEqual(a.rotatingMass, b.rotatingMass)
        XCTAssertEqual(a.crr, b.crr)
        XCTAssertEqual(a.efficiency, b.efficiency)
        XCTAssertEqual(a.load(grade: 6).gravity, b.load(grade: 6).gravity)
        XCTAssertEqual(a.load(grade: 6).rolling, b.load(grade: 6).rolling)
    }

    func testEstimatedAndEnteredCompositionUseTheSameGeometry() throws {
        for sex in BodyProfile.Sex.allCases {
            let body = BodyProfile(height: 180, source: .estimate, age: 40, sex: sex)
            let percent = try XCTUnwrap(body.fatPercent(weight: 81))
            let estimate = SpeedModel(rider: Rider(weight: 81, bodyProfile: body), source: .bluetooth)
            let entered = model(height: 180, weight: 81, fat: percent)
            XCTAssertEqual(estimate.cda, entered.cda, accuracy: 1e-10)
        }
        let legacy = SpeedModel(rider: Rider(), source: .bluetooth)
        XCTAssertEqual(legacy.cda, model().cda)
    }

    func testMeasuredAreaOverridesSizeCompositionAndPositionExactly() {
        for position in SpeedSettings.Position.allCases {
            for measured in [SpeedSettings.dragRange.lowerBound, 0.27367, SpeedSettings.dragRange.upperBound] {
                let a = model(height: 162, weight: 58, fat: 14, position: position, cda: measured)
                let b = model(height: 198, weight: 104, fat: 31, position: position, cda: measured)
                XCTAssertEqual(a.cda, measured)
                XCTAssertEqual(b.cda, measured)
                XCTAssertEqual(a.load(grade: 0).drag(at: 10), b.load(grade: 0).drag(at: 10))
            }
        }
    }

    func testPositionAndAutomaticHandlebarSelection() throws {
        let upright = model(fat: 26, position: .upright)
        let hoods = model(fat: 26, position: .hoods)
        let drops = model(fat: 26, position: .drops)
        let aero = model(fat: 26, position: .aero)
        XCTAssertGreaterThan(upright.cda, hoods.cda)
        XCTAssertGreaterThan(hoods.cda, drops.cda)
        XCTAssertGreaterThan(drops.cda, aero.cda)
        let flat = try DesignCatalog.applying(["bars": "Flat"], to: .standard)
        var rider = Rider(bodyProfile: BodyProfile(source: .entered, percent: 26), kit: flat)
        let automatic = SpeedModel(rider: rider, source: .bluetooth)
        XCTAssertEqual(automatic.position, .upright)
        rider.speedSettings = SpeedSettings(position: .upright)
        XCTAssertEqual(automatic.cda, SpeedModel(rider: rider, source: .bluetooth).cda)
    }

    func testAutomaticAreaGrowsWithHeightAndWeightAndStaysInRange() {
        XCTAssertGreaterThan(model(height: 190).cda, model(height: 168).cda)
        XCTAssertGreaterThan(model(weight: 90).cda, model(weight: 64).cda)
        let compositions: [Double?] = [nil, 1, 75]
        for height in [120, 225] {
            for weight in [25.0, 250.0] {
                for fat in compositions {
                    for position in SpeedSettings.Position.allCases {
                        let area = model(height: height, weight: weight, fat: fat, position: position).cda
                        XCTAssertTrue(area.isFinite && SpeedSettings.dragRange.contains(area))
                    }
                }
            }
        }
    }

    func testAutomaticAreaCarriesThroughHeadwindCrosswindAndDraft() {
        let head = RoadAir(density: 1.225, head: 5)
        let cross = RoadAir(density: 1.225, cross: 8)
        // Compare by actual CdA without assuming how composition changes it.
        let models = [model(fat: 12), model(fat: 34)].sorted { $0.cda < $1.cda }
        for air in [head, cross] {
            for bike in models {
                let solo = bike.load(grade: 0, air: air)
                let draft = bike.load(grade: 0, air: air, draftReduction: 0.22)
                XCTAssertGreaterThan(solo.drag(at: 10), bike.load(grade: 0).drag(at: 10))
                XCTAssertLessThan(draft.drag(at: 10), solo.drag(at: 10))
                XCTAssertEqual(draft.rolling, solo.rolling)
                XCTAssertLessThan(bike.steadySpeed(watts: 210, grade: 0, air: air),
                                  bike.steadySpeed(watts: 210, grade: 0))
            }
            XCTAssertGreaterThan(models[0].steadySpeed(watts: 210, grade: 0, air: air),
                                 models[1].steadySpeed(watts: 210, grade: 0, air: air))
            for draft in [false, true] {
                let drag = models.map { $0.load(grade: 0, air: air, draftReduction: draft ? 0.22 : 0).drag(at: 10) }
                XCTAssertLessThan(drag[0], drag[1])
                XCTAssertEqual(drag[0] / drag[1], models[0].cda / models[1].cda, accuracy: 1e-10)
            }
        }
    }

    func testProfileEditOnlyChangesDragForTheNextRide() {
        let rider = Rider(bodyProfile: BodyProfile(source: .entered, percent: 12))
        var ride = Ride(rider: rider, source: .bluetooth, mode: .free)
        let sample = SensorSample(watts: 220, rpm: 83)
        ride.advance(seconds: 10, sample: sample)
        var control = ride
        ride.rider.bodyProfile?.percent = 34
        ride.advance(seconds: 20, sample: sample)
        control.advance(seconds: 20, sample: sample)
        XCTAssertEqual(ride.physics.cda, control.physics.cda)
        XCTAssertEqual(ride.speed, control.speed)
        XCTAssertEqual(ride.distance, control.distance)
        let next = Ride(rider: ride.rider, source: .bluetooth, mode: .free)
        XCTAssertNotEqual(next.physics.cda, ride.physics.cda)
    }
}

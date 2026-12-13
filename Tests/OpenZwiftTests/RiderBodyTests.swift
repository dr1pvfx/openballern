import XCTest
@testable import OpenZwift

final class RiderBodyTests: XCTestCase {
    func testLegacyProfilesUseWeightWithoutInventingAnEstimate() throws {
        let data = Data(#"{"id":"D160698E-BAC6-4D0A-9DE4-27BE28007AF0","name":"Alex","ftp":240,"weight":75}"#.utf8)
        var legacy = try JSONDecoder().decode(Rider.self, from: data)
        XCTAssertNil(legacy.bodyProfile)
        XCTAssertEqual(legacy.body, .standard)
        XCTAssertEqual(BodyDraft(legacy).height, "178")
        XCTAssertNil(BodyDraft(legacy).profile?.fatPercent(weight: 75))
        legacy.weight = 95
        XCTAssertGreaterThan(legacy.body.mass, RiderBody.standard.mass)
        XCTAssertEqual(legacy.body.stature, 1)
    }

    func testEstimateRequiresBothInputsAndRejectsExtrapolation() throws {
        var p = BodyProfile(height: 180, source: .estimate)
        XCTAssertFalse(p.ready(weight: 81))
        p.age = 40
        XCTAssertNil(p.fatPercent(weight: 81))
        p.sex = .male
        XCTAssertEqual(try XCTUnwrap(p.fatPercent(weight: 81)), 23, accuracy: 1e-8)
        p.sex = .female
        XCTAssertEqual(try XCTUnwrap(p.fatPercent(weight: 81)), 33.8, accuracy: 1e-8)
        for kg in [25, 250, .nan, .infinity] {
            XCTAssertFalse(p.ready(weight: kg))
        }
        for age in [17, 84] {
            p.age = age
            XCTAssertFalse(p.ready(weight: 81))
        }
    }

    func testCompositionAndFitAreIndependentAndBounded() {
        let a = RiderBody(height: 180, weight: 84, fat: 11)
        let b = RiderBody(height: 180, weight: 84, fat: 30)
        XCTAssertEqual(a.stature, b.stature)
        XCTAssertEqual(a.mass, b.mass)
        XCTAssertGreaterThan(a.muscle, b.muscle)
        XCTAssertLessThan(a.softness, b.softness)
        let first = RiderAnatomy(a, kit:.standard), second = RiderAnatomy(b, kit:.standard)
        XCTAssertGreaterThan(second.abdomen, first.abdomen)
        XCTAssertGreaterThan(second.waist, first.waist)
        XCTAssertGreaterThan(first.definition, second.definition)
        XCTAssertGreaterThan(first.arm, second.arm)
        for height in [120, 152, 178, 200, 225, Double.nan] {
            for weight in [25, 250, -1, Double.infinity] {
                let body = RiderBody(height: height, weight: weight)
                XCTAssertTrue((0.85...1.15).contains(body.stature))
                XCTAssertTrue([body.mass,body.muscle,body.softness].allSatisfy { abs($0) <= 1 })
            }
        }
    }

    func testDraftCanBeEditedWithoutCommittingPartialInput() throws {
        let original = Rider(bodyProfile: BodyProfile(source: .estimate, age: 38, sex: .male))
        var local = original
        var draft = BodyDraft(local)
        draft.source = .entered
        draft.weight = "84,25"
        draft.height = "185"
        for text in ["", "NaN", "85", "0", "16,4.0"] {
            draft.percent = text
            XCTAssertFalse(draft.apply(to: &local))
            XCTAssertEqual(local, original)
        }
        draft.percent = "15,5"
        XCTAssertTrue(draft.apply(to: &local))
        XCTAssertEqual(local.weight, 84.25)
        XCTAssertEqual(local.bodyProfile, BodyProfile(height: 185, source: .entered, percent: 15.5))
        XCTAssertEqual(draft.previewBody, local.body)
        draft.source = .proportions
        XCTAssertTrue(draft.apply(to: &local))
        XCTAssertEqual(local.bodyProfile, BodyProfile(height: 185))
        draft.height = "226"
        XCTAssertFalse(draft.apply(to: &local))
        draft.height = "180"
        draft.weight = "0"
        XCTAssertFalse(draft.apply(to: &local))
    }

    func testAppearanceSyncAndMCPExcludeMeasurements() throws {
        let kit = try DesignCatalog.applying(["groupset":"SRAM RED AXS"],to:.standard)
        var sender = DesignSender()
        var rider = Rider(kit:kit, shareDesign:true)
        let encoded = try XCTUnwrap(sender.update(rider))
        rider.bodyProfile = BodyProfile(height: 171, source: .estimate, age: 29, sex: .female)
        rider.weight = 67
        XCTAssertNil(sender.update(rider))
        XCTAssertEqual(SharedDesign.encode(kit), encoded)
        let privateKeys = Set(["weight","height","age","sex","percent","bodyProfile","fatPercent"])
        XCTAssertTrue(privateKeys.isDisjoint(with:DesignCatalog.fields.map(\.key)))
        for key in privateKeys {
            XCTAssertThrowsError(try DesignCatalog.applying([key:"42"],to:kit))
        }
    }

    func testSaveIsAtomicAndDoesNotAlterWeightMidRide() async throws {
        try await MainActor.run {
            let game = Game(previewOnly:true)
            let kit = try DesignCatalog.applying(["groupset":"Shimano GRX"], to:.standard)
            var rider = game.library.rider
            rider.weight = 90
            rider.bodyProfile = BodyProfile(height:182,source:.entered,percent:18)
            XCTAssertFalse(game.saveKit(kit, for:Rider()))
            XCTAssertFalse(game.saveKit(RiderKit(jersey:.gold), for:rider))
            XCTAssertNil(game.library.rider.bodyProfile)
            XCTAssertTrue(game.saveKit(kit, for:rider))
            XCTAssertEqual(game.ride.rider.body, rider.body)
            let saved = try JSONDecoder().decode(Library.self, from:JSONEncoder().encode(game.library))
            XCTAssertEqual(saved.rider.bodyProfile, rider.bodyProfile)
            XCTAssertEqual(saved.rider.kit, kit)
            game.start()
            rider.weight = 83
            XCTAssertTrue(game.saveKit(kit, for:rider))
            XCTAssertEqual(game.ride.rider.weight, 90)
            XCTAssertEqual(game.library.rider.weight, 83)
            XCTAssertTrue(game.saveKit(.standard))
            XCTAssertEqual(game.library.rider.bodyProfile, rider.bodyProfile)
        }
    }

    func testStudioCadenceIsIndependentOfFrameRateAndSeamlessOnEveryBike() {
        for fps in [24, 30, 60, 120] {
            var phase: Float = 0.6
            for _ in 0..<fps {
                phase = PedalPreview.advance(phase:phase, seconds:1 / Double(fps), rpm:90)
            }
            XCTAssertEqual(phase, 0.6 + .pi, accuracy:0.00005)
        }
        for model in ClubBike.allCases {
            let first = PedalPreview.roll(phase:0, model:model)
            let last = PedalPreview.roll(phase:2 * .pi, model:model)
            XCTAssertEqual(sin(first), sin(last), accuracy:0.00001)
            XCTAssertEqual(cos(first), cos(last), accuracy:0.00001)
        }
    }
}

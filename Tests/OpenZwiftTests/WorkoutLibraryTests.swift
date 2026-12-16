import XCTest
@testable import OpenZwift

final class WorkoutLibraryTests: XCTestCase {
    func testCatalogueContainsDistinctRunnablePrescriptions() {
        let sessions = WorkoutLibrary.sessions
        XCTAssertGreaterThanOrEqual(sessions.count, 500)
        XCTAssertEqual(Set(sessions.map(\.focus)), Set(WorkoutFocus.allCases))
        XCTAssertEqual(Set(sessions.map(\.source)), Set(TrainingSource.allCases))
        XCTAssertEqual(Set(sessions.map(\.id)).count, sessions.count)
        XCTAssertEqual(Set(sessions.map { $0.workout.name }).count, sessions.count)
        var profiles = Set<String>()
        for item in sessions {
            let workout = item.workout
            XCTAssertTrue(workout.valid, workout.name)
            XCTAssertEqual(Set(workout.blocks.map(\.id)).count, workout.blocks.count)
            XCTAssertEqual(workout.blocks.first?.name, "Warm up")
            XCTAssertEqual(workout.blocks.last?.name, "Cool down")
            XCTAssertTrue((900...10800).contains(workout.duration), workout.name)
            XCTAssertEqual(item.source.url.scheme, "https")
            XCTAssertEqual(item.heartPercent != nil, item.focus == .pulse)
            XCTAssertEqual(workout.blocks.allSatisfy(\.absolute), item.focus == .fixed)
            let key = workout.blocks.map { "\($0.seconds):\($0.percent):\($0.absolute)" }.joined(separator: ",")
            XCTAssertTrue(profiles.insert(key).inserted, workout.name)
            var ride = Ride(rider: Rider(ftp: 240), source: .demo, mode: .workout, workout: workout)
            for block in workout.blocks {
                XCTAssertEqual(ride.target, block.watts(ftp: 240))
                ride.skip()
            }
            XCTAssertTrue(ride.finished)
            XCTAssertEqual(ride.summary.customWorkout, false)
            XCTAssertEqual(ride.summary.workoutID, item.id)
        }
    }

    func testBrowserFiltersAndHeartThreshold() throws {
        var filter = WorkoutFilter()
        filter.query = "seiler"
        XCTAssertEqual(filter.choices(winter: false).count, 3)
        filter.query = "fatburn"
        XCTAssertFalse(filter.choices(winter: false).isEmpty)
        filter.query = "vo2max"
        filter.minutes = 45
        let aerobic = filter.choices(winter: false)
        XCTAssertFalse(aerobic.isEmpty)
        XCTAssertTrue(aerobic.allSatisfy { $0.focus == .vo2 && $0.workout.duration <= 2700 })
        filter.focus = .pulse
        XCTAssertTrue(filter.choices(winter: false).isEmpty)
        filter.query = "Aerobic pulse"
        let choices = filter.choices(winter: false)
        XCTAssertEqual(choices.count, 3)
        let item = try XCTUnwrap(choices.last)
        XCTAssertFalse(filter.canSelect(item))
        filter.threshold = "170"
        XCTAssertTrue(filter.canSelect(item))
        filter.week = 12
        XCTAssertEqual(filter.choices(winter: true).map(\.id), WinterPlan.sessions.suffix(4).map(\.id))
    }

    @MainActor
    func testSelectingHeartSessionRequiresPersonalThresholdAndStartsCorrectRide() throws {
        let game = Game(previewOnly: true)
        game.open(.training)
        let session = try XCTUnwrap(WorkoutLibrary.sessions.first { $0.heartPercent == 79 })
        var filter = WorkoutFilter()
        filter.apply(session, to: game)
        XCTAssertNotEqual(game.selected.id, session.id)
        filter.threshold = "170"
        filter.apply(session, to: game)
        XCTAssertEqual(game.library.rider.cyclingThresholdHR, 170)
        XCTAssertEqual(game.selected.id, session.id)
        XCTAssertEqual(game.mode, .workout)
        XCTAssertEqual(game.panel, .setup)
        game.start()
        XCTAssertEqual(game.ride.summary.workoutID, session.id)
        XCTAssertEqual(game.ride.blocks, session.workout.blocks)
        game.skip()
        game.skip()
        XCTAssertEqual(game.ride.heartGoal, 134)
    }

    func testShortOptionsCoverEachFocus() {
        for focus in WorkoutFocus.allCases {
            let durations = WorkoutLibrary.sessions.filter { $0.focus == focus }.map { $0.workout.duration }
            XCTAssertTrue(durations.contains { $0 <= 2700 }, focus.rawValue)
            if [.tempo, .sweet, .threshold, .over, .vo2].contains(focus) {
                for minutes in [30, 35, 40, 45] {
                    XCTAssertTrue(durations.contains(minutes * 60), focus.rawValue)
                }
            }
        }
    }

    func testWorkAndRecoveryConstraints() throws {
        for item in WorkoutLibrary.sessions {
            let work = item.workout.blocks.filter { !$0.absolute && $0.percent > 105 }
            let seconds = work.reduce(0) { $0 + $1.seconds }
            switch item.focus {
            case .vo2:
                XCTAssertTrue((360...1200).contains(seconds))
            case .sprint, .anaerobic:
                XCTAssertLessThanOrEqual(seconds, 300)
                XCTAssertGreaterThanOrEqual(work.count, 4)
                XCTAssertTrue(item.workout.blocks.filter { $0.name == "Recover" }.allSatisfy { $0.seconds >= 300 })
            case .over:
                XCTAssertTrue(item.workout.blocks.contains { $0.percent == 96 })
                XCTAssertTrue(item.workout.blocks.contains { $0.percent == 105 })
            case .recovery:
                XCTAssertTrue(item.workout.blocks.allSatisfy { $0.percent < 55 })
            case .short:
                XCTAssertLessThanOrEqual(seconds, 1200)
            default: break
            }
        }
        let micro = try XCTUnwrap(WorkoutLibrary.sessions.first { $0.source == .short })
        XCTAssertEqual(micro.workout.blocks.filter { $0.seconds == 30 }.count, 39)
        XCTAssertEqual(micro.workout.blocks.filter { $0.seconds == 15 }.count, 36)
        XCTAssertEqual(micro.workout.blocks.filter { $0.seconds == 180 }.count, 2)
    }
}

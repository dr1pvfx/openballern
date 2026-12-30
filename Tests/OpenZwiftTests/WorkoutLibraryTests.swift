import XCTest
@testable import OpenZwift

final class WorkoutLibraryTests: XCTestCase {
    func testCatalogueContainsDistinctRunnablePrescriptions() {
        let sessions = WorkoutLibrary.sessions
        XCTAssertGreaterThanOrEqual(sessions.count, 500)
        XCTAssertEqual(Set(sessions.map(\.focus)), Set(WorkoutFocus.allCases).subtracting([.custom]))
        XCTAssertEqual(Set(sessions.compactMap(\.source)), Set(TrainingSource.allCases))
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
            XCTAssertEqual(item.source?.url.scheme, "https")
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

    func testFeaturedRidesFollowEveryFilterAndKeepTheRestInOrder() {
        let catalog = WorkoutLibrary.sessions
        let names = Set(catalog.map { $0.workout.name })
        XCTAssertTrue(Set(WorkoutLibrary.classicPicks).isSubset(of: names))
        var filter = WorkoutFilter()
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).prefix(3).map { $0.workout.name },
                       Array(WorkoutLibrary.classicPicks.prefix(3)))
        let counts = Dictionary(uniqueKeysWithValues: catalog.enumerated().map { ($1.id, $0 + 1) })
        for focus in WorkoutFocus.allCases {
            filter.focus = focus
            for limit in [nil, 30, 45, 60, 90] {
                filter.maximumMinutes = limit
                let seconds = limit.map { $0 * 60 } ?? Int.max
                let expected = catalog.filter { $0.focus == focus && $0.workout.duration <= seconds }
                let result = filter.choices(winter: false, ftp: 220, completions: counts)
                XCTAssertEqual(result.prefix(3).map(\.id), expected.reversed().prefix(3).map(\.id))
                XCTAssertEqual(result.count, expected.count)
                XCTAssertEqual(Set(result.map(\.id)), Set(expected.map(\.id)))
                let rest = result.dropFirst(3).map { $0.workout.duration }
                XCTAssertEqual(rest, rest.sorted())
            }
        }
        filter = WorkoutFilter(focus: .pulse, maximumMinutes: 45, query: "aerobic pulse")
        let three = filter.choices(winter: false, ftp: 220, completions: counts)
        XCTAssertEqual(three.map { $0.workout.duration }, [2700, 2400, 1800])
        filter.selection = three.last?.id
        XCTAssertEqual(filter.selected(in: three)?.id, three.last?.id)
        filter.maximumMinutes = 30
        XCTAssertEqual(filter.choices(winter: false, ftp: 220, completions: counts).count, 1)
        filter.query = "sprint"
        XCTAssertTrue(filter.choices(winter: false, ftp: 220, completions: counts).isEmpty)
        filter.week = 0
        XCTAssertEqual(filter.choices(winter: true, ftp: 220, completions: counts).map(\.id), WinterPlan.sessions.prefix(4).map(\.id))
    }

    func testDurationRangeIncludesBothEndsAndFiltersFeaturedRides() throws {
        var filter = WorkoutFilter(focus: .pulse, query: "aerobic pulse")
        let short = try XCTUnwrap(filter.choices(winter: false, ftp: 220).first { $0.workout.duration == 45 * 60 })
        filter.selection = short.id
        filter.minimumMinutes = 60
        filter.maximumMinutes = 90
        let matches = filter.choices(winter: false, ftp: 220, completions: [short.id: 20])
        XCTAssertEqual(matches.map { $0.workout.duration }.sorted(), [3600, 4500, 5400])
        XCTAssertEqual(filter.selected(in: matches)?.id, matches.first?.id)

        filter.minimumMinutes = 90
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).map { $0.workout.duration }, [5400])
        filter.minimumMinutes = 105
        XCTAssertNil(filter.maximumMinutes)
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).map { $0.workout.duration }.sorted(), [6300, 7200])
        filter.maximumMinutes = 30
        XCTAssertNil(filter.minimumMinutes)
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).map { $0.workout.duration }, [1800])
    }

    func testDurationRangeUsesFullSecondsAndResetKeepsRiderSettings() {
        var filter = WorkoutFilter(minimumMinutes: 45, maximumMinutes: 60, threshold: "170", week: 2)
        let expected = WorkoutLibrary.sessions.filter { (2700...3600).contains($0.workout.duration) }
        XCTAssertEqual(Set(filter.choices(winter: false, ftp: 220).map(\.id)), Set(expected.map(\.id)))
        filter.focus = .recovery
        filter.query = "soft pedal"
        filter.selection = filter.choices(winter: false, ftp: 220).first?.id
        filter.resetFilters()
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).count, WorkoutLibrary.sessions.count)
        XCTAssertNil(filter.selection)
        XCTAssertEqual(filter.threshold, "170")
        XCTAssertEqual(filter.week, 2)
    }

    func testIntensityUsesPeakPrescriptionAndRiderFTP() {
        func intensity(_ target: Int, absolute: Bool = false, ftp: Int = 200) -> WorkoutIntensity {
            TrainingSession("Test", .aerobic, .levels, [
                Interval("Warm up", 300, 50), Interval("Peak", 10, target, absolute: absolute),
                Interval("Recover", 300, 45)
            ]).intensity(ftp: ftp)
        }
        XCTAssertEqual(intensity(75), .easy)
        XCTAssertEqual(intensity(76), .medium)
        XCTAssertEqual(intensity(95), .medium)
        XCTAssertEqual(intensity(96), .hard)
        XCTAssertEqual(intensity(150, absolute: true), .easy)
        XCTAssertEqual(intensity(151, absolute: true), .medium)
        XCTAssertEqual(intensity(190, absolute: true), .medium)
        XCTAssertEqual(intensity(191, absolute: true), .hard)
        XCTAssertEqual(intensity(150, absolute: true, ftp: 150), .hard)
    }

    func testIntensityComposesWithSearchTimeSavedRidesAndFeaturedRanking() throws {
        var filter = WorkoutFilter(focus: .fixed, intensity: .medium, minimumMinutes: 60, maximumMinutes: 90,
                                   query: "Steady 160 W")
        let all = filter.choices(winter: false, ftp: 200)
        XCTAssertEqual(all.map { $0.workout.duration }.sorted(), [3600, 4500, 5400])
        XCTAssertTrue(filter.choices(winter: false, ftp: 220).isEmpty)
        let saved = try XCTUnwrap(all.first { $0.workout.duration == 4500 })
        XCTAssertEqual(filter.choices(winter: false, ftp: 200, savedIDs: [saved.id, UUID()]).map(\.id), [saved.id])
        XCTAssertTrue(filter.choices(winter: false, ftp: 200, savedIDs: []).isEmpty)
        filter.resetFilters()
        XCTAssertNil(filter.intensity)
        filter.intensity = .hard
        let hard = filter.choices(winter: false, ftp: 200, completions: [saved.id: 50])
        XCTAssertFalse(hard.isEmpty)
        XCTAssertTrue(hard.allSatisfy { $0.intensity(ftp: 200) == .hard })
        filter.week = 0
        XCTAssertEqual(filter.choices(winter: true, ftp: 200, savedIDs: []).map(\.id), WinterPlan.sessions.prefix(4).map(\.id))
    }

    @MainActor
    func testMyWorkoutsPersistsPerRiderWithoutChangingSetupOrBuilder() throws {
        var library = Library()
        let owner = library.rider
        library.workouts = [.endurance]
        let game = Game(previewOnly: true, previewLibrary: library)
        game.open(.training)
        let initial = game.selected
        let item = try XCTUnwrap(WorkoutLibrary.sessions.first { $0.heartPercent != nil })
        XCTAssertFalse(game.setWorkoutSaved(WinterPlan.sessions[0].id, saved: true))
        XCTAssertFalse(game.setWorkoutSaved(UUID(), saved: true))
        XCTAssertTrue(game.setWorkoutSaved(item.id, saved: true))
        XCTAssertTrue(game.setWorkoutSaved(item.id, saved: true))
        XCTAssertEqual(game.library.savedWorkoutIDs, [item.id])
        XCTAssertEqual(game.selected, initial)
        XCTAssertEqual(game.mode, .free)
        XCTAssertEqual(game.panel, .training)
        XCTAssertEqual(game.library.workouts, library.workouts)
        XCTAssertNil(game.library.rider.cyclingThresholdHR)

        let stored = try JSONEncoder().encode(game.library)
        let reopened = Game(previewOnly: true, previewLibrary: try JSONDecoder().decode(Library.self, from: stored))
        let choices = WorkoutFilter().choices(winter: false, ftp: owner.ftp, savedIDs: reopened.library.savedWorkoutIDs)
        XCTAssertEqual(choices.map(\.id), [item.id])
        XCTAssertFalse(WorkoutFilter().canSelect(try XCTUnwrap(choices.first)))
        let other = Rider()
        XCTAssertTrue(reopened.saveRider(other))
        XCTAssertTrue(reopened.library.savedWorkoutIDs.isEmpty)
        XCTAssertTrue(reopened.setWorkoutSaved(item.id, saved: true))
        XCTAssertTrue(reopened.saveRider(owner))
        XCTAssertTrue(reopened.setWorkoutSaved(item.id, saved: false))
        XCTAssertTrue(reopened.library.savedWorkoutIDs.isEmpty)
        XCTAssertTrue(reopened.saveRider(other))
        XCTAssertEqual(reopened.library.savedWorkoutIDs, [item.id])
    }

    func testFeaturedRidesUseOnlyDistinctCompletedActivitiesForCurrentRider() {
        let rider = Rider(), other = Rider()
        let item = WorkoutLibrary.sessions[0]
        func summary(_ owner: Rider, source: RideInput = .bluetooth) -> RideSummary {
            var ride = Ride(rider: owner, source: source, mode: .workout, workout: item.workout)
            ride.advance(seconds: Double(item.workout.duration), sample: .init(watts: 150, rpm: 85, bpm: 130))
            return ride.summary
        }
        let ride = summary(rider)
        var partial = summary(rider), custom = summary(rider), future = summary(rider)
        partial.workoutCompleted = false
        custom.customWorkout = true
        future.date = .distantFuture
        let history = [ride, ride, summary(rider), partial, custom, future, summary(other), summary(rider, source: .demo)]
        let counts = Progression(rider: rider, history: history).workoutCompletions
        XCTAssertEqual(counts, [item.id: 2])
        XCTAssertEqual(Progression(rider: other, history: history).workoutCompletions, [item.id: 1])
        let result = WorkoutFilter().choices(winter: false, ftp: 220, completions: counts)
        XCTAssertEqual(result.first?.id, item.id)
        XCTAssertEqual(result.dropFirst().prefix(2).map { $0.workout.name }, Array(WorkoutLibrary.classicPicks.prefix(2)))
    }

    func testBrowserFiltersAndHeartThreshold() throws {
        var filter = WorkoutFilter()
        filter.query = "seiler"
        XCTAssertEqual(filter.choices(winter: false, ftp: 220).count, 3)
        filter.query = "fatburn"
        XCTAssertFalse(filter.choices(winter: false, ftp: 220).isEmpty)
        filter.query = "vo2max"
        filter.maximumMinutes = 45
        let aerobic = filter.choices(winter: false, ftp: 220)
        XCTAssertFalse(aerobic.isEmpty)
        XCTAssertTrue(aerobic.allSatisfy { $0.focus == .vo2 && $0.workout.duration <= 2700 })
        filter.focus = .pulse
        XCTAssertTrue(filter.choices(winter: false, ftp: 220).isEmpty)
        filter.query = "Aerobic pulse"
        let choices = filter.choices(winter: false, ftp: 220)
        XCTAssertEqual(choices.count, 3)
        let item = try XCTUnwrap(choices.last)
        XCTAssertFalse(filter.canSelect(item))
        filter.threshold = "170"
        XCTAssertTrue(filter.canSelect(item))
        filter.week = 12
        XCTAssertEqual(filter.choices(winter: true, ftp: 220).map(\.id), WinterPlan.sessions.suffix(4).map(\.id))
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
        for focus in WorkoutFocus.allCases where focus != .custom {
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

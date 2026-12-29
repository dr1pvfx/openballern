import Foundation
import XCTest
@testable import OpenZwift

final class ArchivedWorkoutTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: RideRecovery.Store { .init(directory: folder.appendingPathComponent("Recovery")) }
    private let start = Date(timeIntervalSince1970: 1_796_000_000)
    private let plan = Workout(name: "Progression", blocks: [
        .init("Start", 300, 50), .init("Settle", 300, 60), .init("Build", 420, 68), .init("Effort", 180, 112)
    ])

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func archive(seconds: Double = 780.25, keepJournal: Bool = false) throws -> (Library, Ride) {
        var library = Library()
        library.riders[0].ftp = 240
        library.workouts = [plan]
        var ride = Ride(rider: library.rider, source: .bluetooth, mode: .workout,
                        workout: plan, world: .desertStraight)
        ride.advance(seconds: seconds, sample: .init(watts: 150, rpm: 82, bpm: 105))
        let writer = RideAutosave(store: store, startedAt: start)
        let summary = writer.summary(for: ride)
        if keepJournal { try writer.checkpoint(ride, finished: summary) }
        try library.record(summary, points: ride.points, in: folder)
        return (library, ride)
    }

    func testRebuildsAfterCleanupAndFinishesWithOneContinuousFIT() throws {
        let (original, ride) = try archive()
        var library = original
        let workout = try XCTUnwrap(ArchivedWorkout(library: library, customWorkouts: library.workouts))
        let files = try XCTUnwrap(library.archivedFiles(workout.summary, in: folder))
        let before = try files.map { try Data(contentsOf: $0) }
        let saved = try workout.reopen(in: library, store: store)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(try store.pending(in: library, cleanArchived: true).entries.map(\.id), [workout.id])
        XCTAssertThrowsError(try workout.reopen(in: library, store: store))
        var resumed = try Ride(recovery: store.load(workout.id))
        XCTAssertEqual(resumed.points.map(\.watts), ride.points.map(\.watts))
        XCTAssertEqual(resumed.points.map(\.heart), ride.points.map(\.heart))
        XCTAssertEqual(resumed.points.map(\.cadence), ride.points.map(\.cadence))
        XCTAssertEqual(resumed.points.map(\.erg), ride.points.map(\.erg))
        XCTAssertEqual(resumed.distance, ride.distance)
        XCTAssertEqual(resumed.joules, ride.joules)
        XCTAssertEqual(resumed.sprint.best, ride.sprint.best)
        XCTAssertEqual(resumed.elapsed, ride.elapsed)
        XCTAssertEqual(resumed.index, 2)
        XCTAssertEqual(resumed.blockElapsed, 180.25, accuracy: 1e-6)
        XCTAssertEqual(resumed.target, 163)
        XCTAssertEqual(resumed.speed, 0)
        let writer = RideAutosave(store: store, startedAt: Date(), recovered: saved)
        resumed.advance(seconds: 420, sample: .init(watts: 190, rpm: 85, bpm: 130))
        let summary = writer.summary(for: resumed)
        XCTAssertEqual(summary.workoutCompleted, true)
        XCTAssertEqual(summary.fitStartedAt, start)
        XCTAssertEqual(summary.id, workout.id)
        try writer.checkpoint(resumed, finished: summary)
        XCTAssertEqual(try store.load(workout.id).points.map(\.second), Array(1...1200))
        try library.record(summary, points: resumed.points, in: folder)
        XCTAssertEqual(library.history.map(\.id), [workout.id])
        let url = ActivityFiles(directory: folder, loadTrack: { _ in nil }).url(for: summary, kind: .virtual)
        let fit = try Data(contentsOf: url)
        XCTAssertTrue(ActivityFIT.complete(fit))
        var reader = FITReader()
        reader.read(fit)
        XCTAssertEqual(reader.recordCount, 1201)
        XCTAssertTrue(try store.pending(in: library, cleanArchived: true).entries.isEmpty)
        XCTAssertTrue(try store.ids().isEmpty)
        XCTAssertNil(ArchivedWorkout(library: library, customWorkouts: library.workouts))
    }

    func testExactCheckpointWinsAndBoundaryAdvancesToNextInterval() throws {
        let (library, ride) = try archive(seconds: 600, keepJournal: true)
        let workout = try XCTUnwrap(ArchivedWorkout(library: library, customWorkouts: library.workouts))
        let saved = try workout.reopen(in: library, store: store)
        XCTAssertEqual(saved.revision, 2)
        XCTAssertNil(saved.state.finished)
        XCTAssertEqual(saved.points, ride.points)
        XCTAssertEqual(saved.state.index, 2)
        XCTAssertEqual(saved.state.blockElapsed, 0)
        XCTAssertEqual(saved.points.last?.erg, 144)
        XCTAssertEqual(try Ride(recovery: saved).target, 163)
    }

    func testRoundedCSVAtIntervalBoundaryCanContinueFromRest() throws {
        let (original, ride) = try archive(seconds: 600)
        var library = original
        var stopped = ride
        stopped.distance = (stopped.distance * 100).rounded() / 100 - 0.003
        var summary = stopped.summary
        summary.id = original.history[0].id
        summary.fitStartedAt = start
        let last = try XCTUnwrap(stopped.points.popLast())
        stopped.points.append(RidePoint(second: last.second, watts: last.watts, cadence: last.cadence,
                                        heart: last.heart, distance: stopped.distance, speed: 0,
                                        grade: last.grade, gear: nil, erg: last.erg))
        try library.record(summary, points: stopped.points, in: folder)
        let workout = try XCTUnwrap(ArchivedWorkout(library: library, customWorkouts: [plan]))
        var resumed = try Ride(recovery: workout.reopen(in: library, store: store))
        XCTAssertEqual(resumed.points.last?.distance, stopped.distance)
        XCTAssertEqual(resumed.target, 163)
        XCTAssertEqual(resumed.blockElapsed, 0)
        resumed.advance(seconds: 1, sample: .init(watts: 0))
        XCTAssertTrue(ActivityFIT.complete(ActivityFIT.encode(summary: resumed.summary, points: resumed.points)))
    }

    func testMissingAmbiguousOrChangedPlansAndDamagedSamplesDoNotCreateRecovery() throws {
        let (original, _) = try archive(seconds: 600)
        var library = original
        XCTAssertNil(ArchivedWorkout(library: library, customWorkouts: []))
        XCTAssertNil(ArchivedWorkout(library: library, customWorkouts: [plan, plan]))
        library.riders[0].ftp += 20
        let changed = try XCTUnwrap(ArchivedWorkout(library: library, customWorkouts: [plan]))
        XCTAssertThrowsError(try changed.reopen(in: library, store: store))
        let csv = folder.appendingPathComponent(changed.id.uuidString + ".csv")
        let contents = try String(contentsOf: csv, encoding: .utf8)
        let damaged = contents.replacingOccurrences(of: "\n300,", with: "\n301,")
        try damaged.write(to: csv, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try changed.reopen(in: original, store: store))
        XCTAssertTrue(try store.ids().isEmpty)
    }
}

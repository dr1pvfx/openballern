import Foundation
import XCTest
@testable import OpenZwift

final class CareerTests: XCTestCase {
    private let sample = SensorSample(watts: 185, rpm: 87, bpm: 142)

    func testPreCareerLibraryLoadsAndRestoresOldRecordsWithoutRescoring() throws {
        let id = UUID()
        let json = """
        {"riders":[{"id":"\(id)","name":"Rider","weight":75,"ftp":220}],"active":"\(id)","workouts":[],
        "history":[{"id":"\(UUID())","riderID":"\(id)","date":700000000,"title":"Free ride","duration":800,
        "distance":8000,"ascent":116,"average":170,"peak":200,"kilojoules":136,"input":"Bluetooth"}]}
        """
        var library = try JSONDecoder().decode(Library.self, from: Data(json.utf8))
        XCTAssertNil(library.rider.kit)
        XCTAssertNil(library.rider.weeklyMinutes)
        XCTAssertNil(library.ghost)
        let before = Progression(rider: library.rider, history: library.history)
        XCTAssertEqual(before.rides, 1)
        library.restoreRecords { _ in [] }
        XCTAssertNil(library.history.first?.analytics)
        library.restoreRecords { _ in
            (1...800).map { RidePoint(second: $0, watts: 170, cadence: 80, heart: 131, distance: Double($0 * 10),
                                      speed: 10, grade: 1.0, gear: 9, erg: nil) }
        }
        let restored = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(restored.ghost?.time, 800)
        XCTAssertEqual(restored.history.first?.analytics?.best5min, 170)
        XCTAssertEqual(before, Progression(rider: restored.rider, history: restored.history))
    }

    func testCustomPlanSkippingAndCompletion() {
        let custom = Workout(name: "Free ride", blocks: [Interval("A", 10, 70), Interval("B", 5, 65)])
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout, workout: custom)
        ride.advance(seconds: 5, sample: sample)
        XCTAssertEqual(ride.summary.customWorkout, true)
        XCTAssertEqual(ride.summary.workoutCompleted, false)
        var skipped = ride
        skipped.skip()
        skipped.advance(seconds: 5, sample: sample)
        XCTAssertTrue(skipped.finished)
        XCTAssertEqual(skipped.summary.workoutCompleted, false)
        ride.advance(seconds: 10, sample: sample)
        XCTAssertEqual(ride.summary.workoutCompleted, true)
        XCTAssertEqual(ride.summary.mode, Mode.workout.rawValue)
        XCTAssertEqual(ride.summary.analytics?.best5s, 185)
        XCTAssertEqual(Ride(rider: Rider(), source: .bluetooth, mode: .workout).summary.customWorkout, false)
    }

    func testFinishAndReopenCreditSeveralLevelsOnce() async throws {
        try await MainActor.run {
            let game = Game(previewOnly: true)
            var ride = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
            ride.advance(seconds: 3800, sample: sample)
            game.showPreviewRide(ride)
            game.finish()
            let rewards = try XCTUnwrap(game.rewards)
            XCTAssertEqual(rewards.total, game.progress.xp)
            XCTAssertEqual(rewards.badgeXP, game.progress.badgeXP)
            XCTAssertTrue(rewards.missions.contains { $0.id == "week.coast" })
            XCTAssertTrue(rewards.badges.contains { $0.id == "rides.1" })
            XCTAssertGreaterThanOrEqual(game.progress.level, 3)
            XCTAssertEqual(rewards.unlocks, (2...game.progress.level).flatMap(RiderKit.unlocks))
            XCTAssertNotNil(game.library.ghost)
            game.finish()
            XCTAssertEqual(game.library.history.count, 1)
            let recovered = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(game.library))
            let restored = Game(previewOnly: true, previewLibrary: recovered)
            XCTAssertEqual(restored.progress.xp, rewards.total)
            XCTAssertNil(restored.rewards)
            let id = game.result?.id
            game.openCareer(.garage)
            XCTAssertEqual(game.panel, .career)
            game.saveKit(RiderKit(jersey: .lime))
            XCTAssertEqual(game.library.rider.kit?.jersey, .lime)
            game.close()
            XCTAssertNil(game.panel)
            XCTAssertEqual(game.result?.id, id)
            XCTAssertEqual(game.rewards?.total, rewards.total)
            game.changeRide()
            XCTAssertTrue(game.preview)
            XCTAssertNil(game.rewards)
            XCTAssertEqual(game.ride.rider.kit?.jersey, .lime)
        }
    }

    func testLocalRidersKitIsolationAndDemoExclusion() async throws {
        try await MainActor.run {
            let game = Game(previewOnly: true)
            game.saveKit(RiderKit(jersey: .gold))
            XCTAssertEqual(game.library.rider.kit, .starter)
            let firstKit = RiderKit(jersey: .mint, helmet: .pearl, frame: .cobalt)
            game.saveKit(firstKit)
            var first = game.library.rider
            first.weeklyMinutes = 45
            first.trackedChallengeID = "week.time"
            game.saveRider(first)
            let another = Rider(name: "Other")
            game.saveRider(another)
            XCTAssertEqual(game.library.rider.kit, .starter)
            XCTAssertNil(game.library.rider.trackedChallengeID)
            XCTAssertNil(game.library.ghost)
            game.start()
            game.saveRider(first)
            XCTAssertEqual(game.library.active, another.id)
            game.advancePreview(seconds: 1400)
            game.finish()
            XCTAssertNil(game.rewards)
            XCTAssertTrue(game.library.history.isEmpty)
            game.changeRide()
            game.saveRider(first)
            let library = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(game.library))
            XCTAssertEqual(library.rider.kit, firstKit)
            XCTAssertEqual(library.rider.weeklyMinutes, 45)
            XCTAssertEqual(game.ride.rider.kit, firstKit)
            XCTAssertEqual(game.progress.xp, 0)
        }
    }

    func testMilestoneAndTrackingPreviewAreTransient() {
        let rider = Rider(weeklyMinutes: 5, trackedChallengeID: "week.time")
        let p = Progression(rider: rider, history: [])
        var ride = Ride(rider: rider, source: .bluetooth, mode: .free)
        var milestones = RideMilestones()
        ride.advance(seconds: 150, sample: sample)
        milestones.update(ride: ride, progress: p)
        XCTAssertNil(milestones.current)
        XCTAssertEqual(p.tracked(for: rider, ride: ride)?.progress, 0.5)
        ride.advance(seconds: 150, sample: sample)
        milestones.update(ride: ride, progress: p)
        XCTAssertEqual(milestones.current?.id, "week.time")
        XCTAssertTrue(milestones.current?.earned == true)
        ride.advance(seconds: 7, sample: sample)
        milestones.update(ride: ride, progress: p)
        XCTAssertNil(milestones.current)
        XCTAssertEqual(p.tracked(for: rider)?.progress, 0)
        XCTAssertEqual(p.xp, 0)
    }

    func testFreeRideGhostPersistenceAndFasterLapRecords() throws {
        var library = Library()
        var ride = Ride(rider: library.rider, source: .bluetooth, mode: .free)
        ride.advance(seconds: 1450, sample: sample)
        XCTAssertEqual(ride.lap, 1)
        XCTAssertEqual(try XCTUnwrap(ride.previousLap), try XCTUnwrap(ride.summary.analytics?.bestLap), accuracy: 0.03)
        let first = ride.summary
        library.appendRide(first, points: ride.points)
        let reference = try XCTUnwrap(library.ghost)
        var faster = Ride(rider: library.rider, source: .bluetooth, mode: .free)
        faster.advance(seconds: 1400, sample: SensorSample(watts: 210, rpm: 90))
        let second = faster.summary
        var erg = second
        erg.mode = Mode.workout.rawValue
        var other = Library()
        other.appendRide(erg, points: faster.points)
        other.active = erg.riderID
        XCTAssertNil(other.ghost)
        library.appendRide(second, points: faster.points)
        XCTAssertLessThan(try XCTUnwrap(library.ghost).time, reference.time)
        let p1 = Progression(rider: library.rider, history: [first])
        let p2 = Progression(rider: library.rider, history: library.history)
        let rewards = RideRewards(before: p1, after: p2, ride: second, history: library.history)
        XCTAssertTrue(rewards.records.contains { $0.hasPrefix("Lap") })
        XCTAssertTrue(rewards.records.contains { $0.hasPrefix("1 min") })
        XCTAssertEqual(rewards.total, p2.xp - p1.xp)
        let fresh = Rider(name: "Fresh")
        library.riders.append(fresh)
        library.active = fresh.id
        XCTAssertNil(library.ghost)
        let board = LocalStanding.board(in: library)
        XCTAssertEqual(board.last?.xp, 0)
        XCTAssertEqual(board.first?.xp, p2.xp)
    }
}

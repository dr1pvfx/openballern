import AppKit
import Darwin
import Foundation
import XCTest
@testable import OpenZwift

final class RideRecoveryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let start = Date(timeIntervalSince1970: 1_796_000_000)
    private var store: RideRecovery.Store { .init(directory: directory.appendingPathComponent("Recovery")) }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    @MainActor
    func testQuitDuringOverlayLeavesOneResumableWorkoutAndNoFinishedRide() async throws {
        let game = Game(previewOnly: true)
        let workout = Workout(name: "Long intervals", blocks: [
            .init("Start", 300, 50), .init("Settle", 300, 60), .init("Build", 420, 68)
        ])
        var ride = Ride(rider: game.library.rider, source: .bluetooth, mode: .workout,
                        workout: workout, world: .desertStraight)
        ride.advance(seconds: 780.25, sample: .init(watts: 150, rpm: 82, bpm: 105))
        let backup = RideBackup(store: store, elapsed: ride.elapsed)
        game.showPreviewRide(ride, backup: backup)
        XCTAssertTrue(game.saveRideCheckpoint())
        XCTAssertTrue(game.active)
        game.desktopActive = true
        game.shift(1) // A control change between one-second samples must survive Quit.
        let delegate = RideApp(game: game)
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertTrue(game.paused)
        XCTAssertNil(game.result)
        XCTAssertTrue(game.library.history.isEmpty)
        let pending = try store.pending(in: game.library, cleanArchived: true)
        XCTAssertEqual(pending.entries.map(\.id), [backup.journal.id])
        XCTAssertTrue(try XCTUnwrap(pending.entries.first).canContinue)
        let recovery = try store.load(backup.journal.id)
        var resumed = try Ride(recovery: recovery)
        XCTAssertEqual(resumed.points, ride.points)
        XCTAssertEqual(resumed.index, 2)
        XCTAssertEqual(resumed.blockElapsed, 180.25, accuracy: 1e-6)
        XCTAssertEqual(resumed.target, game.ride.target)
        XCTAssertEqual(resumed.bias, 5)
        XCTAssertEqual(resumed.speed, 0)
        resumed.advance(seconds: 3, sample: .init(watts: 155))
        XCTAssertEqual(resumed.points.map(\.second), Array(1...783))
    }

    @MainActor
    func testCannotHideOrQuitWithUnwrittenSamples() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: store.directory)
        let game = Game(previewOnly: true)
        var ride = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
        append(4, to: &ride)
        let backup = RideBackup(store: store, elapsed: ride.elapsed)
        game.showPreviewRide(ride, backup: backup)
        XCTAssertFalse(game.saveRideCheckpoint())
        let delegate = RideApp(game: game)
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateCancel)
        XCTAssertTrue(game.paused)
        XCTAssertNotNil(game.problem)
        XCTAssertNil(game.result)
        try FileManager.default.removeItem(at: store.directory)
        XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        XCTAssertNil(game.problem)
        XCTAssertEqual(try store.load(backup.journal.id).points, ride.points)
    }

    func testFourHourRideResumesWithEveryCommittedSample() throws {
        let writer = RideAutosave(store: store, startedAt: start)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        append(14_380, to: &ride)
        try writer.checkpoint(ride)
        append(10, to: &ride)
        try writer.checkpoint(ride)
        append(10, to: &ride)
        // A crash before the next commit loses only these unwritten samples.
        let pending = try store.load(writer.id)
        XCTAssertEqual(pending.points.count, 14_390)
        var continued = try Ride(recovery: pending)
        XCTAssertEqual(continued.distance, pending.state.distance)
        XCTAssertEqual(continued.speed, 0)
        append(10, to: &continued)
        let resumed = RideAutosave(store: store, startedAt: .distantFuture, recovered: pending)
        let summary = resumed.summary(for: continued)
        try resumed.checkpoint(continued, finished: summary)
        let finished = try store.load(writer.id)
        XCTAssertEqual(finished.state.finished?.id, writer.id)
        XCTAssertEqual(finished.state.finished?.fitStartedAt, start)
        XCTAssertEqual(finished.points.map(\.second), Array(1...14_400))
        XCTAssertEqual(finished.points.first?.watts, 190)
        XCTAssertEqual(finished.points.last?.heart, 132)
        XCTAssertEqual(try store.entry(writer.id)?.canContinue, false)

        var library = Library()
        try library.record(summary, points: finished.points, in: directory)
        try library.record(summary, points: finished.points, in: directory)
        XCTAssertEqual(library.history.map(\.id), [writer.id])
        XCTAssertNotNil(library.archivedFiles(summary, in: directory))
        let files = ActivityFiles(directory: directory, loadTrack: { _ in nil })
        let fit = try files.export(summary, kind: .virtual)
        let bytes = try Data(contentsOf: fit)
        var later = summary
        later.date = summary.date.addingTimeInterval(3600)
        XCTAssertEqual(bytes, ActivityFIT.encode(summary: later, points: finished.points, includeCourseMap: false))
        var reader = FITReader()
        reader.read(bytes)
        XCTAssertEqual(reader.recordCount, 14_401) // Zero-distance start plus 14,400 measured seconds.
        XCTAssertEqual(reader.latest?.rpm, 87)
        try FileManager.default.removeItem(at: fit)
        XCTAssertNil(library.archivedFiles(summary, in: directory))
        XCTAssertEqual(try store.load(writer.id).points.count, 14_400)
    }

    func testKilledCheckpointLeavesLastCommitReadable() throws {
        let writer = RideAutosave(store: store, startedAt: start)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        append(10, to: &ride)
        try writer.checkpoint(ride)

        let file = store.directory.appendingPathComponent(writer.id.uuidString + ".sqlite")
        let input = Pipe(), output = Pipe()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        child.arguments = [file.path]
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        input.fileHandleForWriting.write(Data("""
            PRAGMA cache_size=1;
            BEGIN IMMEDIATE;
            INSERT INTO checkpoints VALUES (2, 20, randomblob(131072));
            .print ready

            """.utf8))
        let ready = expectation(description: "SQLite wrote an uncommitted checkpoint")
        DispatchQueue.global().async {
            if output.fileHandleForReading.readData(ofLength: 6) == Data("ready\n".utf8) { ready.fulfill() }
        }
        wait(for: [ready], timeout: 5)
        let journal = URL(fileURLWithPath: file.path + "-journal")
        let size = try? journal.resourceValues(forKeys: [.fileSizeKey]).fileSize
        XCTAssertGreaterThan(size ?? 0, 512)
        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertEqual(try store.load(writer.id).points.count, 10)

        append(10, to: &ride)
        try writer.checkpoint(ride)
        XCTAssertEqual(try store.load(writer.id).points.map(\.second), Array(1...20))
    }

    func testCheckpointFailureRetriesAllUnsavedSamplesAndStaleWriterCannotOverwrite() throws {
        XCTAssertEqual(try store.ids(), [])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: store.directory)
        let writer = RideAutosave(store: store, startedAt: start)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        append(1, to: &ride)
        XCTAssertThrowsError(try writer.checkpoint(ride))
        try FileManager.default.removeItem(at: store.directory)
        append(10, to: &ride)
        try writer.checkpoint(ride)
        let entry = try store.load(writer.id)
        let stale = RideAutosave(store: store, startedAt: start, recovered: entry)
        try writer.checkpoint(ride)
        append(1, to: &ride)
        XCTAssertThrowsError(try stale.checkpoint(ride))
        try writer.checkpoint(ride)
        XCTAssertEqual(try store.load(writer.id).points.map(\.second), Array(1...12))
    }

    @MainActor
    func testSchedulingProtectsTheFirstSecondThenCommitsEveryTenSamples() async throws {
        let backup = RideBackup(store: store)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        append(1, to: &ride)
        let first = expectation(description: "Initial recovery checkpoint")
        backup.checkpoint(ride, now: 1) { result in
            if case .failure(let error) = result { XCTFail(error.localizedDescription) }
            first.fulfill()
        }
        await fulfillment(of: [first], timeout: 5)
        append(9, to: &ride)
        backup.checkpoint(ride, now: 10) { _ in XCTFail("The regular interval has not elapsed") }
        XCTAssertEqual(try store.load(backup.journal.id).points.count, 1)
        append(1, to: &ride)
        let second = expectation(description: "Scheduled recovery checkpoint")
        backup.checkpoint(ride, now: 11) { result in
            if case .failure(let error) = result { XCTFail(error.localizedDescription) }
            second.fulfill()
        }
        await fulfillment(of: [second], timeout: 5)
        XCTAssertEqual(try store.load(backup.journal.id).points.count, 11)
        append(4, to: &ride)
        try backup.flush(ride)
        XCTAssertEqual(try store.load(backup.journal.id).points.count, 15)
        append(24, to: &ride)
        XCTAssertFalse(backup.needsPause(ride))
        append(1, to: &ride)
        XCTAssertTrue(backup.needsPause(ride))
        try backup.flush(ride)
        XCTAssertFalse(backup.needsPause(ride))
    }

    func testArchivedFITNeedsValidChecksumBeforeRemovingTheBackup() throws {
        let writer = RideAutosave(store: store, startedAt: start)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        append(2, to: &ride)
        let summary = writer.summary(for: ride)
        try writer.checkpoint(ride, finished: summary)
        var library = Library()
        try library.record(summary, points: ride.points, in: directory)
        let fit = ActivityFiles(directory: directory, loadTrack: { _ in nil }).url(for: summary, kind: .virtual)
        var damaged = try Data(contentsOf: fit)
        damaged[20] ^= 0x40
        try damaged.write(to: fit)
        XCTAssertEqual(try store.pending(in: library, cleanArchived: true).entries.map(\.id), [writer.id])
        try library.record(summary, points: ride.points, in: directory)
        XCTAssertTrue(try store.pending(in: library).entries.isEmpty)
        XCTAssertEqual(try store.ids(), [writer.id])
        XCTAssertTrue(try store.pending(in: library, cleanArchived: true).entries.isEmpty)
        XCTAssertTrue(try store.ids().isEmpty)
    }

    func testWorkoutRestoresPositionAndUsesExactGPXWithoutRouteLibrary() throws {
        let track = try RealTrack(name: "Coast road", coordinates: [
            .init(latitude: 53.55, longitude: 10, elevation: 3),
            .init(latitude: 53.56, longitude: 10, elevation: 12)
        ])
        let workout = Workout(name: "Evening", blocks: [.init("One", 10, 55), .init("Two", 40, 90)])
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout, workout: workout,
                        world: .real(track), routeOffset: 120)
        ride.shift(1)
        ride.advance(seconds: 12.5, sample: .init(watts: 185, rpm: 82, bpm: 105))
        let writer = RideAutosave(store: store, startedAt: start)
        try writer.checkpoint(ride)
        var restored = try Ride(recovery: store.load(writer.id))
        XCTAssertEqual(restored.index, 1)
        XCTAssertEqual(restored.blockElapsed, 2.5, accuracy: 1e-8)
        XCTAssertEqual(restored.target, ride.target)
        XCTAssertGreaterThan(ride.peakSpeed, 0)
        XCTAssertEqual(restored.peakSpeed, ride.peakSpeed)
        XCTAssertEqual(restored.routeOffset, 120)
        XCTAssertEqual(restored.world.track?.samples, track.samples)
        XCTAssertEqual(restored.summary.customWorkout, true)
        restored.advance(seconds: 2, sample: .init(watts: 190, rpm: 83, bpm: 106))
        XCTAssertEqual(restored.points.map(\.second), Array(1...14))
        XCTAssertFalse(ActivityFIT.encode(summary: writer.summary(for: restored), points: restored.points,
                                          track: restored.world.track).isEmpty)
    }

    func testFreeRoamRestoresFixesAndWaitsForCoverageBeforeMoving() throws {
        let origin = RoamStart(name: "Loop", latitude: 53.55, longitude: 10, bearing: 0)
        let track = try RealTrack(roam: origin)
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[SIMD2(0, -90), SIMD2(0, 90)]])
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(track))
        let scenery = RealSceneryMesh.build(track: track, distance: 0, features: [street],
                                            tiles: [:], mapped: true, partial: false, revision: 1,
                                            roam: ride.roam?.pose)
        let sample = SensorSample(watts: 195, rpm: 84)
        ride.installScenery(scenery)
        ride.advance(seconds: 5.2, sample: sample)
        let writer = RideAutosave(store: store, startedAt: start)
        try writer.checkpoint(ride)
        var restored = try Ride(recovery: store.load(writer.id))
        XCTAssertEqual(restored.world.track?.id, track.id)
        XCTAssertEqual(restored.location, ride.location)
        XCTAssertEqual(restored.roamTrace?.points, ride.roamTrace?.points)
        restored.advance(seconds: 2, sample: sample)
        XCTAssertEqual(restored.elapsed, ride.elapsed)
        restored.installScenery(scenery)
        restored.advance(seconds: 2, sample: sample)
        XCTAssertEqual(restored.roamTrace?.points.count, 7)
        XCTAssertFalse(ActivityFIT.encode(summary: writer.summary(for: restored), points: restored.points,
                                          roam: restored.roamTrace).isEmpty)
    }

    private func append(_ count: Int, to ride: inout Ride) {
        let end = ride.points.count + count
        for second in (ride.points.count + 1)...end {
            ride.points.append(RidePoint(second: second, watts: 190, cadence: 87, heart: 132, distance: Double(second * 6),
                                         speed: 6, grade: 1, gear: 8, erg: nil))
        }
        ride.elapsed = Double(end)
        ride.distance = Double(end * 6)
        ride.joules = Double(end * 190)
        ride.peak = 190
    }
}

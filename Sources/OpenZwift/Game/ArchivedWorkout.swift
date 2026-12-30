import Foundation

/// Older Mac versions could finalize a ride on a window transition. After
/// launch cleanup only the History summary, CSV and FIT files remain.
struct ArchivedWorkout: Identifiable {
    let summary: RideSummary
    let plan: Workout
    var id: UUID { summary.id }

    init?(library: Library, customWorkouts: [Workout]) {
        guard let item = library.history.first(where: { $0.riderID == library.active }),
              item.input == RideInput.bluetooth.rawValue, item.mode == Mode.workout.rawValue,
              item.workoutCompleted == false, item.workoutStats == nil,
              item.routeID == nil, item.freeRoam != true, let course = item.course, course.track == nil,
              item.fitStartedAt != nil, item.fitDuration != nil, item.joules != nil else { return nil }
        let workout: Workout
        if let id = item.workoutID {
            guard let session = WorkoutLibrary.byID[id], session.heartPercent == nil else { return nil }
            workout = session.workout
        } else {
            let plans = item.customWorkout == true ? customWorkouts : Workout.presets
            let matches = plans.filter { $0.name == item.title }
            guard matches.count == 1, let match = matches.first else { return nil }
            workout = match
        }
        guard workout.valid, workout.name == item.title, (1..<workout.duration).contains(item.duration) else { return nil }
        summary = item
        plan = workout
    }

    enum Failure: LocalizedError {
        case invalidArchive, changedPlan
        var errorDescription: String? {
            switch self {
            case .invalidArchive: "The saved ride is incomplete or inconsistent. Its original files are unchanged."
            case .changedPlan: "The recorded targets don’t match this workout and FTP. Check the plan before resuming."
            }
        }
    }

    /// Validate every measured second before creating a journal. Never alter
    /// the archived files to make a ride appear in Interrupted rides.
    func reopen(in library: Library, store: RideRecovery.Store) throws -> RideRecovery {
        let folder = store.directory.deletingLastPathComponent()
        guard library.active == summary.riderID, library.rider.valid,
              library.archivedFiles(summary, in: folder) != nil,
              let start = summary.fitStartedAt else { throw Failure.invalidArchive }
        let writer: RideAutosave
        let ride: Ride
        if try store.ids().contains(id) {
            // Before the next launch the exact checkpoint may still exist.
            // Never replace a newer recovery with the shorter archive.
            let saved = try store.load(id)
            guard saved.state.finished?.id == id, saved.header.rider.id == summary.riderID,
                  saved.header.startedAt == start, saved.points.count == summary.duration,
                  saved.header.mode == Mode.workout.rawValue, !saved.state.skipped,
                  saved.state.workoutStats == nil else { throw Failure.invalidArchive }
            ride = try Ride(recovery: saved)
            writer = RideAutosave(store: store, startedAt: start, recovered: saved)
        } else {
            let url = folder.appendingPathComponent(id.uuidString + ".csv")
            let points = try Library.decodeCSV(String(contentsOf: url, encoding: .utf8))
            ride = try rebuild(rider: library.rider, start: start, points: points)
            writer = RideAutosave(store: store, id: id, startedAt: start)
        }
        guard !ride.finished else { throw Failure.invalidArchive }
        try writer.checkpoint(ride)
        return try store.load(id)
    }

    private func rebuild(rider: Rider, start: Date, points: [RidePoint]) throws -> Ride {
        let offset = summary.routeOffset ?? 0
        guard let world = summary.course, (0..<world.length).contains(offset),
              let elapsed = summary.fitDuration, floor(elapsed) == Double(summary.duration),
              points.count == summary.duration, let joules = summary.joules,
              (0...4000 * elapsed).contains(joules), (0...4000).contains(summary.peak),
              (0...100).contains(summary.peakSpeed ?? 0), (0...100 * elapsed).contains(summary.distance),
              (0...summary.distance).contains(summary.ascent) else { throw Failure.invalidArchive }
        var points = points
        var index = 0, blockStart = 0
        var distance = 0.0
        for (i, point) in points.enumerated() {
            guard point.second == i + 1, (0...summary.peak).contains(point.watts),
                  (0...255).contains(point.heart ?? 0), (0...255).contains(point.cadence ?? 0),
                  (0...100).contains(point.speed), (-100...100).contains(point.grade),
                  point.distance >= distance, point.distance <= summary.distance + 0.0050001,
                  point.distance - distance <= 100 else { throw Failure.invalidArchive }
            distance = point.distance
            // CSV rounds metres to hundredths. A stationary finish can
            // otherwise put the next exact sample behind the rounded one.
            if distance > summary.distance {
                points[i] = RidePoint(second: point.second, watts: point.watts, cadence: point.cadence,
                                      heart: point.heart, distance: summary.distance, speed: point.speed,
                                      grade: point.grade, gear: point.gear, erg: point.erg)
            }
            let block = plan.blocks[index]
            // A sample on a boundary belongs to the interval that just ended.
            guard point.gear == nil, point.erg == block.watts(ftp: rider.ftp) else { throw Failure.changedPlan }
            if point.second == blockStart + block.seconds {
                blockStart = point.second
                index += 1
            }
        }
        guard summary.distance - distance <= 100 else { throw Failure.invalidArchive }
        let laps = CourseLapTimes(points: points, length: world.length, routeOffset: offset)
        let initial = Ride(rider: rider, source: .bluetooth, mode: .workout, workout: plan,
                           world: world, routeOffset: offset)
        let state = RideRecovery.State(
            savedAt: summary.date, elapsed: elapsed, distance: summary.distance, ascent: summary.ascent,
            joules: joules, peak: summary.peak, index: index, bias: 0, freeERGWatts: initial.freeERGWatts,
            trafficReports: summary.trafficReports ?? 0, blockElapsed: elapsed - Double(blockStart),
            lapStart: laps.lapStart ?? 0, previousLap: laps.previousLap, freeERGEnabled: false,
            skipped: false, assisted: summary.assisted ?? false, sprint: SprintClock(best: summary.bestSprint),
            roam: nil, finished: nil, peakSpeed: summary.peakSpeed, intensityChanges: summary.intensityChanges)
        return try Ride(recovery: RideRecovery(id: id, header: initial.recoveryHeader(startedAt: start),
                                              state: state, points: points, fixes: [], revision: 0))
    }
}

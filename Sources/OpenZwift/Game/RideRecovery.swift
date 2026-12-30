import Darwin
import Foundation
import SQLite3

struct RideRecovery {
    let id: UUID
    let header: Header
    let state: State
    let points: [RidePoint]
    let fixes: [GeoPoint]
    let revision: Int

    func restore() throws -> (ride: Ride, summary: RideSummary) {
        let ride = try Ride(recovery: self)
        if let finished = state.finished { return (ride, finished) }
        var summary = ride.summary
        summary.id = id
        summary.date = state.savedAt
        summary.fitStartedAt = header.startedAt
        return (ride, summary)
    }

    struct Header: Codable {
        var version = 1
        let startedAt: Date
        let rider: Rider
        let title: String
        let mode: String
        let blocks: [Interval]
        let customWorkout: Bool
        let world: String
        let courseName: String
        let routeOffset: Double
        let track: Data?
        let roamStart: RoamStart?
        var workoutID: UUID? = nil

        func restoreWorld() throws -> RideWorld {
            if world.hasPrefix("gpx-") {
                let id = String(world.dropFirst(4))
                if let roamStart { return .real(try RealTrack(roam: roamStart, recoveryID: id)) }
                if let track { return .real(try RealTrackStore.decodeArchive(track, id: id)) }
                throw CocoaError(.fileReadCorruptFile)
            }
            guard let course = RideWorld.allCases.first(where: { $0.rawValue == world }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return course
        }
    }

    struct State: Codable {
        let savedAt: Date
        let elapsed, distance, ascent, joules: Double
        let peak, index, bias, freeERGWatts, trafficReports: Int
        let blockElapsed, lapStart: Double
        let previousLap: Double?
        let freeERGEnabled, skipped, assisted: Bool
        let sprint: SprintClock
        let roam: RoamState.Recovery?
        var finished: RideSummary?
        var pulseOffset: Int? = nil
        var lastDrinkBreak: Double? = nil
        var peakSpeed: Double? = nil
        var workoutStats: WorkoutStats? = nil
        var intensityChanges: [WorkoutIntensityChange]? = nil
    }

    struct Entry: Identifiable {
        let id: UUID
        let header: Header
        let state: State
        var duration: Int { Int(state.elapsed) }
        var canContinue: Bool { state.finished == nil }
    }

    private struct Chunk: Codable {
        let state: State
        let points: [RidePoint]
        let fixes: [GeoPoint]
    }

    private struct Row {
        let revision, sampleCount: Int
        let payload: Data
    }

    struct Store {
        let directory: URL
        static let local = Store(directory: Library.folder.appendingPathComponent("Ride Recovery", isDirectory: true))

        private func url(_ id: UUID) -> URL {
            directory.appendingPathComponent(id.uuidString).appendingPathExtension("sqlite")
        }

        func ids() throws -> [UUID] {
            let files: [URL]
            do { files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
            catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) { return [] }
            return files.filter { $0.pathExtension == "sqlite" }
                .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        }

        func pending(in library: Library, cleanArchived: Bool = false) throws -> (entries: [Entry], unreadable: Int) {
            var entries = [Entry]()
            var unreadable = 0
            let activities = directory.deletingLastPathComponent()
            let history = Dictionary(library.history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for id in try ids() {
                do {
                    guard let entry = try entry(id) else { continue }
                    // A reopened workout can still have exactly the archived
                    // sample count until the first new second is recorded.
                    if let archived = history[id],
                       archived.duration > entry.duration || (archived.duration == entry.duration && !entry.canContinue),
                       let files = library.archivedFiles(archived, in: activities) {
                        // Verify and flush the archive before retiring the journal.
                        // Relaunch alone does not force the OS to write cached files.
                        if cleanArchived, files.allSatisfy({ sync($0) }), sync(activities) { try? remove(id) }
                    } else { entries.append(entry) }
                } catch { unreadable += 1 }
            }
            return (entries.sorted { $0.header.startedAt > $1.header.startedAt }, unreadable)
        }

        func entry(_ id: UUID) throws -> Entry? {
            let db = try database(id)
            guard try db.hasCheckpoints, let header = try readHeader(db),
                  let latest = try db.rows("WHERE revision > 0 ORDER BY revision DESC LIMIT 1").first else { return nil }
            let state = try JSONDecoder().decode(Chunk.self, from: latest.payload).state
            try validate(state, count: latest.sampleCount)
            return Entry(id: id, header: header, state: state)
        }

        func load(_ id: UUID) throws -> RideRecovery {
            let db = try database(id)
            guard try db.hasCheckpoints, let header = try readHeader(db) else { throw CocoaError(.fileReadCorruptFile) }
            var points = [RidePoint](), fixes = [GeoPoint]()
            var last: State?
            var revision = 0
            let decoder = JSONDecoder()
            for row in try db.rows("WHERE revision > 0 ORDER BY revision") {
                guard row.revision == revision + 1 else { throw CocoaError(.fileReadCorruptFile) }
                let chunk = try decoder.decode(Chunk.self, from: row.payload)
                guard row.sampleCount == points.count + chunk.points.count,
                      chunk.points.enumerated().allSatisfy({ $0.element.second == points.count + $0.offset + 1 }),
                      chunk.fixes.count == (header.roamStart == nil ? 0 : chunk.points.count) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try validate(chunk.state, count: row.sampleCount)
                points.append(contentsOf: chunk.points)
                fixes.append(contentsOf: chunk.fixes)
                last = chunk.state
                revision = row.revision
            }
            guard let state = last else { throw CocoaError(.fileReadCorruptFile) }
            return RideRecovery(id: id, header: header, state: state, points: points, fixes: fixes, revision: revision)
        }

        fileprivate func save(_ id: UUID, header: Header, state: State, ride: Ride,
                              after revision: Int, samples: Int) throws {
            let count = ride.points.count
            try validate(state, count: count)
            let points = Array(ride.points.dropFirst(samples))
            let fixes = ride.roam.map { Array($0.fixes.dropFirst(samples)) } ?? []
            guard samples <= count, ride.points.last?.second == count,
                  (header.roamStart == nil ? fixes.isEmpty : fixes.count == points.count) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let encoder = JSONEncoder()
            let chunk = try encoder.encode(Chunk(state: state, points: points, fixes: fixes))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if revision == 0 {
                let parent = directory.deletingLastPathComponent()
                guard sync(parent, allowStandard: true), sync(parent.deletingLastPathComponent(), allowStandard: true) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            let db = try database(id, create: revision == 0)
            try db.execute("PRAGMA journal_mode=DELETE; BEGIN IMMEDIATE")
            // Closing the connection rolls back on any throw. Header, samples and
            // the corresponding resume state become visible in one transaction.
            if revision == 0 {
                try db.execute("""
                    CREATE TABLE checkpoints(revision INTEGER PRIMARY KEY, sample_count INTEGER NOT NULL, payload BLOB NOT NULL)
                    """)
                try db.insert(Row(revision: 0, sampleCount: 0, payload: encoder.encode(header)))
            }
            try db.insert(Row(revision: revision + 1, sampleCount: count, payload: chunk))
            try db.execute("COMMIT")
        }

        func remove(_ id: UUID) throws { try FileManager.default.removeItem(at: url(id)) }

        private func database(_ id: UUID, create: Bool = false) throws -> Database {
            let db = try Database(url(id), create: create)
            // Read connections can also have to roll back an interrupted write.
            try db.execute("PRAGMA fullfsync=ON; PRAGMA synchronous=EXTRA")
            return db
        }

        private func sync(_ url: URL, allowStandard: Bool = false) -> Bool {
            let fd = open(url.path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            return fcntl(fd, F_FULLFSYNC) == 0 || (allowStandard && fsync(fd) == 0)
        }

        private func readHeader(_ db: Database) throws -> Header? {
            guard let row = try db.rows("WHERE revision = 0").first else { return nil }
            let header = try JSONDecoder().decode(Header.self, from: row.payload)
            guard header.version == 1, header.rider.valid else { throw CocoaError(.fileReadCorruptFile) }
            return header
        }

        private func validate(_ state: State, count: Int) throws {
            guard (1...4_294_967).contains(count), state.elapsed.isFinite, state.elapsed.rounded(.down) == Double(count),
                  state.distance >= 0, state.ascent >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    private final class Database {
        private let db: OpaquePointer

        init(_ file: URL, create: Bool = false) throws {
            var handle: OpaquePointer?
            let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0)
            let code = sqlite3_open_v2(file.path, &handle, flags, nil)
            guard code == SQLITE_OK, let handle else {
                if let handle { sqlite3_close(handle) }
                throw Failure(code: code, message: "Couldn’t open the local ride backup.")
            }
            db = handle
            sqlite3_busy_timeout(db, 1000)
        }

        deinit { sqlite3_close(db) }

        private struct Failure: LocalizedError {
            let code: Int32
            let message: String
            var errorDescription: String? { "\(message) (SQLite \(code))" }
        }

        private func check(_ actual: Int32, expected: Int32 = SQLITE_OK) throws {
            guard actual == expected else {
                throw Failure(code: actual, message: String(cString: sqlite3_errmsg(db)))
            }
        }

        func execute(_ sql: String) throws { try check(sqlite3_exec(db, sql, nil, nil, nil)) }

        private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
            var statement: OpaquePointer?
            try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
            guard let statement else { throw CocoaError(.fileReadCorruptFile) }
            defer { sqlite3_finalize(statement) }
            return try body(statement)
        }

        var hasCheckpoints: Bool {
            get throws {
                try statement("SELECT 1 FROM sqlite_master WHERE type='table' AND name='checkpoints'") {
                    let code = sqlite3_step($0)
                    if code == SQLITE_ROW { return true }
                    try check(code, expected: SQLITE_DONE)
                    return false
                }
            }
        }

        func rows(_ clause: String) throws -> [Row] {
            try statement("SELECT revision, sample_count, payload FROM checkpoints " + clause) { stmt in
                var result = [Row]()
                var code = sqlite3_step(stmt)
                while code == SQLITE_ROW {
                    guard let blob = sqlite3_column_blob(stmt, 2) else { throw CocoaError(.fileReadCorruptFile) }
                    result.append(Row(revision: Int(sqlite3_column_int64(stmt, 0)),
                                      sampleCount: Int(sqlite3_column_int64(stmt, 1)),
                                      payload: Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))))
                    code = sqlite3_step(stmt)
                }
                try check(code, expected: SQLITE_DONE)
                return result
            }
        }

        func insert(_ row: Row) throws {
            try statement("INSERT INTO checkpoints VALUES (?, ?, ?)") { stmt in
                try check(sqlite3_bind_int64(stmt, 1, Int64(row.revision)))
                try check(sqlite3_bind_int64(stmt, 2, Int64(row.sampleCount)))
                // The bytes outlive sqlite3_step; SQLite does not need its own copy.
                try row.payload.withUnsafeBytes { bytes in
                    try check(sqlite3_bind_blob64(stmt, 3, bytes.baseAddress, UInt64(bytes.count), nil))
                    defer { sqlite3_clear_bindings(stmt) }
                    try check(sqlite3_step(stmt), expected: SQLITE_DONE)
                }
            }
        }
    }
}

/// Disk work and its sample cursor live on the same queue. A failed
/// checkpoint leaves the cursor in place so the next attempt includes it.
final class RideAutosave {
    let id: UUID
    let startedAt: Date
    private let store: RideRecovery.Store
    private let queue = DispatchQueue(label: "app.openballern.ride-autosave", qos: .utility)
    private var header: RideRecovery.Header?
    private var revision: Int
    private var samples: Int

    init(store: RideRecovery.Store, id: UUID = UUID(), startedAt: Date, recovered: RideRecovery? = nil) {
        self.store = store
        self.id = recovered?.id ?? id
        self.startedAt = recovered?.header.startedAt ?? startedAt
        header = recovered?.header
        revision = recovered?.revision ?? 0
        samples = recovered?.points.count ?? 0
    }

    func checkpoint(_ ride: Ride, finished: RideSummary? = nil) throws {
        try queue.sync { try write(ride, finished: finished) }
    }

    func checkpoint(_ ride: Ride, completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { completion(Result { try self.write(ride, finished: nil) }) }
    }

    private func write(_ ride: Ride, finished: RideSummary?) throws {
        guard !ride.points.isEmpty else { return }
        let header = try self.header ?? ride.recoveryHeader(startedAt: startedAt)
        self.header = header
        var state = ride.recoveryState
        state.finished = finished
        try store.save(id, header: header, state: state, ride: ride, after: revision, samples: samples)
        revision += 1
        samples = ride.points.count
    }

    func summary(for ride: Ride) -> RideSummary {
        var summary = ride.summary
        summary.id = id
        // FIT uses a continuous active clock. Preserve the start timestamp
        // across pauses, sleep and relaunch, and omit downtime from the file.
        summary.fitStartedAt = startedAt
        return summary
    }
}

@MainActor
final class RideBackup {
    let journal: RideAutosave
    private static let interval = 10
    private static let pauseAt = 25
    private var committedSamples: Int
    private var writing = false
    private var urgent = false
    private var failed = false
    private var attemptedAt = -Double.infinity

    init(store: RideRecovery.Store, elapsed: Double = 0, recovered: RideRecovery? = nil) {
        journal = RideAutosave(store: store, startedAt: Date().addingTimeInterval(-elapsed), recovered: recovered)
        committedSamples = recovered?.points.count ?? 0
    }

    func needsPause(_ ride: Ride) -> Bool { ride.points.count - committedSamples >= Self.pauseAt }

    func checkpoint(_ ride: Ride, now: Double, flush: Bool = false,
                    completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        urgent = urgent || flush
        let count = ride.points.count
        guard !writing, count > committedSamples,
              urgent || (failed && now - attemptedAt >= 2) ||
                  (!failed && (committedSamples == 0 || count - committedSamples >= Self.interval)) else { return }
        urgent = false
        writing = true
        attemptedAt = now
        journal.checkpoint(ride) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.writing = false
                switch result {
                case .success:
                    self.committedSamples = max(count, self.committedSamples)
                    self.failed = false
                case .failure:
                    if self.committedSamples >= count { return }
                    self.failed = true
                }
                completion(result)
            }
        }
    }

    func flush(_ ride: Ride, includeState: Bool = false) throws {
        // A quit or window switch can occur between samples, just after an
        // interval change. Save that state even when no new point is due.
        guard includeState || ride.points.count > committedSamples else { return }
        try journal.checkpoint(ride)
        committedSamples = ride.points.count
        failed = false
        urgent = false
    }
}

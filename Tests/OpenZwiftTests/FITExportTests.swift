import Foundation
import XCTest
@testable import OpenZwift

final class FITExportTests: XCTestCase {
    private let summary = RideSummary(
        date: Date(timeIntervalSince1970: 1_700_000_003), riderID: UUID(), title: "Synthetic ride",
        duration: 3, distance: 22.64, ascent: 2.7, average: 210, peak: 230, kilojoules: 1,
        ftp: nil, input: "Synthetic"
    )
    private let points = [
        RidePoint(second: 1, watts: 190, cadence: nil, heart: 121, distance: 7.23,
                  speed: 7.15, grade: -2.30, gear: 12, erg: nil),
        RidePoint(second: 2, watts: 210, cadence: 93, heart: nil, distance: 15.10,
                  speed: 8.03, grade: 0, gear: 13, erg: nil),
        RidePoint(second: 3, watts: 230, cadence: 87, heart: 127, distance: 22.64,
                  speed: 7.56, grade: 4.01, gear: 14, erg: nil)
    ]

    func testHeaderIntegrityAndSensorRoundTrip() {
        let data = ActivityFIT.encode(summary: summary, points: points)
        guard data.count > 16 else { XCTFail("Missing FIT output"); return }
        XCTAssertEqual(data[0], 14)
        XCTAssertEqual(data[8..<12], Data(".FIT".utf8))
        let size = data[4..<8].reversed().reduce(0) { ($0 << 8) | Int($1) }
        XCTAssertEqual(size, data.count - 16)
        XCTAssertEqual(checksum(data.prefix(14)), 0)
        XCTAssertEqual(checksum(data), 0)
        var damaged = data
        damaged[damaged.count - 3] ^= 0x40
        XCTAssertNotEqual(checksum(damaged), 0)

        var reader = FITReader()
        for length in 1...data.count {
            reader.read(data.prefix(length))
            if reader.recordCount == 1 {
                XCTAssertEqual(reader.latest, SensorSample())
            } else if reader.recordCount > 1 {
                let point = points[reader.recordCount - 2]
                XCTAssertEqual(reader.latest, SensorSample(watts: point.watts, rpm: point.cadence, bpm: point.heart))
            }
        }
        XCTAssertEqual(reader.recordCount, 4)
        XCTAssertEqual(reader.offset, data.count - 2)
    }

    func testSummaryLastOrderingAndProfileFields() throws {
        let messages = try decode(ActivityFIT.encode(summary: summary, points: points))
        XCTAssertEqual(messages.map(\.global), [0, 21, 20, 20, 20, 20, 21, 19, 18, 34])
        guard messages.count == 10 else { return }
        let start = 1_068_934_400 // 2023-11-14 22:13:20 UTC in FIT epoch seconds
        XCTAssertEqual(messages[0].fields[0], 4)
        XCTAssertEqual(messages[0].fields[1], 255)
        XCTAssertEqual(messages[0].fields[4], start)
        XCTAssertEqual(messages[1].fields[1], 0)
        XCTAssertEqual(messages[6].fields[1], 4)
        XCTAssertEqual(messages[2].fields[5], 0)
        for (i, record) in messages[2...5].enumerated() {
            XCTAssertEqual(record.fields[253], start + i)
            XCTAssertNil(record.fields[0], "No latitude without a known course")
            XCTAssertNil(record.fields[1], "No longitude without a known course")
        }
        XCTAssertEqual(messages[3].fields[9], 65536 - 230)
        XCTAssertEqual(messages[4].fields[6], 8030)
        XCTAssertEqual(messages[5].fields[5], 2264)
        for summary in messages[7...8] {
            XCTAssertEqual(summary.fields[253], start + 3)
            XCTAssertEqual(summary.fields[2], start)
            XCTAssertEqual(summary.fields[7], 3000)
            XCTAssertEqual(summary.fields[8], 3000)
            XCTAssertEqual(summary.fields[9], 2264)
        }
        let lap = messages[7].fields
        XCTAssertEqual(lap[21], 3)
        XCTAssertEqual(lap[25], 2)
        XCTAssertEqual(lap[39], 58)
        let session = messages[8].fields
        XCTAssertEqual(session[5], 2)
        XCTAssertEqual(session[6], 58)
        XCTAssertEqual(session[16], 124)
        XCTAssertEqual(session[18], 90)
        XCTAssertEqual(session[20], 210)
        XCTAssertEqual(session[21], 230)
        XCTAssertEqual(session[22], 3)
        XCTAssertEqual(session[26], 1)
        XCTAssertEqual(session[48], 630)
        XCTAssertEqual(messages[9].fields[253], start + 3)
        XCTAssertEqual(messages[9].fields[1], 1)
    }

    func testWorkoutAndFreeRideShareOneFITTimerAndRecording() throws {
        let workout = Workout(name: "Spin", blocks: [.init("Steady", 5, 70)])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RideRecovery.Store(directory: directory.appendingPathComponent("Recovery"))
        let writer = RideAutosave(store: store, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        var library = Library()
        var ride = Ride(rider: library.rider, source: .bluetooth, mode: .workout, workout: workout)
        ride.advance(seconds: 4, sample: .init(watts: 180, rpm: 85))
        try writer.checkpoint(ride)
        ride.advance(seconds: 1, sample: .init(watts: 180, rpm: 85))
        XCTAssertFalse(ride.finished)
        ride.advance(seconds: 3.25, sample: .init(watts: 240, rpm: 95))
        try writer.checkpoint(ride)
        let saved = try store.load(writer.id)
        XCTAssertNil(saved.state.finished)
        let (continued, summary) = try saved.restore()
        XCTAssertFalse(continued.finished)
        XCTAssertEqual(summary.workoutStats?.duration, 5)
        try library.record(summary, points: continued.points, in: directory)
        XCTAssertEqual(library.history.map(\.id), [writer.id])
        let files = ActivityFiles(directory: directory, loadTrack: { _ in nil })
        let url = try files.export(summary, kind: .virtual)
        let messages = try decode(Data(contentsOf: url))
        let records = messages.filter { $0.global == 20 }
        XCTAssertEqual(records.count, 9) // Start, five workout seconds, three free ride seconds.
        XCTAssertEqual(records.dropFirst().compactMap { $0.fields[7] }, [180, 180, 180, 180, 180, 240, 240, 240])
        XCTAssertEqual(messages.filter { $0.global == 21 }.compactMap { $0.fields[1] }, [0, 4])
        let sessions = messages.filter { $0.global == 18 }
        XCTAssertEqual(sessions.count, 1)
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.fields[2], 1_068_934_400)
        XCTAssertEqual(session.fields[8], 8250)
        XCTAssertEqual(session.fields[9], Int((ride.distance * 100).rounded()))
        XCTAssertEqual(session.fields[48], 1680)
    }

    func testBuiltInCoursePreservesFractionalTimeWorkAndElevationWithoutCoordinates() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .fjord, routeOffset: 300)
        ride.advance(seconds: 2.25, sample: SensorSample(watts: 301, rpm: 83, bpm: 132))
        ride.advance(seconds: 3.15, sample: SensorSample(watts: 182, rpm: 73))
        let saved = try JSONDecoder().decode(RideSummary.self, from: JSONEncoder().encode(ride.summary))
        let bytes = ActivityFIT.encode(summary: saved, points: ride.points, includeCourseMap: false)
        let messages = try decode(bytes)
        let records = messages.filter { $0.global == 20 }
        XCTAssertEqual(records.count, 6)
        let distances = [0] + ride.points.dropLast().map(\.distance) + [ride.distance]
        for (record, distance) in zip(records, distances) {
            XCTAssertNil(record.fields[0])
            XCTAssertNil(record.fields[1])
            XCTAssertEqual(record.fields[5], Int((distance * 100).rounded()))
            let height = ride.world.elevation(at: ride.routeOffset + distance)
            XCTAssertEqual(record.fields[2], Int(((height + 500) * 5).rounded()))
        }
        let descent = ride.ascent + ride.world.elevation(at: ride.routeOffset) - ride.world.elevation(at: ride.routeDistance)
        XCTAssertGreaterThan(ride.peakSpeed, try XCTUnwrap(ride.points.map(\.speed).max()))
        for message in messages where message.global == 19 || message.global == 18 {
            let lap = message.global == 19
            XCTAssertEqual(message.fields[7], 5400)
            XCTAssertEqual(message.fields[8], 5400)
            XCTAssertEqual(message.fields[9], records.last?.fields[5])
            XCTAssertEqual(message.fields[11], ride.estimatedCalories)
            XCTAssertEqual(message.fields[lap ? 13 : 14], Int((ride.distance / 5.4 * 1000).rounded()))
            XCTAssertEqual(message.fields[lap ? 14 : 15], Int((ride.peakSpeed * 1000).rounded()))
            XCTAssertEqual(message.fields[lap ? 22 : 23], Int(descent.rounded()))
            XCTAssertEqual(message.fields[lap ? 41 : 48], 1251)
        }
        XCTAssertEqual(messages.last?.fields[0], 5400)
    }

    func testEveryBuiltInCourseMapsAcrossTheLapSeam() throws {
        XCTAssertEqual(RideWorld.allCases.count, 186)
        for world in RideWorld.allCases {
            var ride = summary
            ride.course = world
            ride.routeOffset = world.length - 10
            XCTAssertEqual(ride.exportKind, .realLife, world.id)
            let data = ActivityFIT.encode(summary: ride, points: points)
            XCTAssertTrue(ActivityFIT.complete(data), world.id)
            let messages = try decode(data)
            let records = messages.filter { $0.global == 20 }
            XCTAssertEqual(records.count, 4)
            let lap = try XCTUnwrap(messages.first { $0.global == 19 })
            let session = try XCTUnwrap(messages.first { $0.global == 18 })
            XCTAssertEqual(lap.fields[39], 58)
            XCTAssertEqual(session.fields[6], 58)
            XCTAssertEqual(session.fields[5], 2)
            let locations = try records.map { record -> GeoPoint in
                func degrees(_ id: Int) throws -> Double {
                    let value = Int32(truncatingIfNeeded: try XCTUnwrap(record.fields[id]))
                    XCTAssertNotEqual(value, .max)
                    return Double(value) * 180 / 2147483648
                }
                return try GeoPoint(latitude: degrees(0), longitude: degrees(1), elevation: 0)
            }
            let start = try XCTUnwrap(locations.first)
            let end = try XCTUnwrap(locations.last)
            let origin = TrackMap(latitude: start.latitude, longitude: start.longitude)
            let delta = origin.project(end.latitude, end.longitude)
            let span = hypot(delta.x, delta.y)
            XCTAssertGreaterThan(span, 1, world.id)
            XCTAssertLessThan(span, 60, world.id)
            if let layout = world.circuit?.layout {
                XCTAssertEqual(start.latitude, layout.lat, accuracy: 0.001, world.id)
                XCTAssertEqual(start.longitude, layout.lon, accuracy: 0.001, world.id)
            } else if world != .glenmore {
                XCTAssertTrue((-31 ... -29).contains(start.latitude), world.id)
            }
        }
    }

    func testVelodromeMapFollowsTheBlackLineAcrossLapsAndOffsets() throws {
        var summary = RideSummary(riderID: UUID(), title: "Track", duration: 55, distance: 440,
                                  ascent: 0, average: 180, peak: 180, kilojoules: 1,
                                  ftp: nil, input: "Synthetic", routeOffset: 300, course: .glenmore)
        let samples = [100.0, 200, 300, 400, 440].map { distance in
            RidePoint(second: Int((distance / 8).rounded()), watts: 180, cadence: 80, heart: 120, distance: distance,
                      speed: 8, grade: 0, gear: nil, erg: nil)
        }
        let bytes = ActivityFIT.encode(summary: summary, points: samples)
        XCTAssertTrue(ActivityFIT.complete(bytes))
        let messages = try decode(bytes)
        let records = messages.filter { $0.global == 20 }
        XCTAssertEqual(records.count, 6)
        guard records.count == 6 else { return }
        let plain = try decode(ActivityFIT.encode(summary: summary, points: samples, includeCourseMap: false))
        XCTAssertTrue(plain.filter { $0.global == 20 }.allSatisfy { $0.fields[0] == nil && $0.fields[1] == nil })
        let lap = try XCTUnwrap(messages.first { $0.global == 19 })
        let session = try XCTUnwrap(messages.first { $0.global == 18 })
        XCTAssertEqual(lap.fields[25], 2)
        XCTAssertEqual(lap.fields[39], 58)
        XCTAssertEqual(session.fields[5], 2)
        XCTAssertEqual(session.fields[6], 58)
        for id in 0...1 {
            XCTAssertTrue(records.allSatisfy { $0.fields[id] != nil })
            XCTAssertEqual(records[0].fields[id], records[4].fields[id])
            XCTAssertEqual(records[0].fields[id], lap.fields[3 + id])
            XCTAssertEqual(records[0].fields[id], session.fields[3 + id])
            XCTAssertEqual(records[5].fields[id], lap.fields[5 + id])
            XCTAssertEqual(records[5].fields[id], session.fields[38 + id])
        }
        // West bend, home straight, east bend, back straight.
        let lon = Int32(truncatingIfNeeded: try XCTUnwrap(records[0].fields[1]))
        XCTAssertEqual(Double(lon) * 180 / 2147483648, -114.104305, accuracy: 0.00001)
        XCTAssertEqual(Double(try XCTUnwrap(records[0].fields[0])) * 180 / 2147483648, 51.00569, accuracy: 0.00001)
        XCTAssertLessThan(try XCTUnwrap(records[0].fields[1]), try XCTUnwrap(records[2].fields[1]))
        XCTAssertLessThan(try XCTUnwrap(records[1].fields[0]), try XCTUnwrap(records[3].fields[0]))
        XCTAssertEqual(records[5].fields[5], 44000)
        XCTAssertEqual(records[5].fields[7], 180)
        summary.routeOffset = .nan
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: samples).isEmpty)
    }

    func testSparseVirtualRecordingHasNoInventedFinishSensors() throws {
        let bytes = ActivityFIT.encode(summary: summary, points: Array(points.prefix(2)))
        let records = try decode(bytes).filter { $0.global == 20 }
        XCTAssertEqual(records.compactMap { $0.fields[5] }, [0, 723, 1510, 2264])
        XCTAssertEqual(records.last?.fields[7], 65535)
        XCTAssertEqual(records.last?.fields[3], 255)
        var invalid = summary
        invalid.fitDuration = 4.1
        XCTAssertTrue(ActivityFIT.encode(summary: invalid, points: points).isEmpty)
    }

    func testRejectsMissingOrOutOfOrderSamples() {
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: []).isEmpty)
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: points.reversed()).isEmpty)
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: [points[0], points[0]]).isEmpty)
    }

    private func syntheticRoute() throws -> RealTrack {
        try RealTrack(name: "Private synthetic route", coordinates: [
            GeoPoint(latitude: -15, longitude: -35, elevation: -25),
            GeoPoint(latitude: -15.0005, longitude: -35.0002, elevation: -19),
            GeoPoint(latitude: -15.0007, longitude: -35.0007, elevation: -22)
        ])
    }

    private func mapped(_ track: RealTrack, offset: Double = 17.326, distance: Double = 24.35) -> RideSummary {
        RideSummary(id: summary.id, date: summary.date, riderID: summary.riderID, title: summary.title,
                    duration: summary.duration, distance: distance, ascent: summary.ascent,
                    average: summary.average, peak: summary.peak, kilojoules: summary.kilojoules,
                    ftp: nil, input: summary.input, routeID: track.id, routeName: track.name,
                    routeLength: track.length, routeOffset: offset)
    }

    func testGPXMetadataAloneCannotChangeVirtualFile() throws {
        let track = try syntheticRoute()
        let ride = mapped(track, distance: summary.distance)
        XCTAssertEqual(ride.stravaTitle(for: .virtual), "openballern · Synthetic ride")
        XCTAssertEqual(ride.stravaTitle(for: .realLife), track.name + " · Synthetic ride")
        let original = ActivityFIT.encode(summary: summary, points: points)
        XCTAssertEqual(ActivityFIT.encode(summary: ride, points: points), original)
        XCTAssertEqual(ActivityFIT.encode(summary: ride, points: points, track: nil), original)
        for message in try decode(original) where message.global == 20 {
            for id in 0...2 { XCTAssertNil(message.fields[id]) }
        }
    }

    @MainActor
    func testStravaShortcutUsesArchivedVirtualFITWithWeatherAndHonorsMapOptOut() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let track = try syntheticRoute()
        var library = Library()
        var ride = Ride(rider: library.rider, source: .bluetooth, mode: .free, world: .real(track))
        let sample = SensorSample(watts: 185, rpm: 78, bpm: 123)
        // The live weather request may finish after the ride starts.
        ride.advance(seconds: 1, sample: sample)
        ride.weather = RideWeather(time: Date(), temperature: 8, pressure: 1013, precipitation: 0.5,
                                   clouds: 90, wind: 6, from: 270, code: 61, daylight: false)
        ride.advance(seconds: 4.4, sample: sample)
        let saved = ride.summary
        try library.record(saved, points: ride.points, track: track, in: directory)
        let files = ActivityFiles(directory: directory) { _ in XCTFail("Expected the archived FIT"); return nil }
        let shortcut = ManualStravaButton(ride: saved) { XCTFail($0) }
        let file = try shortcut.download(to: directory, files: files)
        XCTAssertTrue(file.lastPathComponent.hasSuffix("-map.fit"))
        let messages = try decode(Data(contentsOf: file))
        XCTAssertEqual(messages.first { $0.global == 18 }?.fields[6], 58)
        XCTAssertEqual(messages.first { $0.global == 18 }?.fields[48], 999)
        let records = messages.filter { $0.global == 20 }
        XCTAssertEqual(records.count, ride.points.count + 1)
        try check(XCTUnwrap(records.first), against: track.coordinate(at: 0))
        try check(XCTUnwrap(records.last), against: track.coordinate(at: saved.distance))
        XCTAssertEqual(records.last?.fields[7], 185)

        // A broken map must not silently substitute the other archived FIT.
        try Data([0]).write(to: files.url(for: saved, kind: .realLife))
        XCTAssertThrowsError(try shortcut.download(to: directory, files: files))
        let optOut = ManualStravaButton(ride: saved, kind: .virtual) { XCTFail($0) }
        let privateFile = try optOut.download(to: directory, files: files)
        let unmapped = try decode(Data(contentsOf: privateFile))
        XCTAssertEqual(unmapped.first { $0.global == 18 }?.fields[6], 58)
        XCTAssertTrue(unmapped.filter { $0.global == 20 }.allSatisfy { $0.fields[0] == nil && $0.fields[1] == nil })
        XCTAssertEqual(ManualStravaButton(ride: summary) { XCTFail($0) }.kind, .virtual)
    }

    func testStravaDownloadKeepsMapPrivateAndPreservesEarlierCopies() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloads = directory.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ActivityFiles(directory: directory) { _ in nil }
        let track = try syntheticRoute()
        let ride = mapped(track)
        let source = try files.write(ride, points: points, track: nil, kind: .virtual)
        let mappedFile = try files.write(ride, points: points, track: track, kind: .realLife)

        let first = try files.downloadFIT(ride, to: downloads, kind: .virtual)
        XCTAssertEqual(first.deletingLastPathComponent().path, downloads.path)
        XCTAssertEqual(first.pathExtension, "fit")
        XCTAssertFalse(first.lastPathComponent.contains(track.name))
        XCTAssertEqual(try Data(contentsOf: first), try Data(contentsOf: source))
        let withMap = try files.downloadFIT(ride, to: downloads, kind: .realLife)
        XCTAssertEqual(try Data(contentsOf: withMap), try Data(contentsOf: mappedFile))
        try Data([42]).write(to: first)
        let second = try files.downloadFIT(ride, to: downloads, kind: .virtual)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), Data([42]))
        XCTAssertEqual(try Data(contentsOf: second), ActivityFIT.encode(summary: ride, points: points))

        try Data([0]).write(to: source)
        XCTAssertThrowsError(try files.downloadFIT(ride, to: downloads, kind: .virtual))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path).count, 3)
    }

    func testLegacyRoadArchiveExportsVirtualCopyWithoutRouteOrCSV() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ActivityFiles(directory: directory) { _ in XCTFail("No source GPX"); return nil }
        let track = try syntheticRoute()
        let ride = mapped(track)
        let archive = files.url(for: ride, kind: .realLife)
        let current = ActivityFIT.encode(summary: ride, points: points, track: track)
        let messages = try decode(current)
        let lap = try XCTUnwrap(messages.first { $0.global == 19 }?.offsets[39])
        let session = try XCTUnwrap(messages.first { $0.global == 18 }?.offsets[6])
        var old = current.dropLast(2)
        old[lap] = 7
        old[session] = 7
        let crc = checksum(old)
        old.append(contentsOf: [UInt8(crc & 255), UInt8(crc >> 8)])
        try old.write(to: archive)
        let download = try files.downloadFIT(ride, to: directory, kind: .realLife)
        XCTAssertEqual(try Data(contentsOf: download), current)
        XCTAssertEqual(try Data(contentsOf: archive), old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.url(for: ride, kind: .virtual).path))
        old[session] ^= 1
        try old.write(to: archive)
        XCTAssertThrowsError(try files.export(ride, kind: .realLife))
        old.removeLast(2)
        let mismatched = checksum(old)
        old.append(contentsOf: [UInt8(mismatched & 255), UInt8(mismatched >> 8)])
        XCTAssertThrowsError(try ActivityFIT.virtualMapCopy(old))
    }

    func testMappedSectionAndSubsecondFinishRetainTelemetry() throws {
        let track = try syntheticRoute()
        let ride = mapped(track)
        let data = ActivityFIT.encode(summary: ride, points: points, track: track)
        XCTAssertFalse(data.isEmpty)
        XCTAssertEqual(checksum(data.prefix(14)), 0)
        XCTAssertEqual(checksum(data), 0)
        XCTAssertNil(data.range(of: Data(track.name.utf8)))
        let messages = try decode(data)
        XCTAssertEqual(messages.map(\.global), [0, 21, 20, 20, 20, 20, 21, 19, 18, 34])
        XCTAssertEqual(messages.first?.strings[8], "openballern")
        let records = messages.filter { $0.global == 20 }
        let distances = [0, points[0].distance, points[1].distance, ride.distance]
        let start = try XCTUnwrap(messages.first?.fields[4])
        let offset = try XCTUnwrap(ride.routeOffset)
        let virtual = try decode(ActivityFIT.encode(summary: ride, points: points))
        let original = virtual.filter { $0.global == 20 }
        guard records.count == distances.count, original.count == records.count else {
            return XCTFail("Expected three sensor samples and a zero-distance start")
        }
        for (second, record) in records.enumerated() {
            let d = distances[second]
            XCTAssertEqual(record.fields[253], start + second)
            XCTAssertEqual(record.fields[5], Int((d * 100).rounded()))
            try check(record, against: track.coordinate(at: offset + d))
            if second == 0 {
                XCTAssertEqual(record.fields[3], 255)
                XCTAssertEqual(record.fields[4], 255)
                XCTAssertEqual(record.fields[7], 65535)
            } else {
                for id in [3, 4, 5, 6, 7, 9] {
                    XCTAssertEqual(record.fields[id], original[second].fields[id])
                }
            }
        }
        let first = try XCTUnwrap(records.first)
        let last = try XCTUnwrap(records.last)
        let lap = try XCTUnwrap(messages.first { $0.global == 19 })
        let session = try XCTUnwrap(messages.first { $0.global == 18 })
        XCTAssertEqual(lap.fields[25], 2)
        XCTAssertEqual(lap.fields[39], 58)
        XCTAssertEqual(session.fields[5], 2)
        XCTAssertEqual(session.fields[6], 58)
        XCTAssertEqual(session.strings[110], "openballern GPX trainer")
        for (message, endID, firstStat) in [(lap, 5, 13), (session, 38, 14)] {
            XCTAssertEqual(message.fields[3], first.fields[0])
            XCTAssertEqual(message.fields[4], first.fields[1])
            XCTAssertEqual(message.fields[endID], last.fields[0])
            XCTAssertEqual(message.fields[endID + 1], last.fields[1])
            let prior = try XCTUnwrap(virtual.first { $0.global == message.global })
            for id in [2, 7, 8, 9, 253] + Array(firstStat...firstStat + 8) {
                XCTAssertEqual(message.fields[id], prior.fields[id])
            }
        }
    }

    func testSavedReverseRouteAndRoundedCSVAtFinish() throws {
        let forward = try syntheticRoute()
        let reverse = try forward.reversed()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RealTrackStore(directory: folder)
        try store.save(reverse)
        let track = try XCTUnwrap(store.load(id: reverse.id))
        let offset = track.length - 22.637 // last CSV sample rounds up to 22.64
        let ride = mapped(track, offset: offset, distance: track.length - offset)
        XCTAssertTrue(ActivityFIT.encode(summary: ride, points: points, track: forward).isEmpty)
        let data = ActivityFIT.encode(summary: ride, points: points, track: track)
        let records = try decode(data).filter { $0.global == 20 }
        try check(XCTUnwrap(records.first), against: forward.coordinate(at: ride.distance))
        try check(XCTUnwrap(records.last), against: forward.coordinate(at: 0))
    }

    func testDateLineAndSparseRecordingEndpoints() throws {
        let track = try RealTrack(name: "Date line", coordinates: [
            GeoPoint(latitude: 0, longitude: 180, elevation: -500),
            GeoPoint(latitude: 0, longitude: -179.999, elevation: -500)
        ])
        var ride = mapped(track, offset: 0)
        ride.routeOffset = nil
        let data = ActivityFIT.encode(summary: ride, points: Array(points.prefix(2)), track: track)
        let records = try decode(data).filter { $0.global == 20 }
        XCTAssertEqual(records.count, 4)
        let start = try XCTUnwrap(records.first)
        XCTAssertEqual(start.fields[1], 0x80000000)
        XCTAssertEqual(start.fields[2], 0)
        let end = try XCTUnwrap(records.last)
        try check(end, against: track.coordinate(at: ride.distance))
        XCTAssertEqual(end.fields[7], 65535)
        XCTAssertEqual(end.fields[253], try XCTUnwrap(start.fields[253]) + ride.duration)
    }

    func testRejectsMismatchedRoutesAndInvalidDistances() throws {
        let track = try syntheticRoute()
        func rejected(_ ride: RideSummary, _ samples: [RidePoint]) {
            XCTAssertTrue(ActivityFIT.encode(summary: ride, points: samples, track: track).isEmpty)
        }
        rejected(summary, points)
        let valid = mapped(track)
        var wrong = valid
        wrong.course = .azure
        rejected(wrong, points)
        for length in [nil, track.length + 1, .nan] as [Double?] {
            wrong = valid
            wrong.routeLength = length
            rejected(wrong, points)
        }
        for invalid in [Double.nan, .infinity, -1, track.length, track.length - 1] {
            rejected(mapped(track, offset: invalid), points)
            rejected(mapped(track, distance: invalid), points)
        }
        rejected(mapped(track, distance: 0), points)
        for d in [Double.nan, .infinity, -1, 6, valid.distance + 0.006] {
            let bad = RidePoint(second: 2, watts: 210, cadence: 93, heart: nil, distance: d,
                                speed: 8.03, grade: 0, gear: 13, erg: nil)
            rejected(valid, [points[0], bad])
            XCTAssertTrue(ActivityFIT.encode(summary: valid, points: [points[0], bad]).isEmpty)
        }
        rejected(valid, [points[0], points[0]])
        rejected(valid, [])
    }

    func testFreeRoamWritesSteeredCoordinatesAndNeverFallsBackToTheAnchor() throws {
        let start = RoamStart(name: "Public start", latitude: 53.55, longitude: 10, bearing: 0)
        let track = try RealTrack(roam: start)
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[SIMD2(0,-90), SIMD2(0,90)]])
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        ride.installScenery(RealSceneryMesh.build(track: track, distance: 0, features: [street],
                                                  tiles: [:], mapped: true, partial: false, revision: 1,
                                                  roam: ride.roam?.pose))
        ride.advance(seconds: 4, sample: SensorSample())
        ride.steer(1, brake: 0)
        ride.advance(seconds: 1.2, sample: SensorSample())
        ride.resetSteering()
        ride.advance(seconds: 4.3, sample: SensorSample())
        let summary = ride.summary, trace = try XCTUnwrap(ride.roamTrace)
        XCTAssertEqual(summary.stravaTitle(for: .virtual), "openballern · " + summary.title)
        XCTAssertGreaterThan(trace.end.longitude, trace.start.longitude)
        XCTAssertEqual(summary.exportKind, .realLife)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ActivityFiles(directory: directory) { _ in XCTFail("No GPX lookup for free roam"); return nil }
        let mapped = try files.write(summary, points: ride.points, track: track, kind: .realLife, roam: trace)
        let messages = try decode(Data(contentsOf: mapped))
        XCTAssertEqual(messages.first { $0.global == 18 }?.fields[6], 58)
        XCTAssertEqual(messages.first { $0.global == 19 }?.fields[39], 58)
        XCTAssertNil(messages.first { $0.global == 18 }?.fields[23])
        let records = messages.filter { $0.global == 20 }
        XCTAssertEqual(records.count, ride.points.count + 1)
        try check(XCTUnwrap(records.first), against: trace.start)
        for (record, fix) in zip(records.dropFirst().dropLast(), trace.points) { try check(record, against: fix) }
        try check(XCTUnwrap(records.last), against: trace.end)
        XCTAssertEqual(try files.export(summary, kind: .realLife), mapped)
        let virtual = try files.write(summary, points: ride.points, track: track, kind: .virtual, roam: trace)
        XCTAssertNotEqual(virtual, mapped)
        for record in try decode(Data(contentsOf: virtual)) where record.global == 20 {
            XCTAssertNil(record.fields[0])
            XCTAssertNil(record.fields[1])
            XCTAssertNil(record.fields[2])
        }
        let wrong = RoamTrace(trackID: "different", start: trace.start, points: trace.points, end: trace.end)
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: ride.points, roam: wrong).isEmpty)
        let short = RoamTrace(trackID: trace.trackID, start: trace.start, points: [], end: trace.end)
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: ride.points, roam: short).isEmpty)
        XCTAssertTrue(ActivityFIT.encode(summary: summary, points: ride.points, track: track).isEmpty)
        XCTAssertThrowsError(try files.write(summary, points: ride.points, track: track, kind: .realLife))
    }

    private func check(_ message: Message, against fix: GeoPoint) throws {
        for (id, degrees) in [fix.latitude, fix.longitude].enumerated() {
            XCTAssertEqual(message.types[id], 0x85)
            let value = Int32(truncatingIfNeeded: try XCTUnwrap(message.fields[id]))
            XCTAssertNotEqual(value, .max)
            XCTAssertEqual(Double(value) * 180 / 2147483648, degrees, accuracy: 0.00000005)
        }
        XCTAssertEqual(message.types[2], 0x84)
        XCTAssertEqual(Double(try XCTUnwrap(message.fields[2])) / 5 - 500, fix.elevation, accuracy: 0.101)
    }

    // Polynomial division via a byte table, checked by including each CRC in the input.
    private func checksum(_ data: Data) -> Int {
        let table = (0..<256).map { seed in
            (0..<8).reduce(seed) { n, _ in (n >> 1) ^ (n.isMultiple(of: 2) ? 0 : 0xa001) }
        }
        return data.reduce(0) { crc, byte in (crc >> 8) ^ table[(crc ^ Int(byte)) & 255] }
    }

    // Inspect generated little-endian FIT data by field number. Deliberately
    // independent of the app's field declarations and local message numbers.
    private typealias Message = (global: Int, fields: [Int: Int], types: [Int: Int], strings: [Int: String], offsets: [Int: Int])

    private func decode(_ file: Data) throws -> [Message] {
        var bytes = file.dropFirst(14).dropLast(2)
        func read(_ count: Int) throws -> Int {
            guard bytes.count >= count else { throw CocoaError(.fileReadCorruptFile) }
            defer { bytes = bytes.dropFirst(count) }
            return bytes.prefix(min(4, count)).reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        var layouts = [Int: (Int, [(Int, Int, Int)])]()
        var messages: [Message] = []
        while !bytes.isEmpty {
            let header = try read(1)
            let local = header & 15
            if header & 64 != 0 {
                _ = try read(2)
                let global = try read(2)
                var fields = [(Int, Int, Int)]()
                for _ in 0..<(try read(1)) {
                    fields.append((try read(1), try read(1), try read(1)))
                }
                layouts[local] = (global, fields)
            } else {
                let (global, fields) = try XCTUnwrap(layouts[local])
                var values = [Int: Int](), types = [Int: Int](), strings = [Int: String]()
                var offsets = [Int: Int]()
                for (id, length, type) in fields {
                    offsets[id] = bytes.startIndex
                    if type == 7 {
                        strings[id] = String(decoding: bytes.prefix(length).prefix { $0 != 0 }, as: UTF8.self)
                    }
                    types[id] = type
                    values[id] = try read(length)
                }
                messages.append((global, values, types, strings, offsets))
            }
        }
        return messages
    }
}

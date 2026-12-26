import Foundation

/// A single cycling session. The ride clock excludes pauses, so the FIT timer
/// is continuous. Mapped exports use the recorded course or
/// explicitly supplied route geometry. Never look up the current rider's track.
/// https://developer.garmin.com/fit/file-types/activity/
enum ActivityFIT {
    private static let virtualActivity: UInt8 = 58

    static func complete(_ data: Data) -> Bool {
        guard data.count >= 16, data.first == 14, data.dropFirst(8).prefix(4).elementsEqual(".FIT".utf8) else {
            return false
        }
        let bodyLength = data.dropFirst(4).prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        return data.count == bodyLength + 16 && data.fitCRC == 0
    }

    static func encode(summary: RideSummary, points: [RidePoint], track: RealTrack? = nil,
                       roam: RoamTrace? = nil, includeCourseMap: Bool = true) -> Data {
        func scaled(_ value: Double, _ scale: Double) -> Int? {
            Int(exactly: (value * scale).rounded())
        }

        // FIT date_time counts seconds from 1989-12-31 UTC.
        let epoch: TimeInterval = 631_065_600
        let seconds = summary.duration
        let duration = summary.fitDuration ?? Double(seconds)
        let startedAt = summary.fitStartedAt ?? summary.date.addingTimeInterval(-duration)
        guard !points.isEmpty, (1...4_294_967).contains(seconds),
              floor(duration) == Double(seconds), let ms = scaled(duration, 1000),
              ms < Int(UInt32.max), summary.distance >= 0,
              let distanceCM = scaled(summary.distance, 100), distanceCM < Int(UInt32.max),
              let start = Int(exactly: floor(startedAt.timeIntervalSince1970 - epoch)),
              (0..<(Int(UInt32.max) - seconds)).contains(start) else { return Data() }
        let end = start + seconds
        let offset = summary.routeOffset ?? 0
        let mappedCourse = includeCourseMap ? summary.mappedCourse : nil
        let endpoints: (start: Position, end: Position)?
        if let mappedCourse {
            guard track == nil, roam == nil, (0..<mappedCourse.length).contains(offset),
                  let a = Position.course(mappedCourse, at: offset),
                  let b = Position.course(mappedCourse, at: offset + summary.distance) else { return Data() }
            endpoints = (a, b)
        } else if let roam {
            guard track == nil, summary.freeRoam == true, summary.routeID == roam.trackID,
                  summary.distance > 0, offset == 0,
                  roam.points.count == points.count, points.count == seconds,
                  let a = Position(roam.start), let b = Position(roam.end) else { return Data() }
            endpoints = (a, b)
        } else if let track {
            // Validate before interpolating. RealTrack.coordinate clamps to
            // the ends, which would otherwise mask invalid offsets or lengths.
            guard summary.freeRoam != true, !track.isRoaming, !track.id.isEmpty, summary.routeID == track.id, summary.routeLength == track.length,
                  summary.course == nil || summary.course?.track?.id == track.id,
                  (0..<track.length).contains(offset), summary.distance > 0,
                  summary.distance <= track.length - offset + track.length.ulp,
                  let a = Position(track.coordinate(at: offset)),
                  let b = Position(track.coordinate(at: offset + summary.distance)) else { return Data() }
            endpoints = (a, b)
        } else {
            endpoints = nil
        }

        // Only a known built-in course can supply elevation without a map.
        // Never reconstruct a real route's profile when the rider opts out.
        let course = summary.routeID == nil && summary.course?.track == nil ? summary.course : nil

        // FIT manufacturer 255 is reserved for development. Identify this file
        // using part of the random activity UUID, independent of the rider.
        let id = summary.id.uuid
        let serial = [id.0, id.1, id.2, id.3].reduce(0) { ($0 << 8) | Int($1) }
        var file = Writer()
        file.message(.fileID, [
            (0, .option(4)), (1, .u16(255)), (2, .u16(1)), (3, .serial(max(1, serial))),
            (4, .u32(start)), (8, .text(AppIdentity.name))
        ])
        func timer(_ time: Int, _ type: Int) -> [Field] {
            [(253, .u32(time)), (0, .option(0)), (1, .option(type)), (3, .u32(0)), (4, .u8(0))]
        }
        file.message(.event, timer(start, 0))

        func record(at second: Int, distance: Double, sample: RidePoint?, position: Position?) {
            var fields: [Field] = [
                (253, .u32(start + second)),
                (3, .u8(sample?.heart)), (4, .u8(sample?.cadence)),
                (5, .u32(scaled(distance, 100))), (6, .u16(sample.flatMap { scaled($0.speed, 1000) })),
                (7, .u16(sample?.watts)), (9, .s16(sample.flatMap { scaled($0.grade, 100) }))
            ]
            if let position {
                fields += position.coordinates(from: 0)
            }
            if let elevation = position?.elevation ?? course?.elevation(at: offset + distance) {
                fields.append((2, .u16(scaled(elevation + 500, 5))))
            }
            file.message(.record, fields)
        }

        // Start the distance stream at the timer start, without inventing
        // sensor readings or including the boundary in the averages.
        if points.first?.second != 0 {
            record(at: 0, distance: 0, sample: nil, position: endpoints?.start)
        }
        var heart = Samples(), cadence = Samples()
        let averageSpeed = summary.distance / duration
        // For sparse legacy rides the mean is a lower bound on peak speed.
        var maxSpeed = max(averageSpeed, summary.peakSpeed ?? 0)
        var last = -1
        var previousDistance = 0.0
        for (index, point) in points.enumerated() {
            // Saved CSV distances are rounded to centimetres. The ride may
            // have advanced a fraction of a second beyond its last sample.
            guard point.second > last, point.second <= seconds,
                  point.distance >= previousDistance,
                  point.distance <= summary.distance + 0.0050001,
                  point.second != 0 || point.distance == 0 else { return Data() }
            last = point.second
            previousDistance = point.distance
            let d = last == seconds ? summary.distance : min(point.distance, summary.distance)
            heart.add(point.heart)
            cadence.add(point.cadence)
            maxSpeed = max(maxSpeed, point.speed)
            let fix: Position?
            if let roam {
                guard last == index + 1 else { return Data() }
                fix = last == seconds ? endpoints?.end : Position(roam.points[index])
            } else if let mappedCourse {
                fix = Position.course(mappedCourse, at: offset + d)
            } else {
                fix = track.flatMap { Position($0.coordinate(at: offset + d)) }
            }
            guard endpoints == nil || fix != nil else { return Data() }
            record(at: last, distance: d, sample: point, position: fix)
        }
        if last < seconds {
            record(at: seconds, distance: summary.distance, sample: nil, position: endpoints?.end)
        }
        file.message(.event, timer(end, 4)) // Stop all timers.

        // The lap and session have the same statistics, with different field
        // numbers in Garmin's profile. Maps describe simulated progress.
        // All rides use cycling (2) and virtual_activity (58).
        let common: [Field] = [
            (254, .u16(0)), (253, .u32(end)), (1, .option(1)), (2, .u32(start)),
            (7, .u32(ms)), (8, .u32(ms)), (9, .u32(distanceCM)), (11, .u16(summary.estimatedCalories))
        ]
        let stats: [Value] = [
            .u16(scaled(averageSpeed, 1000)), .u16(scaled(maxSpeed, 1000)),
            .u8(heart.average), .u8(heart.maximum), .u8(cadence.average), .u8(cadence.maximum),
            .u16(summary.average), .u16(summary.peak), .u16(scaled(summary.ascent, 1))
        ]
        func metrics(from first: UInt8) -> [Field] {
            stats.enumerated().map { (first + UInt8($0.offset), $0.element) }
        }
        let work = Value.u32(scaled(summary.joules ?? Double(summary.average) * duration, 1))
        let subSport = Value.option(Int(virtualActivity))
        var lap = common + metrics(from: 13) + [
            (0, .option(9)), (24, .option(7)), (25, .option(2)), (39, subSport), (41, work)
        ]
        var session = common + metrics(from: 14) + [
            (0, .option(8)), (5, .option(2)), (6, subSport),
            (25, .u16(0)), (26, .u16(1)), (28, .option(0)), (48, work)
        ]
        // These courses accumulate all positive height changes. Free roam
        // filters its climb separately, so its descent cannot be inferred.
        if roam == nil, let first = endpoints?.start.elevation ?? course?.elevation(at: offset),
           let last = endpoints?.end.elevation ?? course?.elevation(at: offset + summary.distance) {
            let descent = Value.u16(scaled(max(0, summary.ascent + first - last), 1))
            lap.append((22, descent))
            session.append((23, descent))
        }
        if let endpoints {
            let first = endpoints.start.coordinates(from: 3)
            lap += first + endpoints.end.coordinates(from: 5)
            session += first + endpoints.end.coordinates(from: 38)
            let label = mappedCourse?.name ?? (roam == nil ? "GPX trainer" : "Free roam trainer")
            session.append((110, .text("\(AppIdentity.name) \(label)")))
        }
        file.message(.lap, lap)
        file.message(.session, session)
        let local = end + TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(end) + epoch))
        file.message(.activity, [
            (253, .u32(end)), (0, .u32(ms)), (1, .u16(1)), (2, .option(0)),
            (3, .option(26)), (4, .option(1)), (5, .u32(local))
        ])
        return file.finish()
    }

    /// Old mapped archives are the only surviving copy of a free-roam path
    /// or a deleted GPX. Preserve their records byte for byte. Only accept
    /// this writer's little-endian, uncompressed layouts and single session.
    static func virtualMapCopy(_ data: Data) throws -> Data? {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard complete(data), data.startIndex == 0 else { throw invalid }
        typealias Layout = (message: Message, size: Int, fields: [UInt8: Range<Int>])
        var layouts = [UInt8: Layout]()
        var offsets = [Message: Int]()
        var identified = false
        let limit = data.count - 2
        var i = 14
        while i < limit {
            let header = data[i]
            i += 1
            if header & 0x40 != 0 {
                guard header & 0xf0 == 0x40, i + 5 <= limit, data[i + 1] == 0, data[i + 3] == 0,
                      let message = Message(rawValue: data[i + 2]) else { throw invalid }
                let count = Int(data[i + 4])
                i += 5
                guard i + count * 3 <= limit else { throw invalid }
                var layout: Layout = (message, 0, [:])
                for _ in 0..<count {
                    let end = layout.size + Int(data[i + 1])
                    layout.fields[data[i]] = layout.size..<end
                    layout.size = end
                    i += 3
                }
                layouts[header & 15] = layout
                continue
            }
            guard let layout = layouts[header], i + layout.size <= limit else { throw invalid }
            func field(_ id: UInt8) throws -> Range<Int> {
                guard let range = layout.fields[id] else { throw invalid }
                return (i + range.lowerBound)..<(i + range.upperBound)
            }
            switch layout.message {
            case .fileID:
                identified = try data[field(8)].elementsEqual((AppIdentity.name + "\0").utf8)
            case .lap, .session:
                let lap = layout.message == .lap
                let sport = try field(lap ? 25 : 5)
                let sub = try field(lap ? 39 : 6)
                guard sport.count == 1, data[sport.lowerBound] == 2, sub.count == 1,
                      offsets[layout.message] == nil else { throw invalid }
                offsets[layout.message] = sub.lowerBound
            default: break
            }
            i += layout.size
        }
        guard identified, let lap = offsets[.lap], let session = offsets[.session],
              data[lap] == data[session] else { throw invalid }
        if data[lap] == virtualActivity { return nil }
        guard data[lap] == 7 else { throw invalid }
        var copy = data.dropLast(2)
        copy[lap] = virtualActivity
        copy[session] = virtualActivity
        copy.appendLE(copy.fitCRC)
        return copy
    }

    private struct Position {
        let latitude, longitude: Int32
        let elevation: Double

        // Place the simulated black line on the east-west Calgary oval.
        // Centre and orientation © OpenStreetMap contributors, https://www.openstreetmap.org/relation/2195250
        private static let ovalCentre = (RideWorld.glenmore.sample(0).p +
            RideWorld.glenmore.sample(Float(RideWorld.glenmore.length / 2)).p) / 2

        // Closed layouts repeat on the same line. Open roads keep advancing
        // by the renderer's per-lap translation, including mid-course starts.
        static func course(_ world: RideWorld, at distance: Double) -> Position? {
            if world == .glenmore { return velodrome(at: distance) }
            let station = world.circuit == nil ? distance : distance.truncatingRemainder(dividingBy: world.length)
            let point = world.sample(Float(station)).p
            let layout = world.circuit?.layout
            // Fictional roads occupy separate longitudes in the South Pacific.
            // Keep the ID calculation in sync with Platforms/web/activity.js.
            let lat = layout?.lat ?? -30
            let lon = layout?.lon ?? (-140 + Double(world.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 10000 }) / 1000)
            // Invert the local projection used by the circuit asset generators.
            let ring = layout?.id == "gpnordschleife"
            let north = ring ? 111235.58 : Double.pi * 6371008.8 / 180
            let east = ring ? 71192.1 : north * cos(lat * .pi / 180)
            return Position(GeoPoint(latitude: lat - Double(point.z) / north,
                                     longitude: lon + Double(point.x) / east,
                                     elevation: world.elevation(at: distance)))
        }

        // Reduce in Double before sampling so later laps close at the same point.
        static func velodrome(at distance: Double) -> Position? {
            let world = RideWorld.glenmore
            let local = distance.truncatingRemainder(dividingBy: world.length)
            let point = world.sample(Float(local)).p
            // Local -Z points east, -X north. Metres per degree at 51° N.
            return Position(GeoPoint(latitude: 51.00569 - Double(point.x - ovalCentre.x) / 111_248,
                                     longitude: -114.10315 - Double(point.z - ovalCentre.z) / 70_190,
                                     elevation: Double(point.y)))
        }

        init?(_ fix: GeoPoint) {
            guard (-90...90).contains(fix.latitude), (-180...180).contains(fix.longitude),
                  (-500...9000).contains(fix.elevation) else { return nil }
            let scale = 2_147_483_648.0 / 180
            latitude = Int32((fix.latitude * scale).rounded())
            // +180° and −180° coincide. Never write the sint32 invalid value
            // (0x7fffffff) even within one semicircle unit of the date line.
            let lon = (fix.longitude * scale).rounded()
            longitude = lon >= Double(Int32.max) ? Int32.min : Int32(lon)
            elevation = fix.elevation
        }

        func coordinates(from first: UInt8) -> [Field] {
            [(first, .s32(latitude)), (first + 1, .s32(longitude))]
        }
    }

    private struct Samples {
        private var sum = 0, count = 0
        var maximum: Int?
        var average: Int? { count == 0 ? nil : (sum + count / 2) / count }

        mutating func add(_ sample: Int?) {
            guard let sample, (0..<255).contains(sample) else { return }
            maximum = max(maximum ?? 0, sample)
            sum += sample
            count += 1
        }
    }

    private enum Message: UInt8 {
        case fileID = 0, session = 18, lap = 19, record = 20, event = 21, activity = 34
    }

    private typealias Field = (UInt8, Value)
    private enum Value {
        case option(Int), u8(Int?), u16(Int?), s16(Int?), u32(Int?), s32(Int32), serial(Int), text(String)

        var format: (size: UInt8, type: UInt8) {
            switch self {
            case .option: return (1, 0)
            case .u8: return (1, 2)
            case .u16: return (2, 0x84)
            case .s16: return (2, 0x83)
            case .u32: return (4, 0x86)
            case .s32: return (4, 0x85)
            case .serial: return (4, 0x8c)
            case .text(let s): return (UInt8(s.utf8.count + 1), 7)
            }
        }

        // Each FIT base type reserves an invalid value for missing samples.
        func write(to bytes: inout Data) {
            switch self {
            case .option(let n): bytes.append(UInt8(n))
            case .u8(let n): bytes.append(n.flatMap(UInt8.init(exactly:)) ?? .max)
            case .u16(let n): bytes.appendLE(n.flatMap(UInt16.init(exactly:)) ?? .max)
            case .s16(let n): bytes.appendLE(n.flatMap(Int16.init(exactly:)) ?? .max)
            case .u32(let n): bytes.appendLE(n.flatMap(UInt32.init(exactly:)) ?? .max)
            case .s32(let n): bytes.appendLE(n)
            case .serial(let n): bytes.appendLE(UInt32(n))
            case .text(let s):
                bytes.append(contentsOf: s.utf8)
                bytes.append(0)
            }
        }
    }

    /// This file uses one fixed field list per global message type. Define each
    /// local layout once, including the byte width of every nullable field.
    private struct Writer {
        private var locals = [Message: UInt8]()
        private var body = Data()

        mutating func message(_ message: Message, _ fields: [Field]) {
            let local = locals[message] ?? UInt8(locals.count)
            if locals[message] == nil {
                locals[message] = local
                body.append(contentsOf: [0x40 | local, 0, 0, message.rawValue, 0, UInt8(fields.count)])
                for (id, value) in fields {
                    let format = value.format
                    body.append(contentsOf: [id, format.size, format.type])
                }
            }
            body.append(local)
            for (_, value) in fields { value.write(to: &body) }
        }

        func finish() -> Data {
            var data = Data([14, 0x20]) // 14-byte header, protocol 2.0
            data.appendLE(UInt16(21_223)) // FIT profile 21.223
            data.appendLE(UInt32(body.count))
            data.append(contentsOf: ".FIT".utf8)
            data.appendLE(data.fitCRC)
            data.append(body)
            data.appendLE(data.fitCRC)
            return data
        }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    // CRC-16/ARC, reflected 0x8005 polynomial, initial remainder 0.
    var fitCRC: UInt16 {
        var crc: UInt16 = 0
        for byte in self {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xa001) }
        }
        return crc
    }
}

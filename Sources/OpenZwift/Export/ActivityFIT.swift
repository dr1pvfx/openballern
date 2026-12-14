import Foundation

/// A single cycling session. The ride clock excludes pauses, so the FIT timer
/// is continuous. The default virtual export never looks up a saved route.
/// Passing the matching track explicitly includes its geometry in the file.
/// https://developer.garmin.com/fit/file-types/activity/
enum ActivityFIT {
    static func complete(_ data: Data) -> Bool {
        guard data.count >= 16, data.first == 14, data.dropFirst(8).prefix(4).elementsEqual(".FIT".utf8) else {
            return false
        }
        let bodyLength = data.dropFirst(4).prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        return data.count == bodyLength + 16 && data.fitCRC == 0
    }

    static func encode(summary: RideSummary, points: [RidePoint], track: RealTrack? = nil,
                       roam: RoamTrace? = nil) -> Data {
        // FIT date_time counts seconds from 1989-12-31 UTC.
        let seconds = summary.duration
        let startedAt = summary.fitStartedAt ?? summary.date.addingTimeInterval(-Double(seconds))
        guard !points.isEmpty, (1...4_294_967).contains(seconds),
              let start = Int(exactly: floor(startedAt.timeIntervalSince1970 - 631_065_600)),
              (0..<(Int(UInt32.max) - seconds)).contains(start) else { return Data() }
        let end = start + seconds
        let ms = seconds * 1000
        let offset = summary.routeOffset ?? 0
        let endpoints: (start: Position, end: Position)?
        if let roam {
            guard track == nil, summary.freeRoam == true, summary.routeID == roam.trackID,
                  summary.distance.isFinite, summary.distance > 0, offset == 0,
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

        func scaled(_ value: Double, _ scale: Double) -> Int? {
            Int(exactly: (value * scale).rounded())
        }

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
                fields.append((2, .u16(position.altitude)))
            }
            file.message(.record, fields)
        }

        // A position-only boundary sample keeps the original sensor stream and
        // averages intact. Missing sensor values use the FIT invalid sentinels.
        if let endpoints, points.first?.second != 0 {
            record(at: 0, distance: 0, sample: nil, position: endpoints.start)
        }
        var heart = Samples(), cadence = Samples()
        var maxSpeed = 0.0
        var last = -1
        var previousDistance = 0.0
        for (index, point) in points.enumerated() {
            guard point.second > last, point.second <= seconds else { return Data() }
            last = point.second
            heart.add(point.heart)
            cadence.add(point.cadence)
            maxSpeed = max(maxSpeed, point.speed)
            if let endpoints {
                // Saved CSV distances are rounded to centimetres. The ride
                // may also have advanced a fraction of a second beyond its
                // last sample. Use the actual finish at the final timestamp.
                guard point.distance >= previousDistance,
                      point.distance <= summary.distance + 0.0050001,
                      point.second != 0 || point.distance == 0 else { return Data() }
                previousDistance = point.distance
                let d = point.second == seconds ? summary.distance : min(point.distance, summary.distance)
                let fix: Position?
                if let roam {
                    guard point.second == index + 1 else { return Data() }
                    fix = point.second == seconds ? endpoints.end : Position(roam.points[index])
                } else {
                    fix = track.flatMap { Position($0.coordinate(at: offset + d)) }
                }
                guard let fix else { return Data() }
                record(at: last, distance: d, sample: point, position: fix)
            } else {
                record(at: last, distance: point.distance, sample: point, position: nil)
            }
        }
        if let endpoints, last < seconds {
            record(at: seconds, distance: summary.distance, sample: nil, position: endpoints.end)
        }
        file.message(.event, timer(end, 4)) // Stop all timers.

        // The lap and session have the same statistics, with different field
        // numbers in Garmin's profile. Cycling sub-sports are virtual (58)
        // or road (7), with the latter explicitly labeled as a trainer ride.
        let common: [Field] = [
            (254, .u16(0)), (253, .u32(end)), (1, .option(1)), (2, .u32(start)),
            (7, .u32(ms)), (8, .u32(ms)), (9, .u32(scaled(summary.distance, 100)))
        ]
        let stats: [Value] = [
            .u16(scaled(summary.distance / Double(seconds), 1000)), .u16(scaled(maxSpeed, 1000)),
            .u8(heart.average), .u8(heart.maximum), .u8(cadence.average), .u8(cadence.maximum),
            .u16(summary.average), .u16(summary.peak), .u16(scaled(summary.ascent, 1))
        ]
        func metrics(from first: UInt8) -> [Field] {
            stats.enumerated().map { (first + UInt8($0.offset), $0.element) }
        }
        let work = Value.u32(scaled(Double(summary.average) * Double(seconds), 1))
        let subSport = Value.option(endpoints == nil ? 58 : 7)
        var lap = common + metrics(from: 13) + [
            (0, .option(9)), (24, .option(7)), (25, .option(2)), (39, subSport), (41, work)
        ]
        var session = common + metrics(from: 14) + [
            (0, .option(8)), (5, .option(2)), (6, subSport),
            (25, .u16(0)), (26, .u16(1)), (28, .option(0)), (48, work)
        ]
        if let endpoints {
            let first = endpoints.start.coordinates(from: 3)
            lap += first + endpoints.end.coordinates(from: 5)
            session += first + endpoints.end.coordinates(from: 38)
            let label = roam == nil ? "GPX trainer" : "Free roam trainer"
            session.append((110, .text("\(AppIdentity.name) \(label)")))
        }
        file.message(.lap, lap)
        file.message(.session, session)
        let local = end + TimeZone.current.secondsFromGMT(for: summary.date)
        file.message(.activity, [
            (253, .u32(end)), (0, .u32(ms)), (1, .u16(1)), (2, .option(0)),
            (3, .option(26)), (4, .option(1)), (5, .u32(local))
        ])
        return file.finish()
    }

    private struct Position {
        let latitude, longitude: Int32
        let altitude: Int

        init?(_ fix: GeoPoint) {
            guard (-90...90).contains(fix.latitude), (-180...180).contains(fix.longitude),
                  (-500...9000).contains(fix.elevation) else { return nil }
            let scale = 2_147_483_648.0 / 180
            latitude = Int32((fix.latitude * scale).rounded())
            // +180° and −180° coincide. Never write the sint32 invalid value
            // (0x7fffffff) even within one semicircle unit of the date line.
            let lon = (fix.longitude * scale).rounded()
            longitude = lon >= Double(Int32.max) ? Int32.min : Int32(lon)
            altitude = Int(((fix.elevation + 500) * 5).rounded())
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

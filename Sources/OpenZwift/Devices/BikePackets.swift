import Foundation

/// BLE integer fields are little-endian and may start at unaligned offsets.
private struct Packet {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) { bytes = Array(data) }

    mutating func byte() -> Int? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return Int(bytes[offset])
    }

    mutating func word() -> Int? {
        guard let low = byte(), let high = byte() else { return nil }
        return low | high << 8
    }

    mutating func power() -> Int? {
        guard let value = word() else { return nil }
        let watts = Int(Int16(bitPattern: UInt16(value)))
        return watts < 5000 && watts > -5000 ? max(watts, 0) : nil
    }

    mutating func skip(_ count: Int) { offset += count }
}

struct BikeSample: Equatable {
    var watts: Int?
    var cadence: Int?
    var speedKPH: Double?
    var heartRate: Int?

    // Keep fractional crank speed alongside whole-RPM training telemetry.
    typealias Reading = (sample: BikeSample, animationRPM: Double?)

    static func indoorBike(_ data: Data) -> Self? {
        indoorReading(data)?.sample
    }

    // FTMS Indoor Bike Data (2AD2). "More Data" omits speed. Additional
    // notifications can therefore update one field without replacing others.
    static func indoorReading(_ data: Data) -> Reading? {
        var packet = Packet(data)
        guard let flags = packet.word() else { return nil }
        var result = Self()
        var animationRPM: Double?
        if flags & 1 == 0 {
            guard let speed = packet.word() else { return nil }
            if speed != 0xffff { result.speedKPH = Double(speed) / 100 }
        }
        if flags & 2 != 0 { packet.skip(2) } // Average speed
        if flags & 4 != 0 {
            guard let rpm = packet.word() else { return nil }
            if rpm < 600 {
                animationRPM = Double(rpm) / 2
                result.cadence = (rpm + 1) / 2
            }
        }
        if flags & 8 != 0 { packet.skip(2) } // Average cadence
        if flags & 16 != 0 { packet.skip(3) } // Total distance
        if flags & 32 != 0 { packet.skip(2) } // Resistance level
        if flags & 64 != 0 { result.watts = packet.power() }
        if flags & 128 != 0 { packet.skip(2) } // Average power
        if flags & 256 != 0 { packet.skip(5) } // Energy, per-hour, per-minute
        if flags & 512 != 0, let bpm = packet.byte(), (1...254).contains(bpm) {
            result.heartRate = bpm
        }
        return (result, animationRPM)
    }

    static func heart(_ data: Data) -> Int? {
        var packet = Packet(data)
        guard let flags = packet.byte(), flags & 6 != 4 else { return nil } // No skin contact
        return flags & 1 == 0 ? packet.byte() : packet.word()
    }

    static func cycling(_ data: Data, isPower: Bool, crank: inout CrankCounter) -> Self? {
        cyclingReading(data, isPower: isPower, crank: &crank)?.sample
    }

    // Cycling Power Measurement (2A63) and CSC Measurement (2A5B).
    // Both have optional wheel data before the four bytes of crank data.
    static func cyclingReading(_ data: Data, isPower: Bool, crank: inout CrankCounter) -> Reading? {
        var packet = Packet(data)
        var sample = Self()
        if isPower {
            guard let flags = packet.word(), let watts = packet.power() else { return nil }
            sample.watts = watts
            guard flags & 32 != 0 else { return (sample, nil) }
            if flags & 1 != 0 { packet.skip(1) } // Pedal balance
            if flags & 4 != 0 { packet.skip(2) } // Accumulated torque
            if flags & 16 != 0 { packet.skip(6) }
        } else {
            guard let flags = packet.byte(), flags & 2 != 0 else { return nil }
            if flags & 1 != 0 { packet.skip(6) }
        }
        guard let revolutions = packet.word(), let ticks = packet.word(),
              let rpm = crank.update(UInt16(revolutions), UInt16(ticks)) else { return (sample, nil) }
        sample.cadence = Int(rpm.rounded())
        return (sample, rpm)
    }
}

struct CrankCounter {
    private var last: (revolutions: UInt16, ticks: UInt16)?

    mutating func update(_ revolutions: UInt16, _ ticks: UInt16) -> Double? {
        defer { last = (revolutions, ticks) }
        guard let last, ticks != last.ticks, revolutions != last.revolutions else { return nil }
        // Both counters roll over. Crank event time is in 1/1024 s.
        let rpm = Double(revolutions &- last.revolutions) * 60 * 1024 / Double(ticks &- last.ticks)
        return rpm <= 300 ? rpm : nil
    }
}

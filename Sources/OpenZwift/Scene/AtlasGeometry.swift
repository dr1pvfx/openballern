import Foundation

/// Inverse of scripts/world_tiles/geometry.py. ATG2 retains the original JSON
/// schema and validation. Only exact fixed-point tuples become delta streams.
enum AtlasGeometry {
    static func expand(_ data: Data, limit: Int = 8 << 20) throws -> Data {
        guard data.count <= limit else { throw RealTileError.malformed }
        guard data.starts(with: [65, 84, 71, 50]) else { return data }
        guard data.count >= 8 else { throw RealTileError.malformed }
        return try data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let end = 8 + Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
            guard end <= bytes.count else { throw RealTileError.malformed }
            var cursor = end
            var previous = Array(repeating: 0, count: 20)
            let lanes = [0, 0, 1, 3, 6, 10, 12, 16, 20]
            // Elevation, UV, survey XYZ, tree UV + measured height and width.
            let scales = [100, 10_000_000, 10_000_000, 1, 1, 1, 10_000_000, 10_000_000, 10, 10,
                          10_000_000, 10_000_000, 10_000_000, 10_000_000, 10, 10, 10_000_000, 10_000_000, 10, 10]
            var output = [UInt8]()
            output.reserveCapacity(min(limit, bytes.count * 3))
            for offset in 8..<end {
                let tag = Int(bytes[offset])
                if (1...7).contains(tag) {
                    if tag > 1 { output.append(91) }
                    for lane in lanes[tag]..<lanes[tag+1] {
                        let i = lane - lanes[tag]
                        if i != 0 { output.append(44) }
                        var code = 0, shift = 0
                        while true {
                            guard cursor < bytes.count, shift < 35 else { throw RealTileError.malformed }
                            let b = Int(bytes[cursor])
                            cursor += 1
                            code |= (b & 127) << shift
                            if b < 128 { break }
                            shift += 7
                        }
                        var n = previous[lane] + ((code >> 1) ^ -(code & 1))
                        guard abs(n) <= 100_000_000 else { throw RealTileError.malformed }
                        previous[lane] = n
                        if tag >= 5 && i < 2 {
                            guard (0...(tag == 6 ? 4096 : 8192)).contains(n) else { throw RealTileError.malformed }
                            // Match Python's exact dyadic grid and ties-to-even rounding.
                            let scaled = Double(n * (tag == 6 ? 10_000_000 : 1_000_000)) / 4096
                            n = Int(scaled.rounded(.toNearestOrEven)) * (tag == 6 ? 1 : 5)
                        }
                        decimal(n, scale: scales[lane], into: &output)
                    }
                    if tag > 1 { output.append(93) }
                } else {
                    output.append(bytes[offset])
                }
                guard output.count <= limit else { throw RealTileError.malformed }
            }
            guard cursor == bytes.count else { throw RealTileError.malformed }
            return Data(output)
        }
    }

    private static func decimal(_ n: Int, scale: Int, into output: inout [UInt8]) {
        if n < 0 { output.append(45) }
        let value = abs(n), whole = value / scale
        if whole < 10 { output.append(UInt8(whole) + 48) }
        else { output.append(contentsOf: String(whole).utf8) }
        var fraction = value % scale, place = scale
        if fraction != 0 { output.append(46) }
        while fraction != 0 {
            place /= 10
            output.append(UInt8(fraction / place) + 48)
            fraction %= place
        }
    }
}

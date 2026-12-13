import Foundation
@testable import OpenZwift

// Streaming subset of Garmin FIT. The currently recording file can have length 0
// in the header, end inside a record, and contain unknown/developer messages.
struct FITReader {
    private struct Field {
        let id: Int
        let size: Int
    }
    private struct Definition {
        let bigEndian: Bool
        let number: Int
        var fields: [Field]
        var length: Int
    }
    private var definitions = [Int: Definition]()
    private(set) var offset = 0
    private(set) var recordCount = 0
    private(set) var latest: SensorSample?
    private var end = Int.max

    mutating func read(_ bytes: Data) {
        guard bytes.startIndex == 0 else { return }
        if offset == 0 {
            guard bytes.count >= 12, bytes[0] >= 12,
                  bytes[8..<12].elementsEqual(".FIT".utf8), bytes.count >= bytes[0] else { return }
            offset = Int(bytes[0])
            let length = (4...7).reversed().reduce(0) { ($0 << 8) | Int(bytes[$1]) }
            if length > 0 { end = offset + length }
        }
        let limit = min(bytes.count, end)
        while offset < limit {
            let header = Int(bytes[offset])
            let compressed = header & 128 != 0
            let local = compressed ? (header >> 5) & 3 : header & 15
            var i = offset + 1
            if !compressed && header & 64 != 0 {
                guard i + 5 <= limit else { return }
                let big = bytes[i + 1] == 1
                let global = Int(bytes[i + (big ? 3 : 2)]) | (Int(bytes[i + (big ? 2 : 3)]) << 8)
                var def = Definition(bigEndian: big, number: global, fields: [], length: 0)
                let count = Int(bytes[i + 4])
                i += 5
                for pass in 0...(header & 32 == 0 ? 0 : 1) {
                    var n = count
                    if pass == 1 {
                        guard i < limit else { return }
                        n = Int(bytes[i])
                        i += 1
                    }
                    guard i + n * 3 <= limit else { return }
                    for _ in 0..<n {
                        let size = Int(bytes[i + 1])
                        def.fields.append(Field(id: pass == 0 ? Int(bytes[i]) : -1, size: size))
                        def.length += size
                        i += 3
                    }
                }
                definitions[local] = def
            } else {
                guard let def = definitions[local] else { return }
                let skipTimestamp = compressed && def.fields.first?.id == 253 && def.fields.first?.size == 4
                let length = def.length - (skipTimestamp ? 4 : 0)
                guard i + length <= limit else { return }
                if def.number == 20 {
                    var result = SensorSample()
                    for field in def.fields.dropFirst(skipTimestamp ? 1 : 0) {
                        switch (field.id, field.size) {
                        case (3, 1) where bytes[i] < 255: result.bpm = Int(bytes[i])
                        case (4, 1) where bytes[i] < 255: result.rpm = Int(bytes[i])
                        case (7, 2):
                            let watts = Int(bytes[def.bigEndian ? i + 1 : i]) | Int(bytes[def.bigEndian ? i : i + 1]) << 8
                            if watts < 65535 { result.watts = watts }
                        default: break
                        }
                        i += field.size
                    }
                    recordCount += 1
                    latest = result
                } else {
                    i += length
                }
            }
            offset = i
        }
    }
}

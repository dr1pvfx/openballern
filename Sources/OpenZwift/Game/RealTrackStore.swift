import Foundation
import CryptoKit

extension RealTrack {
    private static let store = RealTrackStore(directory:
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenZwift/Tracks", isDirectory: true))

    static func load(id: String) -> RealTrack? {
        store.load(id: id) ?? premade(id: id)
    }
    static func saved() -> [RealTrack] { store.saved() }
    func save() throws { try Self.store.save(self) }
    func delete() throws { try Self.delete(id: sourceRoute.id) }
    static func delete(id: String) throws { try store.delete(id: id) }
}

/// The library contains only the finished road, origin, title, source note
/// and directional IDs. Never copy GPX activities, timestamps or extensions.
final class RealTrackStore: @unchecked Sendable {
    private let directory: URL
    private let cache = NSCache<NSString, RealTrack>()
    private let suffix = "oztrack"

    init(directory: URL) {
        self.directory = directory
        cache.totalCostLimit = 32 * 1_024 * 1_024
    }

    private func url(_ id: String) -> URL {
        directory.appendingPathComponent(id).appendingPathExtension(suffix)
    }

    private struct Archive: Codable {
        let version: Int
        let id, reverseID, name, note: String
        let latitude, longitude: Int32
        let length: Double
        let road: Data
        let isReversed: Bool?

        init(_ course: RealTrack) {
            let track = course.sourceRoute
            version = course.outbound == nil ? 1 : 2
            id = track.id
            reverseID = track.reverseID
            isReversed = track.isReversed
            name = track.name
            note = track.elevationNote
            latitude = track.map.latE7
            longitude = track.map.lonE7
            length = track.length
            // Explicit little-endian triples avoid compiler SIMD padding.
            var words = [UInt64]()
            words.reserveCapacity(track.samples.count * 3)
            for p in track.samples {
                words.append(p.x.bitPattern.littleEndian)
                words.append(p.y.bitPattern.littleEndian)
                words.append(p.z.bitPattern.littleEndian)
            }
            road = words.withUnsafeBytes { Data($0) }
        }

        func decode() throws -> RealTrack {
            guard (version == 1 || version == 2), name.utf8.count <= 1024, note.utf8.count <= 256,
                  (-900_000_000...900_000_000).contains(latitude),
                  (-1_800_000_000...1_800_000_000).contains(longitude),
                  road.count % 24 == 0, (6...125_001).contains(road.count / 24) else { throw RealTrackError.storage }
            let map = TrackMap(latitude: Double(latitude)/1e7, longitude: Double(longitude)/1e7)
            let points = road.withUnsafeBytes { bytes in
                func number(_ offset: Int) -> Double {
                    let bits = bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                    return Double(bitPattern: UInt64(littleEndian: bits))
                }
                return stride(from: 0, to: bytes.count, by: 24).map {
                    SIMD3(number($0), number($0+8), number($0+16))
                }
            }
            // Older local files only recorded the direction in the generated title.
            let base = try RealTrack(name: name, note: note, map: map, ids: (id, reverseID),
                                     length: length, samples: points,
                                     isReversed: isReversed ?? name.hasSuffix(RealTrack.reverseSuffix))
            return base.rideRoute(turnAround: version == 2)
        }
    }

    static func encodeArchive(_ track: RealTrack) throws -> Data {
        guard !track.isRoaming, RealTrack.validID(track.id), RealTrack.validID(track.reverseID) else {
            throw RealTrackError.storage
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var data = try encoder.encode(Archive(track))
        data.append(contentsOf: SHA256.hash(data: data))
        return data
    }

    static func decodeArchive(_ bytes: Data, id: String) throws -> RealTrack {
        guard (33...4_000_000).contains(bytes.count), RealTrack.validID(id) else { throw RealTrackError.storage }
        let payload = bytes.dropLast(32)
        guard SHA256.hash(data: payload).elementsEqual(bytes.suffix(32)),
              let item = try? PropertyListDecoder().decode(Archive.self, from: payload),
              RealTrack.validID(item.id), RealTrack.validID(item.reverseID) else {
            throw RealTrackError.storage
        }
        let track = try item.decode()
        guard track.id == id else { throw RealTrackError.storage }
        return track
    }

    func save(_ course: RealTrack) throws {
        let track = course.sourceRoute
        let data = try Self.encodeArchive(track)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = url(track.id)
        try data.write(to: target, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    func load(id: String) -> RealTrack? {
        guard RealTrack.validID(id) else { return nil }
        // Return trips have their own multiplayer and history ID but share
        // their source file. Resolve by filename without loading every road.
        if !FileManager.default.fileExists(atPath: url(id).path) {
            let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            guard let base = files?.first(where: {
                $0.pathExtension == suffix && RealTrack.returnID(for: $0.deletingPathExtension().lastPathComponent) == id
            }), let trip = read(base.deletingPathExtension().lastPathComponent)?.rideRoute(), trip.id == id else { return nil }
            return trip
        }
        return read(id)
    }

    private func read(_ id: String) -> RealTrack? {
        let file = url(id)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int, (33...4_000_000).contains(size),
              let date = attrs[.modificationDate] as? Date else { return nil }
        // Repeated references from ride summaries share immutable geometry.
        let key = "\(id)-\(size)-\(date.timeIntervalSinceReferenceDate.bitPattern)" as NSString
        if let existing = cache.object(forKey: key) { return existing }
        guard let bytes = try? Data(contentsOf: file), bytes.count == size else { return nil }
        guard let track = try? Self.decodeArchive(bytes, id: id) else { return nil }
        cache.setObject(track, forKey: key, cost: track.samples.count * MemoryLayout<SIMD3<Double>>.stride)
        return track
    }

    func saved() -> [RealTrack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == suffix }.compactMap { load(id: $0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func delete(id: String) throws {
        guard RealTrack.validID(id) else { throw RealTrackError.storage }
        let file = url(id)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular else { throw RealTrackError.storage }
        try FileManager.default.removeItem(at: file)
        cache.removeAllObjects()
    }
}

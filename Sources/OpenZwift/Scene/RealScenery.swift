import Foundation
import Combine
import simd

/// Only immutable batches cross onto the display thread. The active view is
/// refreshed after 135 m of travel, independently of the 60 Hz render clock.
@MainActor
final class RealScenery: ObservableObject {
    @Published private(set) var status = "GPX only"
    @Published private(set) var snapshot: RealScenerySnapshot?
    private let source = RealScenerySource()
    private var task: Task<Void,Never>?
    private var activeID: String?
    private var lastDistance: Double?
    private var displayedDistance: Double?
    private var earliest = Date.distantPast
    private var retry = Date.distantFuture
    private var revision = 0

    func update(track: RealTrack, distance: Double, online: Bool) {
        guard online, distance.isFinite else { stop(); return }
        if activeID != track.id {
            stop()
            activeID = track.id
        }
        let current = min(track.length,max(0,distance))
        let moved = abs(current-(lastDistance ?? current))
        if let displayedDistance, abs(current-displayedDistance) > 325 {
            // An outage, seeking or a long desktop-mode interval can leave
            // the entire previous patch behind the rider. Restore the GPX
            // verge until a valid area for the new position is ready.
            snapshot = nil
            self.displayedDistance = nil
            status = "GPX only"
        }
        if task != nil && moved > 325 {
            task?.cancel()
            task = nil
        }
        guard task == nil else { return }
        let now = Date()
        guard now >= earliest, lastDistance == nil || moved >= 135 || now >= retry else { return }
        revision &+= 1
        let request = revision
        lastDistance = current
        earliest = now.addingTimeInterval(4)
        if snapshot == nil { status = "Loading scenery…" }
        task = Task { [weak self,source] in
            let scene = await source.load(track:track,distance:current,revision:request)
            guard !Task.isCancelled, let self, self.revision == request else { return }
            self.task = nil
            if let scene {
                self.displayedDistance = current
                self.snapshot = scene
                self.status = scene.description
                self.retry = scene.partial ? Date().addingTimeInterval(45) : .distantFuture
            } else {
                self.status = self.snapshot == nil ? "GPX only · offline" : "Scenery paused"
                self.retry = Date().addingTimeInterval(45)
            }
        }
    }

    func stop() {
        guard activeID != nil || task != nil || snapshot != nil else { return }
        task?.cancel()
        task = nil
        activeID = nil
        lastDistance = nil
        displayedDistance = nil
        earliest = .distantPast
        retry = .distantFuture
        snapshot = nil
        status = "GPX only"
    }
}

struct RealScenerySnapshot: Sendable {
    let trackID: String
    let revision: Int
    let context: WorldMesh
    let shadowStart: Int
    let mapRoads: [[SIMD2<Double>]]
    let areaLabel: String?
    let description: String
    let partial: Bool
    let buildingCount: Int

    func segment(_ index: Int,track: RealTrack) -> (WorldMesh,Int) {
        Self.road(index,track:track,offline:track.id != trackID)
    }

    static func fallback(_ index: Int,track: RealTrack) -> (WorldMesh,Int) {
        road(index,track:track,offline:true)
    }

    /// The GPX line is the authoritative surface under the tyres, including
    /// on bridges, at intersections, or when the map and GPS disagree.
    private static func road(_ index: Int,track: RealTrack,offline: Bool) -> (WorldMesh,Int) {
        var mesh = WorldMesh()
        mesh.vertices.reserveCapacity(9400)
        let start = Float(index)*100
        var a = track.sample(start)
        for i in 0..<100 {
            let b = track.sample(start+Float(i+1))
            func lane(_ lo: Float,_ hi: Float,_ tint: UInt32,_ low: Float = 0,_ high: Float = 0) {
                mesh.quad(a.point(lo,low),a.point(hi,high),b.point(hi,high),b.point(lo,low),tint)
            }
            lane(-0.06,0.06,i%8 < 3 ? 0xffe69f : 0x656e79)
            for s: Float in [-1,1] {
                lane(s*0.06,s*0.76,0x656e79)
                lane(s*0.76,s*1.08,0x616a74)
                lane(s*1.08,s*2.08,0x656e79)
                lane(s*2.08,s*2.53,0x616a74)
                lane(s*2.53,s*3.22,0x656e79)
                lane(s*3.22,s*3.34,0xfffae7)
                lane(s*3.34,s*3.62,0x666d75)
                lane(s*3.62,s*3.97,0xb7af97,0,-0.025)
                lane(s*3.97,s*4.68,0x978f79,-0.025,-0.49)
                if offline {
                    lane(s*4.68,s*12,0x82a981,-0.49,-0.82)
                    lane(s*12,s*80,0x71987e,-0.82,-8.2)
                }
            }
            a = b
        }
        let shadowStart = mesh.vertices.count
        if index == Int(track.length) / 100 {
            mesh.sprintGate(track.sample(Float(track.length)),finish:true)
        }
        return (mesh,shadowStart)
    }
}

/// Public, attribution-required OpenFreeMap/OpenMapTiles data derived from
/// OpenStreetMap, and Mapzen terrain on AWS. Cache tiles in memory only.
/// One serial request stream, no prefetch for an entire route.
actor RealScenerySource {
    private struct Metadata: Decodable { let tiles: [String] }
    private let session: URLSession
    private var template: String?
    private var templateDate = Date.distantPast
    private var mapID: String?
    private var vectors = [RealTileID:[RealMapFeature]]()
    private var elevations = [RealTileID:RealHeightTile]()
    private var recent = [RealTileID]()
    private var nextRequest = Date.distantPast
    private var unavailable = [RealTileID:Date]()
    private var hostRetry = [String:Date]()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 10
        config.httpAdditionalHeaders = ["User-Agent":"\(AppIdentity.name)/\(AppIdentity.version) macOS GPX scenery"]
        session = URLSession(configuration:config)
    }

    private func bytes(_ url: URL,limit: Int) async throws -> Data {
        guard let host = url.host, Date() >= hostRetry[host,default:.distantPast] else {
            throw RealTileError.unavailable
        }
        let delay = nextRequest.timeIntervalSinceNow
        if delay > 0 { try await Task.sleep(nanoseconds:UInt64(min(delay,2)*1e9)) }
        try Task.checkCancellation()
        nextRequest = Date().addingTimeInterval(0.35)
        do {
            let (data,response) = try await session.data(from:url)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw RealTileError.unavailable }
            if http.statusCode == 429 || http.statusCode >= 500 {
                let retry = http.value(forHTTPHeaderField:"Retry-After").flatMap(Double.init) ?? 40
                hostRetry[host] = Date().addingTimeInterval(min(86_400,max(40,retry)))
            }
            guard http.statusCode == 200,!data.isEmpty,data.count <= limit else { throw RealTileError.unavailable }
            return data
        } catch {
            // A disconnected host should cost one timeout, not a series
            // of tile timeouts. Its neighbour service can still succeed.
            if !Task.isCancelled, error is URLError {
                hostRetry[host] = Date().addingTimeInterval(40)
            }
            throw error
        }
    }

    private func mapTemplate() async throws -> String {
        if let template, Date().timeIntervalSince(templateDate) < 86400 { return template }
        let url = URL(string:"https://tiles.openfreemap.org/planet")!
        let data = try await bytes(url,limit:512_000)
        let info = try JSONDecoder().decode(Metadata.self,from:data)
        guard let path = info.tiles.first,
              path.hasPrefix("https://tiles.openfreemap.org/planet/"),
              path.hasSuffix("/{z}/{x}/{y}.pbf") else { throw RealTileError.unavailable }
        template = path
        templateDate = Date()
        return path
    }

    private func vector(_ key: RealTileID,track: RealTrack) async throws -> [RealMapFeature] {
        if let hit = vectors[key] { return hit }
        let pattern = try await mapTemplate()
        let path = pattern.replacingOccurrences(of:"{z}",with:String(key.z))
            .replacingOccurrences(of:"{x}",with:String(key.x)).replacingOccurrences(of:"{y}",with:String(key.y))
        guard let url = URL(string:path), url.host == "tiles.openfreemap.org" else { throw RealTileError.unavailable }
        let data = try await bytes(url,limit:6_000_000)
        try Task.checkCancellation()
        let result = try RealVectorTile.decode(data,tile:key,track:track)
        vectors[key] = result
        return result
    }

    private func height(_ key: RealTileID) async throws -> RealHeightTile {
        if let hit = elevations[key] { return hit }
        let path = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(key.z)/\(key.x)/\(key.y).png"
        guard let url = URL(string:path) else { throw RealTileError.unavailable }
        let data = try await bytes(url,limit:1_000_000)
        try Task.checkCancellation()
        let result = try RealHeightTile(data:data)
        elevations[key] = result
        return result
    }

    func load(track: RealTrack,distance: Double,revision: Int) async -> RealScenerySnapshot? {
        if track.id != mapID {
            vectors.removeAll()
            mapID = track.id
        }
        let point = track.coordinate(at:min(track.length,distance+90))
        guard abs(point.latitude) <= 85.051128 else { return nil }
        let maps = RealTileID.nearby(point,zoom:14,meters:495)
        let terrain = RealTileID.nearby(point,zoom:12,meters:770)
        var tiles = [RealTileID:RealHeightTile]()
        var features = [RealMapFeature]()
        var hasMap = false, partial = false
        unavailable = unavailable.filter { $0.value > Date() }
        let order = Array(maps.prefix(1))+terrain+Array(maps.dropFirst())
        for tile in order {
            if Task.isCancelled { return nil }
            if unavailable[tile] != nil { partial = true; continue }
            do {
                if tile.z == 14 {
                    features += try await vector(tile,track:track)
                    hasMap = true
                } else {
                    tiles[tile] = try await height(tile)
                }
                recent.removeAll { $0 == tile }
                recent.append(tile)
                if recent.count > 10 {
                    let id = recent.removeFirst()
                    vectors[id] = nil
                    elevations[id] = nil
                }
            } catch {
                if Task.isCancelled { return nil }
                partial = true
                unavailable[tile] = Date().addingTimeInterval(40)
            }
        }
        guard hasMap || !tiles.isEmpty, !Task.isCancelled else { return nil }
        return RealSceneryMesh.build(track:track,distance:distance,features:features,tiles:tiles,
                                      mapped:hasMap,partial:partial,revision:revision)
    }
}

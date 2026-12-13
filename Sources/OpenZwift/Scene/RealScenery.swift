import Foundation
import Combine
import simd

/// Only immutable batches cross onto the display thread. The active view is
/// refreshed by route distance or displacement, independently of the 60 Hz clock.
@MainActor
final class RealScenery: ObservableObject {
    @Published private(set) var status = "GPX only"
    @Published private(set) var snapshot: RealScenerySnapshot?
    // A nil style automatically uses the best available regional look.
    var mapStyle: MapStyle? {
        didSet { if mapStyle != oldValue { stop() } }
    }
    private let source: RealScenerySource
    private var activeServer: URL?
    private var task: Task<Void,Never>?
    private var activeID: String?
    private var lastPosition: SceneryPoint?
    private var displayedPosition: SceneryPoint?
    private var latestPosition = SceneryPoint.zero
    private var earliest = Date.distantPast
    private var retry = Date.distantFuture
    private var revision = 0

    init(source: RealScenerySource = RealScenerySource()) { self.source = source }

    func update(track: RealTrack, distance: Double, online: Bool, roam: RoamPose? = nil,
                server: OnlineServer = .defaultMaps) {
        guard distance.isFinite, online || !track.isRoaming else { stop(); return }
        let host = online ? server.url : nil
        if activeID != track.id || activeServer != host {
            stop()
            activeID = track.id
            activeServer = host
        }
        let current = min(track.length,max(0,distance))
        // Backtracking and tight turns must not page new tiles each time the
        // odometer rolls over. The anchor has no distance or route samples.
        let position = track.isRoaming ? roam?.xy ?? .zero : SceneryPoint(current,0)
        guard length_squared(position).isFinite else { return }
        latestPosition = position
        let moved = length(position-(lastPosition ?? position))
        if let displayedPosition, length(position-displayedPosition) > (track.isRoaming ? 390 : 325) {
            // An outage, seeking or a long desktop-mode interval can leave
            // the entire previous patch behind the rider. Restore the GPX
            // verge until a valid area for the new position is ready.
            snapshot = nil
            self.displayedPosition = nil
            status = track.isRoaming ? "Loading streets…" : "GPX only"
        }
        if task != nil && moved > 325 {
            task?.cancel()
            task = nil
        }
        guard task == nil else { return }
        let now = Date()
        guard now >= earliest, lastPosition == nil || moved >= (track.isRoaming ? 110 : 135) || now >= retry else { return }
        revision &+= 1
        let request = revision
        lastPosition = position
        earliest = now.addingTimeInterval(4)
        if snapshot == nil && online { status = track.isRoaming ? "Loading streets…" : "Loading scenery…" }
        task = Task { [weak self,source,mapStyle] in
            let scene = await source.load(track:track,distance:current,revision:request,roam:roam,
                                          online:online,style:mapStyle,server:server)
            guard !Task.isCancelled, let self, self.revision == request else { return }
            self.task = nil
            if let scene, !track.isRoaming || scene.roamSurface?.contains(self.latestPosition) == true {
                self.displayedPosition = position
                self.snapshot = scene
                self.status = scene.description
                self.retry = scene.partial ? Date().addingTimeInterval(45) : .distantFuture
            } else if !online {
                self.snapshot = nil
                self.displayedPosition = nil
                self.status = "GPX only"
                self.retry = .distantFuture
            } else {
                let offline = track.isRoaming ? "No streets loaded · retrying" : "GPX only · offline"
                self.status = self.snapshot == nil ? offline : "Scenery paused"
                // A slow partial response may no longer cover the rider.
                // Retain the previous usable patch and page the current one.
                self.retry = Date().addingTimeInterval(scene == nil ? 45 : 4)
            }
        }
    }

    func stop() {
        guard activeID != nil || task != nil || snapshot != nil else { return }
        task?.cancel()
        task = nil
        activeID = nil
        lastPosition = nil
        displayedPosition = nil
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
    private(set) var roamSurface: RoamSurface? = nil
    var mapCredits: [String] = []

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
        guard !track.isRoaming else { return (mesh,0) }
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
    private let library: MapLibrary
    private let community: CommunityMaps
    private var template: String?
    private var templateDate = Date.distantPast
    private var mapID: String?
    private var vectors = [RealTileID:[RealMapFeature]]()
    private var elevations = [RealTileID:RealHeightTile]()
    private var recent = [RealTileID]()
    private var nextRequest = Date.distantPast
    private var unavailable = [RealTileID:Date]()
    private var hostRetry = [String:Date]()

    init(library: MapLibrary = .shared, community: CommunityMaps = CommunityMaps()) {
        self.library = library
        self.community = community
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

    func load(track: RealTrack,distance: Double,revision: Int,roam: RoamPose? = nil,
              online: Bool = true, style: MapStyle? = nil,
              server: OnlineServer = .defaultMaps) async -> RealScenerySnapshot? {
        if track.id != mapID {
            vectors.removeAll()
            mapID = track.id
        }
        let point = track.isRoaming ? track.map.unproject(roam?.xy ?? .zero,elevation:0)
                                    : track.coordinate(at:min(track.length,distance+90))
        guard abs(point.latitude) <= 85.051128 else { return nil }
        let maps = RealTileID.nearby(point,zoom:14,meters:495)
        let terrain = RealTileID.nearby(point,zoom:12,meters:770)
        var tiles = [RealTileID:RealHeightTile]()
        var features = [RealMapFeature]()
        var coverage = Set<RealTileID>()
        var hasMap = false, partial = false
        unavailable = unavailable.filter { $0.value > Date() }
        var enhancements = [RealTileID:MapTile]()
        for id in maps {
            guard !Task.isCancelled else { return nil }
            var tile = await library.local(id, style: style ?? .game)
            if tile == nil && style == nil { tile = await library.local(id, style: .realistic) }
            if tile == nil && online { tile = await community.approved(id, style: style, server: server) }
            if tile == nil { tile = await library.bundled(id, style: style ?? .game) }
            guard let tile else { continue }
            enhancements[id] = tile
            // Keep the entire live street and collision layer in free roam.
            // Simplified geometry can omit bridge tags and courtyard holes.
            // The improved terrain and imagery still apply to this area.
            if !track.isRoaming {
                features += tile.features(track: track)
                hasMap = true
                coverage.insert(id)
            }
        }
        let missing = maps.filter { !coverage.contains($0) }
        let ground = enhancements.count == maps.count ? [] : terrain
        let order = online ? Array(missing.prefix(1))+ground+Array(missing.dropFirst()) : []
        if !online { partial = !missing.isEmpty }
        for tile in order {
            if Task.isCancelled { return nil }
            if unavailable[tile] != nil { partial = true; continue }
            do {
                if tile.z == 14 {
                    features += try await vector(tile,track:track)
                    hasMap = true
                    coverage.insert(tile)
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
        if track.isRoaming {
            guard let center = maps.first, coverage.contains(center) else { return nil }
        }
        var scene = RealSceneryMesh.build(track:track,distance:distance,features:features,tiles:tiles,
                                          mapped:hasMap,partial:partial,revision:revision,roam:roam,
                                          coverage:coverage,enhancements:enhancements)
        scene?.mapCredits = Set(enhancements.values.map(\.credit)).sorted()
        return scene
    }
}

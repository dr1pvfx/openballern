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
    var mapStyle: RideMapLook? {
        didSet { if mapStyle != oldValue { stop() } }
    }
    private let source: RealScenerySource
    private var activeServer: URL?
    private var activeOnline = false
    private var task: Task<Void,Never>?
    private var activeID: String?
    private var lastPosition: SceneryPoint?
    private var displayedPosition: SceneryPoint?
    private var latestPosition = SceneryPoint.zero
    private var earliest = Date.distantPast
    private var retry = Date.distantFuture
    private var probe = Date.distantFuture
    private var revision = 0

    private let clock: () -> Date

    init(source: RealScenerySource = RealScenerySource(), clock: @escaping () -> Date = { Date() }) {
        self.source = source
        self.clock = clock
    }

    func update(track: RealTrack, distance: Double, online: Bool, roam: RoamPose? = nil,
                server: OnlineServer = .defaultMaps) {
        guard distance.isFinite, online || !track.isRoaming else { stop(); return }
        let host = server.url
        if activeID != track.id || activeServer != host || activeOnline != online {
            stop()
            activeID = track.id
            activeServer = host
            activeOnline = online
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
        let now = clock()
        guard now >= earliest else { return }
        if lastPosition != nil, moved < (track.isRoaming ? 110 : 135), now < retry {
            // A complete fallback scene can still gain an Atlas tile while
            // stopped. Only rebuild its mesh if the probe finds new data.
            guard now >= probe, online, let pending = snapshot?.pendingAtlas, !pending.isEmpty else { return }
            probe = now.addingTimeInterval(30)
            task = Task { [weak self, source] in
                let arrived = await source.hasNewAtlas(pending, server:server)
                guard !Task.isCancelled, let self else { return }
                self.task = nil
                if arrived { self.retry = .distantPast }
            }
            return
        }
        revision &+= 1
        let request = revision
        lastPosition = position
        earliest = now.addingTimeInterval(4)
        if snapshot == nil && online { status = track.isRoaming ? "Loading streets…" : "Loading scenery…" }
        task = Task { [weak self,source,mapStyle] in
            let scene = await source.load(track:track,distance:current,revision:request,roam:roam,
                                          online:online,look:mapStyle,server:server)
            guard !Task.isCancelled, let self, self.revision == request else { return }
            self.task = nil
            if let scene, !track.isRoaming || scene.roamSurface?.contains(self.latestPosition) == true {
                self.displayedPosition = position
                self.snapshot = scene
                self.status = scene.description
                self.probe = scene.pendingAtlas.isEmpty ? .distantFuture : self.clock().addingTimeInterval(30)
                self.retry = scene.partial ? self.clock().addingTimeInterval(45) : .distantFuture
            } else if !online || mapStyle == .realistic {
                self.snapshot = nil
                self.displayedPosition = nil
                self.status = "GPX only"
                self.retry = .distantFuture
            } else {
                let offline = track.isRoaming ? "No streets loaded · retrying" : "GPX only · offline"
                self.status = self.snapshot == nil ? offline : "Scenery paused"
                // A slow partial response may no longer cover the rider.
                // Retain the previous usable patch and page the current one.
                self.retry = self.clock().addingTimeInterval(scene == nil ? 45 : 4)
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
        probe = .distantFuture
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
    var pendingAtlas: [RealTileID] = []

    func segment(_ index: Int,track: RealTrack) -> (WorldMesh,Int) {
        Self.road(index,track:track,offline:track.id != trackID, survey: !context.photogrammetry.isEmpty)
    }

    static func fallback(_ index: Int,track: RealTrack) -> (WorldMesh,Int) {
        road(index,track:track,offline:true)
    }

    /// The GPX line is the authoritative surface under the tyres, including
    /// on bridges, at intersections, or when the map and GPS disagree.
    private static func road(_ index: Int,track course: RealTrack,offline: Bool, survey: Bool = false) -> (WorldMesh,Int) {
        let track = course.sourceRoute
        var mesh = WorldMesh()
        guard !track.isRoaming else { return (mesh,0) }
        let start = Float(index)*100
        if course.outbound != nil && (index < -1 || start > Float(track.length) + 6) { return (mesh,0) }
        mesh.vertices.reserveCapacity(9400)
        // Leave a level landing beyond the turnaround stripe. The lane
        // arc turns on this apron even when the approach is a steep climb.
        func surface(_ meters: Float) -> RoadPoint {
            guard course.outbound != nil, meters > Float(track.length) else { return track.sample(meters) }
            let end = track.sample(Float(track.length))
            let forward = cross(up, end.right)
            return RoadPoint(p: end.p + forward * (meters - Float(track.length)), forward: forward,
                             right: end.right, phase: end.phase)
        }
        var a = surface(start)
        for i in 0..<100 {
            let meters = start + Float(i + 1)
            if course.outbound != nil && meters > Float(track.length) + 6 { break }
            let b = surface(meters)
            func lane(_ lo: Float,_ hi: Float,_ tint: UInt32,_ low: Float = 0,_ high: Float = 0) {
                mesh.quad(a.point(lo,low),a.point(hi,high),b.point(hi,high),b.point(lo,low),tint)
            }
            if survey {
                // Only cover the smoothed ride surface. Keep photographed
                // shoulders and crossings visible right up to the lane.
                lane(-2.44,2.44,0x67696a)
                for s: Float in [-1,1] {
                    lane(s*2.44,s*2.51,0xd4d2c8)
                    lane(s*2.51,s*2.69,0x626465)
                    lane(s*2.69,s*2.98,0x595a59,0,-0.25)
                }
                a = b
                continue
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
        if offline, course.outbound != nil, index == Int(track.length) / 100 {
            // Continue the verge past the paved apron in the GPX-only view.
            // Live or downloaded tiles already supply the surrounding ground.
            let edge = surface(floor(Float(track.length) + 6))
            let far = edge.forward * 80 - up * 8
            for sign: Float in [-1, 1] {
                var previous = edge.p
                for (width, drop) in [(3.62, 0.0), (3.97, 0.025), (4.68, 0.49), (12, 0.82), (80, 8.2)] {
                    let next = edge.point(sign * Float(width), -Float(drop))
                    mesh.quad(previous, next, next + far, previous + far, width > 12 ? 0x71987e : 0x82a981)
                    previous = next
                }
            }
        }
        let shadowStart = mesh.vertices.count
        if index == Int(track.length) / 100 {
            let gate = track.sample(Float(track.length))
            mesh.sprintGate(gate,finish:true)
            if course.outbound != nil { turnaroundSign(gate, into: &mesh) }
        }
        if course.outbound != nil && index == 0 {
            mesh.sprintGate(course.sample(Float(course.length)), finish: true)
        }
        return (mesh,shadowStart)
    }

    private static func turnaroundSign(_ gate: RoadPoint, into mesh: inout WorldMesh) {
        // A roadside U-turn arrow remains visible below the checkered arch.
        let right = gate.right, front = -cross(up, right)
        // A low chevron board marks the far edge of the paved turning area.
        let board = gate.point(0, 0.82) - front * 4.8
        for sign: Float in [-1, 1] {
            mesh.box(board + right * (2.12 * sign) - up * 0.42, V3(0.10, 0.88, 0.10), 0x474e59, right: right)
        }
        mesh.box(board, V3(5.2, 0.68, 0.12), 0x152637, right: right)
        for i in -3...3 {
            let arrow = board + right * (Float(i) * 0.72 - 0.23) + front * 0.07
            for side: Float in [-1, 1] {
                let tail = arrow + right * 0.24 + up * (side * 0.28)
                mesh.quad(arrow, tail, tail + right * 0.22, arrow + right * 0.22, 0xfff5df, front)
            }
        }
        let center = gate.point(3.96, 2.8) + front * 0.46
        mesh.box(center, V3(1.34, 1.48, 0.12), 0xff6328, right: right)
        func point(_ x: Float, _ y: Float) -> V3 { center + front * 0.10 + right * x + up * y }
        func line(_ a: V3, _ b: V3) { mesh.tube(a, b, 0.075, 0xffffff, n: 8, caps: true) }
        line(point(0.30,-0.46), point(0.30,0.12))
        var previous = point(0.30,0.12)
        for i in 1...12 {
            let angle = Float(i) * .pi / 12
            let next = point(0.30*cos(angle), 0.12 + 0.30*sin(angle))
            line(previous, next)
            previous = next
        }
        let tip = point(-0.30,-0.38)
        line(previous, tip)
        for x: Float in [-0.51,-0.09] { line(tip, point(x,-0.14)) }
    }
}

/// Public, attribution-required OpenFreeMap/OpenMapTiles data derived from
/// OpenStreetMap, and Mapzen terrain on AWS. Live requests are transient.
/// Only an explicit offline download writes tiles to persistent storage.
actor RealScenerySource {
    private struct Metadata: Decodable { let tiles: [String] }
    private let session: URLSession
    private let library: MapLibrary
    private let community: CommunityMaps
    private let stream: AtlasStream
    private let offline: OfflineMaps
    private let photoScene: PhotoMapScene
    private var preparedVectors = [RealTileID:(track: String, data: Data, features: [RealMapFeature])]()
    private var preparedHeights = [RealTileID:(Data,RealHeightTile)]()
    private var template: String?
    private var templateDate = Date.distantPast
    private var mapID: String?
    private var vectors = [RealTileID:[RealMapFeature]]()
    private var elevations = [RealTileID:RealHeightTile]()
    private var recent = [RealTileID]()
    private var nextRequest = Date.distantPast
    private var unavailable = [RealTileID:Date]()
    private var hostRetry = [String:Date]()

    init(library: MapLibrary = .shared, community: CommunityMaps = CommunityMaps(),
         offline: OfflineMaps = .shared, photoMaps: PhotoMapLibrary = .shared, stream: AtlasStream = AtlasStream()) {
        self.library = library
        self.community = community
        self.stream = stream
        self.offline = offline
        photoScene = PhotoMapScene(library: photoMaps)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 10
        config.httpAdditionalHeaders = ["User-Agent":"\(AppIdentity.name)/\(AppIdentity.version) macOS GPX scenery"]
        session = URLSession(configuration:config)
    }

    func hasNewAtlas(_ ids: [RealTileID], server: OnlineServer) async -> Bool {
        let found = await stream.nearby(ids, server:server)
        return !found.isEmpty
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

    // Reuse a projection only while its matching file is still installed.
    // A previous live request must never count as a saved offline map.
    private func savedFeatures(_ id: RealTileID, track: RealTrack) async -> [RealMapFeature]? {
        guard let data = await offline.data(id) else { return nil }
        if let saved = preparedVectors[id], saved.track == track.id, saved.data == data { return saved.features }
        guard let result = try? RealVectorTile.decode(data, tile: id, track: track) else { return nil }
        preparedVectors[id] = (track.id, data, result)
        return result
    }

    private func savedHeight(_ id: RealTileID) async -> RealHeightTile? {
        guard let data = await offline.data(id) else { return nil }
        if let (bytes, result) = preparedHeights[id], bytes == data { return result }
        guard let result = try? RealHeightTile(data: data) else { return nil }
        preparedHeights[id] = (data, result)
        return result
    }

    /// Only explicit Realistic rides read the heavy mesh library. They never
    /// look up community or provider tiles, including at the edge of a scan.
    func load(track: RealTrack, distance: Double, revision: Int, roam: RoamPose? = nil,
              online: Bool, look: RideMapLook?, server: OnlineServer = .defaultMaps) async -> RealScenerySnapshot? {
        guard look == .realistic, !track.isRoaming else {
            await photoScene.reset()
            return await load(track: track, distance: distance, revision: revision, roam: roam,
                              online: online, style: look?.quality, server: server)
        }
        let photo = await photoScene.load(track: track, distance: distance)
        guard !Task.isCancelled else { return nil }
        // Keep the 2D streets and game geometry available for the minimap,
        // coverage gaps or a GPU that cannot allocate the photographic page.
        var game = await load(track: track, distance: distance, revision: revision, online: false,
                              style: photo == nil ? .high : .normal)
        if game == nil, photo == nil, !Task.isCancelled {
            game = await load(track: track, distance: distance, revision: revision, online: false, style: .normal)
        }
        guard !Task.isCancelled, game != nil || photo != nil else { return nil }
        var context = game?.context ?? WorldMesh()
        context.photogrammetry = photo?.surfaces ?? []
        let description = photo == nil ? (game?.description ?? "GPX") + " · no 3D scan" : "Realistic · Local 3D"
        var result = RealScenerySnapshot(trackID: track.id, revision: revision, context: context,
                                         shadowStart: game?.shadowStart ?? 0, mapRoads: game?.mapRoads ?? [],
                                         areaLabel: game?.areaLabel, description: description,
                                         partial: photo == nil, buildingCount: game?.buildingCount ?? 0)
        result.mapCredits = (photo?.credits ?? []) + (game?.mapCredits ?? [])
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
        preparedVectors = preparedVectors.filter { maps.contains($0.key) }
        preparedHeights = preparedHeights.filter { terrain.contains($0.key) }
        var tiles = [RealTileID:RealHeightTile]()
        var features = [RealMapFeature]()
        var coverage = Set<RealTileID>()
        var hasMap = false, partial = false
        unavailable = unavailable.filter { $0.value > Date() }
        var enhancements = [RealTileID:MapTile]()
        var surveys = [SurveyDetails]()
        var atlasCredits = Set<String>()
        var atlases = [RealTileID:AtlasTile]()
        var pending = [RealTileID]()
        var bundled = 0, downloaded = false, surveyed = false, live = false
        for id in maps {
            guard !Task.isCancelled else { return nil }
            var tile = await library.local(id, style: style ?? .normal)
            if tile == nil && style == nil { tile = await library.local(id, style: .high) }
            if let tile {
                enhancements[id] = tile
            } else if let (base, atlas) = await library.atlas(id, style:style ?? .normal) {
                enhancements[id] = base
                atlases[id] = atlas
            } else if !track.isRoaming, let saved = await offline.atlas(id, server: server) {
                enhancements[id] = saved.tile
                atlases[id] = saved
            } else if online && (track.isRoaming || !OfflineMaps.included.contains(id)) {
                if track.isRoaming {
                    pending.append(id)
                } else if await offline.data(id) == nil {
                    pending.append(id)
                }
            }
        }
        let streamed = await stream.nearby(pending, server:server)
        for (id, cell) in streamed {
            enhancements[id] = cell.base(style)
            atlases[id] = cell.atlas
        }
        for id in maps {
            guard !Task.isCancelled else { return nil }
            var tile = enhancements[id]
            if let atlas = atlases[id] {
                atlasCredits.formUnion(atlas.credits)
                if !track.isRoaming {
                    features += atlas.features(track:track, near:point)
                    hasMap = true
                    coverage.insert(id)
                }
                continue
            }
            if tile == nil && pending.contains(id) {
                tile = await community.approved(id, style: style, server: server)
            }
            var measurements: SurveyDetails?
            if tile == nil {
                tile = await library.bundled(id, style: style ?? .normal)
                if tile != nil {
                    bundled += 1
                    if !track.isRoaming { measurements = await library.survey(id) }
                }
                if let survey = await library.vegetation(id) {
                    features += survey.features(track: track)
                    surveyed = true
                }
            }
            guard let tile else { continue }
            enhancements[id] = tile
            // Keep the entire live street and collision layer in free roam.
            // Simplified geometry can omit bridge tags and courtyard holes.
            // The improved terrain and imagery still apply to this area.
            if !track.isRoaming {
                var mapped = tile.features(track:track)
                if let measurements {
                    measurements.apply(to:&mapped,from:tile)
                    surveys.append(measurements)
                }
                features += mapped
                hasMap = true
                coverage.insert(id)
            }
        }
        let missing = maps.filter { !coverage.contains($0) }
        let ground = enhancements.count == maps.count ? [] : terrain
        let order = Array(missing.prefix(1))+ground+Array(missing.dropFirst())
        for tile in order {
            if Task.isCancelled { return nil }
            // In free roam always obtain the current live street network.
            if !track.isRoaming {
                if tile.z == 14, let saved = await savedFeatures(tile, track: track) {
                    features += saved
                    coverage.insert(tile)
                    hasMap = true
                    downloaded = true
                    continue
                }
                if tile.z == 12, let saved = await savedHeight(tile) {
                    tiles[tile] = saved
                    downloaded = true
                    continue
                }
            }
            guard online, unavailable[tile] == nil else { partial = true; continue }
            do {
                if tile.z == 14 {
                    let streets = try await vector(tile,track:track)
                    if let atlas = atlases[tile] {
                        // Free roam needs live junctions, bridges and courtyard
                        // holes for steering and collisions. Replace only the
                        // measured vegetation and street furniture layers.
                        features += streets.filter {
                            !($0.isMappedTree && !atlas.trees.isEmpty) &&
                            !($0.category == "street_lamp" && !atlas.lamps.isEmpty)
                        }
                        features += atlas.features(track:track, near:point).filter {
                            ($0.isMappedTree && !atlas.trees.isEmpty) || $0.category == "street_lamp" || $0.layer == "vegetation"
                        }
                    } else {
                        features += streets
                    }
                    hasMap = true
                    coverage.insert(tile)
                } else {
                    tiles[tile] = try await height(tile)
                }
                live = true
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
        let source: RealSceneryMesh.MapSource
        if !streamed.isEmpty {
            source = .streamed
        } else if !atlases.isEmpty {
            source = .atlas
        } else if bundled > 0 && bundled == enhancements.count {
            source = .premade
        } else if downloaded && enhancements.isEmpty && !online {
            source = .downloaded
        } else {
            source = .custom
        }
        var scene = RealSceneryMesh.build(track:track,distance:distance,features:features,tiles:tiles,
                                          mapped:hasMap,partial:partial,revision:revision,roam:roam,
                                          coverage:coverage,enhancements:enhancements,mapSource:source,surveys:surveys)
        var credits = Set(enhancements.values.map(\.credit))
        credits.formUnion(atlasCredits)
        credits.formUnion(surveys.map(\.credit))
        if downloaded || live {
            credits.insert("OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors (ODbL) · Mapzen terrain on AWS")
        } else if surveyed && bundled == 0 {
            credits.insert("© OpenStreetMap contributors (ODbL) · https://osm.org/copyright")
        }
        scene?.mapCredits = credits.sorted()
        scene?.pendingAtlas = pending.filter { streamed[$0] == nil }
        return scene
    }
}

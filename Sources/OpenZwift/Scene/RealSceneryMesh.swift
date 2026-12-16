import Foundation
import simd

/// Constructed on the scenery actor. The first draw contains relief and
/// connected ways. Buildings, street furniture and foliage cast shadows.
enum RealSceneryMesh {
    enum MapSource: String {
        case atlas = "Atlas"
        case atlasPro = "Atlas PRO"
        case streamed = "Live Atlas"
        case streamedPro = "Live Atlas PRO"
        case premade = "Premade"
        case downloaded = "Offline"
        case custom = "AI"
    }

    static func build(track: RealTrack, distance: Double, features: [RealMapFeature],
                      tiles: [RealTileID:RealHeightTile], mapped: Bool, partial: Bool,
                      revision: Int, roam: RoamPose? = nil, coverage: Set<RealTileID>? = nil,
                      enhancements: [RealTileID:MapTile] = [:], mapSource: MapSource = .custom,
                      surveys: [SurveyDetails] = []) -> RealScenerySnapshot? {
        let rider, center: SceneryPoint
        if track.isRoaming {
            guard mapped else { return nil }
            rider = roam?.xy ?? .zero
            center = rider
        } else {
            let fix = track.coordinate(at:min(track.length,distance+90))
            center = track.project(latitude:fix.latitude,longitude:fix.longitude)
            let location = track.sample(Float(distance)).p
            rider = SceneryPoint(Double(location.x),-Double(location.z))
        }
        var local = [RealMapFeature](), place: String?
        var best = 1_500.0
        for item in features {
            if item.layer == "place", let name = item.tags["name"], !name.isEmpty {
                let d = length(item.lo-rider)
                if d < best { place = String(name.prefix(48)); best = d }
            } else if item.hi.x > center.x-520, item.hi.y > center.y-520,
                      item.lo.x < center.x+520, item.lo.y < center.y+520 {
                local.append(item)
            }
        }
        guard !Task.isCancelled else { return nil }
        let photos = enhancements.filter { $0.value.style == .high }
        let combined = terrainTiles(tiles,adding:enhancements)
        let terrain = RealSceneryTerrain(track:track,distance:distance,at:center,tiles:combined,areas:local)
        var surface = track.isRoaming ? RoamSurface(land:terrain,coverage:coverage) : nil
        if track.isRoaming {
            for shape in local where shape.layer == "water" && shape.kind == 3 { surface?.addObstacle(shape) }
        }
        var mesh = WorldMesh()
        mesh.vertices.reserveCapacity(510_000)
        terrain.draw(&mesh)
        drape(photos,track:track,from:0,onto:&mesh)
        guard !Task.isCancelled else { return nil }

        // Prioritise nearby streets above footpaths, then fill in paths while
        // there is room. Trim detail in dense cities, never the rider's GPX.
        func range(_ item: RealMapFeature) -> Double {
            terrain.focus.nearest(item.lo,item.hi).squared
        }
        let streets = local.filter { $0.kind == 2 && ($0.layer == "transportation" || $0.layer == "waterway") }
            .compactMap { item -> (Double,RealMapFeature,Way)? in
                guard let way = Way(item) else { return nil }
                return (range(item)+(way.path ? 1_600 : 0),item,way)
            }.sorted { $0.0 < $1.0 }
        var roads = [[SceneryPoint]]()
        let pavingLimit = mesh.vertices.count + (track.isRoaming ? 142_000 : 95_000)
        var markings = [Marking]()
        var street = RealSceneryDetails(land:terrain)
        for (index,entry) in streets.enumerated() {
            guard !Task.isCancelled else { return nil }
            let (_,item,way) = entry
            for line in item.paths where line.count > 1 {
                if !way.water && roads.count < 300 && (!track.isRoaming || mesh.vertices.count < pavingLimit) {
                    roads.append(line)
                }
                if mesh.vertices.count < pavingLimit {
                    way.draw(line,id:index,on:terrain,into:&mesh,limit:pavingLimit,surface:&surface,markings:&markings,street:&street)
                }
            }
        }
        if track.isRoaming {
            guard surface?.hasRoads == true, surface?.contains(rider) == true else { return nil }
        }
        let trimLimit = mesh.vertices.count+68_000
        for span in markings {
            if mesh.vertices.count >= trimLimit { break }
            span.way.trim(span,street:street,into:&mesh)
        }
        street.edges(local,into:&mesh)
        let shadowStart = mesh.vertices.count
        // Use the same footprint and courtyard test to keep plants and
        // street furniture out of buildings on both kinds of ride.
        var occupied = surface ?? RoamSurface(land:terrain)
        let buildings = local.filter { $0.layer == "building" && $0.kind == 3 }
            .map { (terrain.focus.nearest($0.lo,$0.hi),$0) }.sorted { $0.0.squared < $1.0.squared }
        var count = 0, detail = 118_000
        var seen = Set<[SceneryPoint]>()
        for (nearest,building) in buildings {
            guard !Task.isCancelled else { return nil }
            if mesh.vertices.count >= (track.isRoaming ? shadowStart+230_000 : 505_000) { break }
            guard let exterior = building.paths.first, seen.insert(exterior).inserted else { continue }
            if extrude(building,near:sqrt(nearest.squared),rider:nearest.view,on:terrain,detail:&detail,into:&mesh,photos:photos) {
                count += 1
                occupied.addObstacle(building)
            }
        }
        guard !Task.isCancelled else { return nil }
        street.occupied = occupied
        street.furniture(local,distance:distance,into:&mesh)
        street.vegetation(local,surveys:surveys,into:&mesh)
        let label: String
        if enhancements.isEmpty && mapSource != .downloaded {
            label = mapped ? (tiles.isEmpty ? "Map only" : "Map + terrain") : "Terrain only"
        } else {
            let style = photos.isEmpty ? MapStyle.normal.title : photos.count == enhancements.count ? MapStyle.high.title : "Game · Mixed"
            label = mapSource.rawValue + " · " + style
        }
        return RealScenerySnapshot(trackID:track.id,revision:revision,context:mesh,shadowStart:shadowStart,
                                   mapRoads:roads,areaLabel:place,description:label+(partial ? " · partial" : ""),
                                   partial:partial,buildingCount:count,roamSurface:track.isRoaming ? occupied : nil)
    }

    struct Marking {
        let a, b, c, d: V3
        let way: Way
        let id: Int
        let mark: Bool
    }

    struct Way {
        private(set) var width: Double
        let cycleway, gravel, paved: Bool
        var water = false
        var path = false
        var bridge = false
        var arterial = false

        init?(_ item: RealMapFeature) {
            cycleway = item.category == "cycleway" || item.tags["subclass"] == "cycleway"
            paved = item.tags["surface"] == "paved"
            gravel = item.tags["surface"] == "unpaved"
            bridge = item.tags["brunnel"] == "bridge"
            if item.layer == "waterway" {
                water = true
                width = item.category == "river" ? 8 : 2.4
                return
            }
            switch item.category {
            case "motorway","trunk": width = 10.4; arterial = true
            case "primary","secondary": width = 8; arterial = true
            case "tertiary","busway": width = 7; arterial = true
            case "minor","unclassified","residential","living_street": width = 5.7
            case "service","track": width = 3.6
            case "path","footway","cycleway","pedestrian": width = 2.25; path = true
            default: return nil
            }
            if let value = item.tags["atlasWidth"], let meters = Double(value), (0.7...25).contains(meters) {
                width = meters
            }
        }

        func draw(_ line: [SceneryPoint],id: Int,on land: RealSceneryTerrain,into mesh: inout WorldMesh,limit: Int,
                  surface: inout RoamSurface?, markings: inout [Marking], street: inout RealSceneryDetails) {
            let roam = land.track.isRoaming
            let asphalt: UInt32 = roam ? (arterial ? 0x5c6572 : 0x6a727b) : (arterial ? 0x707681 : 0x81858a)
            let paving: UInt32 = cycleway ? 0xb66553 : paved ? 0xbab9af : 0xd8c6a9
            let paint: UInt32 = water ? 0x0828a1c3 : gravel ? 0xbca17a : path ? paving : asphalt
            let height = water ? 0.055 : bridge ? 0.23 : path ? 0.085 : arterial ? 0.15 : 0.12
            var previous: SceneryPoint?
            var traveled = 0.0
            for i in 1..<line.count {
                if mesh.vertices.count >= limit { return }
                let a = line[i-1], delta = line[i]-a
                let span = length(delta)
                guard span > 0.1 else { continue }
                let across = SceneryPoint(-delta.y,delta.x)/span
                let left = previous ?? across
                var right = across
                if i+1 < line.count {
                    let v = line[i+1]-line[i]
                    if length_squared(v) > 0.01 {
                        let after = SceneryPoint(-v.y,v.x)/length(v)
                        let gain = 1+dot(after,across)
                        if gain > 0.4 { right = (after+across)/gain }
                    }
                }
                previous = right
                let steps = min(512,max(1,Int(ceil(span/(roam ? 3.8 : 5)))))
                let half = width*0.5
                func edge(_ k: Int) -> (SceneryPoint,SceneryPoint) {
                    let t = Double(k)/Double(steps)
                    let p = a+delta*t
                    let side = (left+(right-left)*t)*half
                    return (p-side,p+side)
                }
                var e = edge(0)
                for k in 1...steps {
                    let next = edge(k)
                    let step = span/Double(steps)
                    defer { e = next; traveled += step }
                    guard length_squared(next.0-land.center)<510*510 else { continue }
                    let a = land.point(e.0,height), b = land.point(e.1,height)
                    let c = land.point(next.1,height), d = land.point(next.0,height)
                    mesh.quad(a,b,c,d,paint)
                    if roam {
                        surface?.addDeck(e,next,heights:SIMD4(Double(a.y),Double(b.y),Double(c.y),Double(d.y)),
                                         water:water,bridge:bridge)
                    }
                    let range = land.focus.squared(next.0)
                    // Keep vegetation clear of mapped rivers as well as streets.
                    if range < 265*265 {
                        let start = (e.0+e.1)*0.5, end = (next.0+next.1)*0.5
                        let lamp = arterial && (traveled+22).truncatingRemainder(dividingBy:42)+step >= 42
                        street.record(start,end,way:self,wayID:id,lamp:lamp)
                        if !water && range < 185*185 {
                            let mark = (traveled+step*0.5).truncatingRemainder(dividingBy:11) < 4
                            markings.append(Marking(a:a,b:b,c:c,d:d,way:self,id:id,mark:mark))
                        }
                    }
                }
            }
        }

        /// Details follow the real way edges. Keep this budget separate from
        /// the paving budget so a dense junction never loses a nearby street.
        func trim(_ span: Marking,street: RealSceneryDetails,into mesh: inout WorldMesh) {
            let (a,b,c,d) = (span.a,span.b,span.c,span.d)
            let land = street.land
            let side = b-a, end = c-d
            func stripe(_ lo: Float,_ hi: Float,_ color: UInt32,_ extent: ClosedRange<Float> = 0...1) {
                let lift = up * 0.016
                let l = a+side*lo+lift, r = a+side*hi+lift
                let dl = d+end*lo+lift-l, dr = d+end*hi+lift-r
                let start = extent.lowerBound, finish = extent.upperBound
                mesh.quad(l+dl*start,r+dr*start,r+dr*finish,l+dl*finish,color)
            }
            let edge: UInt32 = cycleway ? 0xf0d0a5 : path ? 0xb19e85 : 0xa39e92
            let band: Float = path ? 0.045 : 0.035
            let drop = up * 0.30
            for left in [true,false] {
                let from = left ? a : b, to = left ? d : c
                for interval in street.exposed(from,to,ignoring:span.id) {
                    if left {
                        stripe(0,band,edge,interval)
                        if arterial { stripe(0.047,0.062,0xfff7dd,interval) }
                    } else {
                        stripe(1-band,1,edge,interval)
                        if arterial { stripe(0.938,0.953,0xfff7dd,interval) }
                    }
                    let p = from+(to-from)*interval.lowerBound
                    let q = from+(to-from)*interval.upperBound
                    mesh.quad(p-drop,p,q,q-drop,0x646363,left ? -side : side)
                }
            }
            if arterial && span.mark { stripe(0.49,0.51,0xfff7dd) }
            if cycleway && span.mark { stripe(0.48,0.52,0xffedc4) }
            if bridge {
                for (p,q) in [(a,d),(b,c)] {
                    if !land.track.isRoaming && land.road.nearest(.init(Double(p.x),-Double(p.z))).distance < 5 { continue }
                    RealSceneryDetails.railing(p,q,into:&mesh)
                }
            }
        }
    }

    /// Even/odd trapezoid decomposition handles concave footprints and
    /// courtyards. Never cap a courtyard with a triangle fan.
    static func roof(_ rings: [[SceneryPoint]],y: Float,tint: UInt32,into mesh: inout WorldMesh) {
        roofCells(rings) { a,b,c,d in
            func point(_ p: SceneryPoint) -> V3 { V3(Float(p.x),y,-Float(p.y)) }
            mesh.quad(point(a),point(b),point(c),point(d),tint)
        }
    }

    static func roofCells(_ rings: [[SceneryPoint]],
                          _ draw: (SceneryPoint,SceneryPoint,SceneryPoint,SceneryPoint) -> Void) {
        let heights = Set(rings.flatMap { $0.map(\.y) }).sorted()
        guard heights.count >= 2 else { return }
        var scan = [[SceneryPoint]](repeating:[],count:heights.count-1)
        let index = Dictionary(uniqueKeysWithValues:heights.enumerated().map { ($0.element,$0.offset) })
        for line in rings {
            for k in line.indices {
                let a = line[k], b = line[(k+1)%line.count]
                guard let i = index[a.y], let j = index[b.y], i != j else { continue }
                let dx = (b.x-a.x)/(b.y-a.y)
                for r in min(i,j)..<max(i,j) {
                    let x = a.x+(heights[r]-a.y)*dx, end = a.x+(heights[r+1]-a.y)*dx
                    scan[r].append(SceneryPoint(x,end))
                }
            }
        }
        for r in scan.indices {
            let row = scan[r].sorted { $0.x+$0.y < $1.x+$1.y }
            let y = heights[r], end = heights[r+1]
            for i in stride(from:1,to:row.count,by:2) {
                let l = row[i-1], h = row[i]
                draw(SceneryPoint(l.x,y),SceneryPoint(h.x,y),SceneryPoint(h.y,end),SceneryPoint(l.y,end))
            }
        }
    }
}

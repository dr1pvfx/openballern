import Foundation
import simd

/// Constructed on the scenery actor. The first draw contains relief and
/// connected ways. Only the remaining buildings and trees cast shadows.
enum RealSceneryMesh {
    static func build(track: RealTrack, distance: Double, features: [RealMapFeature],
                      tiles: [RealTileID:RealHeightTile], mapped: Bool, partial: Bool,
                      revision: Int, roam: RoamPose? = nil, coverage: Set<RealTileID>? = nil) -> RealScenerySnapshot? {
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
        let terrain = RealSceneryTerrain(track:track,distance:distance,at:center,tiles:tiles,areas:local)
        var surface = track.isRoaming ? RoamSurface(land:terrain,coverage:coverage) : nil
        if track.isRoaming {
            for shape in local where shape.layer == "water" && shape.kind == 3 { surface?.addObstacle(shape) }
        }
        var mesh = WorldMesh()
        mesh.vertices.reserveCapacity(470_000)
        terrain.draw(&mesh)

        // Prioritise nearby streets above footpaths, then fill in paths while
        // there is room. Trim detail in dense cities, never the rider's GPX.
        func range(_ item: RealMapFeature) -> Double {
            length_squared(simd_clamp(rider,item.lo,item.hi)-rider)
        }
        let streets = local.filter { $0.kind == 2 && ($0.layer == "transportation" || $0.layer == "waterway") }
            .compactMap { item -> (Double,RealMapFeature,Way)? in
                guard let way = Way(item) else { return nil }
                return (range(item)+(way.path ? (track.isRoaming ? 1_600 : 110_000) : 0),item,way)
            }.sorted { $0.0 < $1.0 }
        var roads = [[SceneryPoint]]()
        let pavingLimit = mesh.vertices.count + (track.isRoaming ? 142_000 : 95_000)
        var markings = WorldMesh()
        for (_,item,way) in streets {
            guard !Task.isCancelled else { return nil }
            for line in item.paths where line.count > 1 {
                if !way.water && roads.count < 300 && (!track.isRoaming || mesh.vertices.count < pavingLimit) {
                    roads.append(line)
                }
                if mesh.vertices.count < pavingLimit {
                    way.draw(line,on:terrain,into:&mesh,limit:pavingLimit,surface:&surface,markings:&markings)
                }
            }
        }
        if track.isRoaming {
            guard surface?.hasRoads == true, surface?.contains(rider) == true else { return nil }
            mesh.vertices.append(contentsOf:markings.vertices)
        }
        let shadowStart = mesh.vertices.count
        let buildings = local.filter { $0.layer == "building" && $0.kind == 3 }
            .map { (range($0),$0) }.sorted { $0.0 < $1.0 }
        var count = 0, detail = 90_000
        var seen = Set<[SceneryPoint]>()
        for (d,building) in buildings {
            guard !Task.isCancelled else { return nil }
            if mesh.vertices.count >= (track.isRoaming ? shadowStart+205_000 : 477_000) { break }
            guard let exterior = building.paths.first, seen.insert(exterior).inserted else { continue }
            if extrude(building,near:sqrt(d),on:terrain,detail:&detail,into:&mesh) {
                count += 1
                surface?.addObstacle(building)
            }
        }
        guard !Task.isCancelled else { return nil }
        vegetation(local,on:terrain,rider:rider,surface:surface,into:&mesh)
        let label = mapped ? (tiles.isEmpty ? "Map only" : "Map + terrain") : "Terrain only"
        return RealScenerySnapshot(trackID:track.id,revision:revision,context:mesh,shadowStart:shadowStart,
                                   mapRoads:roads,areaLabel:place,description:label+(partial ? " · partial" : ""),
                                   partial:partial,buildingCount:count,roamSurface:surface)
    }

    private struct Way {
        let width: Double
        var water = false
        var path = false
        var bridge = false
        var arterial = false

        init?(_ item: RealMapFeature) {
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
        }

        func draw(_ line: [SceneryPoint],on land: RealSceneryTerrain,into mesh: inout WorldMesh,limit: Int,
                  surface: inout RoamSurface?, markings: inout WorldMesh) {
            let roam = land.track.isRoaming
            let asphalt: UInt32 = roam ? (arterial ? 0x5c6572 : 0x6a727b) : (arterial ? 0x707681 : 0x81858a)
            let paint: UInt32 = water ? 0x28a1c3 : path ? 0xd8c6a9 : asphalt
            let height = water ? 0.055 : bridge ? 0.23 : path ? 0.085 : arterial ? 0.15 : 0.12
            var previous: SceneryPoint?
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
                    defer { e = next }
                    guard length_squared(next.0-land.center)<510*510 else { continue }
                    let a = land.point(e.0,height), b = land.point(e.1,height)
                    let c = land.point(next.1,height), d = land.point(next.0,height)
                    mesh.quad(a,b,c,d,paint)
                    if roam {
                        surface?.addDeck(e,next,heights:SIMD4(Double(a.y),Double(b.y),Double(c.y),Double(d.y)),
                                         water:water,bridge:bridge)
                        if !water, markings.vertices.count < 64_000, length_squared(next.0-land.center) < 220*220 {
                            trim(a,b,c,d,mark:k.isMultiple(of:3),into:&markings)
                        }
                    } else if arterial && length_squared(next.0-land.center) < 280*280 {
                        for fraction in [0.025,0.96] {
                            let s = e.1-e.0, t = next.1-next.0
                            let h = height+0.026
                            mesh.quad(land.point(e.0+s*fraction,h),land.point(e.0+s*(fraction+0.016),h),
                                      land.point(next.0+t*(fraction+0.016),h),land.point(next.0+t*fraction,h),0xf3ebd3)
                        }
                    }
                }
            }
        }

        /// Details follow the real way edges. Keep this budget separate from
        /// the paving budget so a dense junction never loses a nearby street.
        private func trim(_ a: V3,_ b: V3,_ c: V3,_ d: V3,mark: Bool,into mesh: inout WorldMesh) {
            let side = b-a, end = c-d
            func stripe(_ lo: Float,_ hi: Float,_ color: UInt32) {
                let lift = up * 0.016
                mesh.quad(a+side*lo+lift,a+side*hi+lift,d+end*hi+lift,d+end*lo+lift,color)
            }
            let edge: UInt32 = path ? 0xb69b77 : 0xa39e92
            let band: Float = path ? 0.07 : 0.035
            stripe(0,band,edge)
            stripe(1-band,1,edge)
            let drop = up * 0.30
            mesh.quad(a-drop,a,d,d-drop,0x646363,-side)
            mesh.quad(b-drop,b,c,c-drop,0x646363,side)
            if arterial {
                stripe(0.047,0.062,0xfff7dd)
                stripe(0.938,0.953,0xfff7dd)
                if mark { stripe(0.49,0.51,0xfff7dd) }
            }
            if bridge {
                for (p,q) in [(a,d),(b,c)] where length_squared(q-p) > 0.001 {
                    mesh.tube(p,p+up*0.82,0.044,0x677782,n:4)
                    mesh.tube(p+up*0.82,q+up*0.82,0.052,0xb7c9c8,n:4)
                }
            }
        }
    }

    private static let walls: [UInt32] = [0xffe6be,0xe7d3b9,0xc57759,0xeca579,0xc9d2cd,0xb6ccd0,0xf6d8b5,0xf5ebd5]

    /// Use the vector tile's render height (including its published default
    /// when untagged). Façade colours, window spacing and trim are stylised.
    private static func extrude(_ shape: RealMapFeature,near distance: Double,on land: RealSceneryTerrain,
                                detail: inout Int,into mesh: inout WorldMesh) -> Bool {
        let size = shape.hi-shape.lo
        let count = shape.paths.reduce(0) { $0+$1.count }
        guard min(size.x,size.y)>0.55, count >= 3, count <= 720 else { return false }
        let height = Double(shape.tags["render_height"] ?? "") ?? 3
        let lower = Double(shape.tags["render_min_height"] ?? "") ?? 0
        guard height.isFinite,lower.isFinite,height>max(0,lower),height<=1_000 else { return false }
        let midpoint = (shape.lo+shape.hi)*0.5
        let base = land.ground(midpoint)
        // Keep the GPX passable through GPS errors, arcades and underpasses.
        // No made-up replacement building is placed beside the road.
        if lower < 4 && !land.track.isRoaming {
            if land.road.nearest(midpoint).distance < 3.9 { return false }
            for line in shape.paths {
                for i in line.indices {
                    let a = line[i], step = line[(i+1)%line.count]-a
                    let n = min(96,max(1,Int(ceil(length(step)/6))))
                    for k in 0..<n {
                        let p = a+step*(Double(k)/Double(n))
                        if land.road.nearest(p).distance < 4 { return false }
                    }
                }
            }
        }
        let seed = Int(abs((shape.lo.x*31+shape.lo.y*23).rounded()))
        var color = walls[seed % walls.count]
        if let value = shape.tags["colour"], value.count == 7, value.hasPrefix("#"),
           let tint = UInt32(value.dropFirst(),radix:16) { color = tint }
        let top = Float(base+height), floor = Float(base+max(lower,0))
        let cap: UInt32 = height > 14 ? 0x778698 : seed.isMultiple(of:3) ? 0xa65745 : 0x637386
        for ring in shape.paths {
            for i in ring.indices {
                let a = ring[i], b = ring[(i+1)%ring.count]
                let p = V3(Float(a.x),top,-Float(a.y)), q = V3(Float(b.x),top,-Float(b.y))
                let span = length(q-p)
                guard span > 0.09 else { continue }
                let out = cross(up,(q-p)/span)
                var lowL = p, lowR = q
                lowL.y = lower > 0 ? floor : Float(land.ground(a))-0.52
                lowR.y = lower > 0 ? floor : Float(land.ground(b))-0.52
                let detailed = distance <= 155 && detail >= 24 && span >= 1.7 && top-floor >= 2.65
                // The high byte selects a shader material. Far walls get
                // inexpensive window bands instead of individual geometry.
                mesh.quad(lowL,lowR,q,p,detailed ? color : color | 0x04000000,out)
                if !detailed { continue }
                let start = mesh.vertices.count
                facade(a:p,b:q,span:span,out:out,floor:floor,close:distance<70,cap:cap,
                       budget:start+detail,into:&mesh)
                detail -= mesh.vertices.count-start
            }
        }
        roof(shape.paths,y:top,tint:cap,into:&mesh)
        return true
    }

    private static func facade(a: V3,b: V3,span: Float,out: V3,floor: Float,close: Bool,
                               cap: UInt32,budget: Int,into mesh: inout WorldMesh) {
        let tangent = (b-a)/span, height = a.y-floor
        func panel(_ left: Float,_ right: Float,_ bottom: Float,_ high: Float,_ tint: UInt32,_ inset: Float) {
            let offset = a+out*inset
            let p = offset+tangent*left+up*(bottom-height)
            let q = offset+tangent*right+up*(bottom-height)
            let dy = up*(high-bottom)
            mesh.quad(p,q,q+dy,p+dy,tint,out)
        }
        panel(0,span,height-0.31,height,cap,0.065)
        panel(0,span,0,0.45,0x898588,0.065)
        let floors = min(70,max(1,Int((height/3.35).rounded())))
        let rows = min(42,max(1,Int(span/3)))
        let story = height/Float(floors)
        let pitch = span/Float(rows)
        for i in 0..<floors {
            let sill = Float(i)*story+0.27*story
            for k in 0..<rows {
                guard mesh.vertices.count+18<=budget else { return }
                let x = pitch*(Float(k)+0.21), end = x+pitch*0.58
                let upper = sill+story*0.48
                let door = i == 0 && k == rows/2 && span > 7
                let lit: UInt32 = ((i*11 + k*7 + Int(abs(a.x+a.z))) % 13) < 6 ? 0x02000000 : 0
                panel(x,end,door ? 0 : sill,upper,0x374f68 | lit,0.072)
                if close {
                    panel(x+0.10,end-0.10,sill+story*0.18,upper-0.11,0x77abc4 | lit,0.092)
                    if !door { panel(x-0.09,end+0.09,sill-0.13,sill,0xf8eacf,0.115) }
                }
            }
        }
    }

    /// Even/odd trapezoid decomposition handles concave footprints and
    /// courtyards. Never cap a courtyard with a triangle fan.
    static func roof(_ rings: [[SceneryPoint]],y: Float,tint: UInt32,into mesh: inout WorldMesh) {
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
            let z = -Float(heights[r]), end = -Float(heights[r+1])
            for i in stride(from:1,to:row.count,by:2) {
                let l = row[i-1], h = row[i]
                mesh.quad(V3(Float(l.x),y,z),V3(Float(h.x),y,z),V3(Float(h.y),y,end),V3(Float(l.y),y,end),tint)
            }
        }
    }

    private static func vegetation(_ local: [RealMapFeature],on land: RealSceneryTerrain,
                                   rider: SceneryPoint,surface: RoamSurface?,into mesh: inout WorldMesh) {
        var trees = local.filter { $0.layer == "poi" && $0.kind == 1 }.map(\.lo)
        // Tree groups represent mapped forest cover. Cell IDs are stable
        // while riding. Bare land and unmapped areas stay bare.
        for j in stride(from:0,to:RealSceneryTerrain.cells,by:2) {
            for i in stride(from:0,to:RealSceneryTerrain.cells,by:2) {
                let cell = land.origin+SceneryPoint(Double(i)+0.5,Double(j)+0.5)*RealSceneryTerrain.step
                let base = SceneryPoint(floor(cell.x/13)*13,floor(cell.y/13)*13)
                var rng = LandscapeRandom(Int(base.x)*47+Int(base.y)*31)
                let p = base+SceneryPoint(Double(rng.between(2,11)),Double(rng.between(2,11)))
                if land.material(p) == .woodland { trees.append(p) }
            }
        }
        let limit = mesh.vertices.count+64_000
        for p in trees.sorted(by:{ length_squared($0-rider) < length_squared($1-rider) }) {
            if mesh.vertices.count >= limit { break }
            guard land.road.nearest(p).distance>6, surface?.nearestRoad(to:p,within:5.5) == nil else { continue }
            var rng = LandscapeRandom(Int(p.x)*37+Int(p.y)*47)
            let h = rng.between(6,15)
            let base = land.point(p,-0.23)
            let tint = rng.pick([0x51984c,0x257b54,0x659f3d,0x408954])
            mesh.tube(base,base+up*(h*0.62),0.24,0x785442,n:5)
            mesh.ball(base+up*(h*0.68),V3(0.35,0.42,0.35)*h,tint,n:6,rings:3)
        }
    }
}

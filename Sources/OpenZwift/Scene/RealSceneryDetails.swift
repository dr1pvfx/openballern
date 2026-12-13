import Foundation
import simd

/// Street-level detail is generated on the scenery actor. The index covers
/// only nearby, drawn ways, including paths the GPX route does not follow.
struct RealSceneryDetails {
    let rider: SceneryPoint
    let land: RealSceneryTerrain
    var occupied: RoamSurface?

    private struct Edge {
        let start, line: SceneryPoint
        let radius: Double
        let bridge: Bool
        let wayID: Int

        func clearance(_ p: SceneryPoint) -> Double {
            let t = min(1,max(0,dot(p-start,line)/max(1e-8,length_squared(line))))
            return length(p-start-line*t)-radius
        }
    }

    private var bins = [SIMD2<Int>:[Edge]]()
    private var lamps = [(SceneryPoint,SceneryPoint)]()

    init(rider: SceneryPoint,land: RealSceneryTerrain) {
        self.rider = rider
        self.land = land
    }

    private func key(_ p: SceneryPoint) -> SIMD2<Int> {
        SIMD2(Int(floor(p.x/16)),Int(floor(p.y/16)))
    }

    mutating func record(_ a: SceneryPoint,_ b: SceneryPoint,way: RealSceneryMesh.Way,wayID: Int,lamp: Bool) {
        guard length_squared(b-a) < 64*64 else { return }
        let edge = Edge(start:a,line:b-a,radius:way.width/2,bridge:way.bridge,wayID:wayID)
        let lo = key(simd_min(a,b)-10), hi = key(simd_max(a,b)+10)
        for j in lo.y...hi.y {
            for i in lo.x...hi.x { bins[SIMD2(i,j),default:[]].append(edge) }
        }
        if lamp && length_squared(edge.line) > 0.01 {
            let side = normalize(SceneryPoint(edge.line.y,-edge.line.x))
            lamps.append((a+side*(edge.radius+0.95),side))
        }
    }

    /// Clip kerbs and paint where another way joins. The registry includes
    /// both sides of each junction before any stripes are drawn. A short
    /// sample run is sufficient on the 3–5 m lengths of individual quads.
    func exposed(_ a: V3,_ b: V3,ignoring wayID: Int) -> [ClosedRange<Float>] {
        let p = SceneryPoint(Double(a.x),-Double(a.z))
        let q = SceneryPoint(Double(b.x),-Double(b.z))
        let mid = (p+q)*0.5
        let half = length(q-p)*0.5
        guard let edges = bins[key(mid)] else { return [0...1] }
        // Skip paint in pathological knots instead of comparing every
        // segment with thousands of others in the same tiny bin.
        guard edges.count <= 192 else { return [] }
        let others = edges.filter { $0.wayID != wayID && $0.clearance(mid) < half }
        guard !others.isEmpty else { return [0...1] }
        var result = [ClosedRange<Float>]()
        var start: Int?
        for i in 0...8 {
            let point = p+(q-p)*((Double(i)+0.5)/8)
            if i == 8 || others.contains(where:{ $0.clearance(point) < -0.02 }) {
                if let first = start { result.append(Float(first)/8...Float(i)/8) }
                start = nil
            } else if start == nil { start = i }
        }
        return result
    }

    private func clear(_ p: SceneryPoint,_ margin: Double) -> Bool {
        guard land.material(p) != .water, occupied?.insideBuilding(p) != true else { return false }
        if !land.track.isRoaming && land.road.nearest(p).distance < 4.65+margin { return false }
        return bins[key(p)]?.contains { $0.clearance(p) < margin } != true
    }

    private func vector(_ xy: SceneryPoint) -> V3 { V3(Float(xy.x),0,-Float(xy.y)) }

    static func railing(_ a: V3,_ b: V3,into m: inout WorldMesh) {
        guard length_squared(b-a) > 0.001 else { return }
        let across = normalize(cross(up,b-a))
        let lip = across*0.075
        m.quad(a-lip,a+lip,b+lip,b-lip,0xcdc6b5)
        // Inset end posts also support the last span at a junction.
        for p in [a+(b-a)*0.12,b-(b-a)*0.12] {
            m.tube(p,p+up*0.94,0.057,0x354c56,n:4)
        }
        m.quad(a+up*0.31,b+up*0.31,b+up*0.39,a+up*0.39,0x496773,across)
        m.tube(a+up*0.94,b+up*0.94,0.067,0x7f9a99,n:4)
    }

    /// Keep a waterside trim aligned to the actual polygon, even on a
    /// diagonal bank. A seam between two wet tiles is not a shoreline.
    func edges(_ items: [RealMapFeature],into m: inout WorldMesh) {
        // A marina can have hundreds of pontoons. Prioritise continuous
        // shorelines before spending the remaining budget on nearby piers.
        let limit = m.vertices.count+28_000
        let visible = items.compactMap { item -> (Double,RealMapFeature)? in
            let bank = item.layer == "water" && item.kind == 3
            let rails = item.category == "rail" || ["tram","light_rail"].contains(item.tags["subclass"] ?? "")
            let pier = item.category == "pier"
            guard bank || (item.layer == "transportation" && item.kind == 2 && (rails || pier)) else { return nil }
            let d = length_squared(simd_clamp(rider,item.lo,item.hi)-rider)
            return (d+(bank ? 0 : 225*225),item)
        }.sorted { $0.0 < $1.0 }
        for (_,item) in visible {
            let bank = item.layer == "water", pier = item.category == "pier"
            for line in item.paths where line.count > 1 {
                for i in 0..<(bank ? line.count : line.count-1) {
                    let p = line[i], q = line[(i+1)%line.count]
                    guard length_squared(simd_clamp(rider,simd_min(p,q),simd_max(p,q))-rider) < 225*225 else { continue }
                    let span = length(q-p)
                    guard span > 0.1 else { continue }
                    let side = SceneryPoint(p.y-q.y,q.x-p.x)/span
                    let spacing = bank ? 2.8 : pier ? 4.8 : 2.4
                    let steps = min(512,max(1,Int(ceil(span/spacing))))
                    let step = (q-p)/Double(steps)
                    for k in 0..<steps {
                        if m.vertices.count >= limit { return }
                        let a = p+step*Double(k), b = a+step, mid = (a+b)*0.5
                        guard length_squared(mid-rider) < 225*225 else { continue }
                        func strip(_ lo: Double,_ hi: Double,_ height: Double,_ color: UInt32) {
                            m.quad(land.point(a+side*lo,height),land.point(a+side*hi,height),
                                   land.point(b+side*hi,height),land.point(b+side*lo,height),color)
                        }
                        if bank {
                            guard land.material(mid-side*1.1) == .water, land.material(mid+side*1.1) != .water else { continue }
                            strip(-0.78,0,0.045,0x085bd0c9)
                            strip(0,0.69,0.045,0xb6ab87)
                        } else if pier {
                            strip(-0.95,0.95,0.15,0x997857)
                            guard length_squared(mid-rider) < 110*110 else { continue }
                            for s: Double in [-1,1] {
                                let post = land.point(a+side*(s*0.91))
                                m.tube(post,post+up*0.68,0.10,0x644d42,n:5)
                            }
                        } else {
                            strip(-1.48,1.48,0.04,0x767370)
                            let end = a+step*0.14
                            m.quad(land.point(a-side*1.2,0.07),land.point(a+side*1.2,0.07),
                                   land.point(end+side*1.2,0.07),land.point(end-side*1.2,0.07),0x554841)
                            strip(-0.79,-0.67,0.10,0xc0caca)
                            strip(0.67,0.79,0.10,0xc0caca)
                        }
                    }
                }
            }
        }
    }

    func furniture(_ local: [RealMapFeature],distance: Double,into m: inout WorldMesh) {
        let limit = m.vertices.count+45_000
        // The GPX strip is wider than many OSM footbridges. Carry the
        // railing to its outside edge only over a mapped bridge.
        if !land.track.isRoaming {
            let lo = max(0,Int(distance/3)-45), hi = min(Int(land.track.length/3),Int(distance/3)+75)
            for i in lo..<max(lo,hi) {
                let p = land.track.roadXY(at:Double(i)*3+1.5)
                guard bins[key(p)]?.contains(where:{ $0.bridge && $0.clearance(p) < 1 }) == true else { continue }
                let a = land.track.sample(Float(i*3)), b = land.track.sample(Float((i+1)*3))
                for s: Float in [-4.02,4.02] { Self.railing(a.point(s),b.point(s),into:&m) }
            }
        }
        signs(local,into:&m)
        var used = [SceneryPoint]()
        for (p,side) in lamps.sorted(by:{ length_squared($0.0-rider) < length_squared($1.0-rider) }) {
            if used.count >= 38 || m.vertices.count >= limit { break }
            guard clear(p,0.25), !used.contains(where:{ length_squared($0-p)<16*16 }) else { continue }
            used.append(p)
            let pole = land.point(p), top = pole+up*6.45, arm = top-vector(side)*1.45+up*0.54
            m.tube(pole,top,0.079,0x52636c,n:5)
            m.tube(pole,pole+up*0.75,0.135,0x40525d,n:5)
            m.tube(top,arm,0.068,0x65727c,n:5)
            m.box(arm,V3(0.88,0.12,0.41),0x40525d,right:vector(side))
            m.box(arm-up*0.08,V3(0.75,0.05,0.32),0xffedbd,right:vector(side))
        }
        for item in local where item.layer == "poi" && item.kind == 1 {
            if m.vertices.count >= limit { break }
            let p = item.lo
            guard length_squared(p-rider) < 96*96, clear(p,0.16) else { continue }
            let origin = land.point(p)
            let nearest = bins[key(p)]?.min { $0.clearance(p)<$1.clearance(p) }
            let x = nearest.map { length_squared($0.line) > 0.001 ? normalize(vector($0.line)) : east } ?? east
            let z = cross(x,up)
            func box(_ across: Float,_ y: Float,_ depth: Float,_ size: V3,_ color: UInt32) {
                let level = origin+up*y
                let center = level+x*across+z*depth
                m.box(center,size,color,right:x)
            }
            switch item.tags["subclass"] ?? item.category {
            case "bollard":
                m.tube(origin,origin+up*0.84,0.09,0xb03d36,n:6,caps:true)
                for h: Float in [0.31,0.63] {
                    m.tube(origin+up*h,origin+up*(h+0.12),0.093,0xeee9de,n:6)
                }
            case "bench":
                box(0,0.50,0,V3(1.7,0.09,0.57),0x996043)
                box(0,0.82,0.26,V3(1.7,0.31,0.09),0xb87949)
                for s: Float in [-0.62,0.62] { box(s,0.23,0,V3(0.12,0.46,0.40),0x334a4c) }
            case "bicycle_parking":
                for s: Float in [-0.55,0,0.55] {
                    let left = origin+x*s-z*0.44, right = origin+x*s+z*0.44
                    m.tube(left,left+up*0.76,0.043,0x4d6373,n:4)
                    m.tube(right,right+up*0.76,0.043,0x4d6373,n:4)
                    m.tube(left+up*0.76,right+up*0.76,0.043,0x77919a,n:4)
                }
            case "waste_basket","post_box":
                let post = item.category == "post" || item.category == "post_box"
                box(0,0.47,0,V3(0.47,0.94,0.45),post ? 0xf2bc42 : 0x3e675e)
                box(0,0.83,0,V3(0.48,0.12,0.46),0x21343a)
            case "subway_entrance","bus_stop":
                let bus = (item.tags["subclass"] ?? item.category) == "bus_stop"
                m.tube(origin,origin+up*2.7,0.07,0x637687,n:5)
                box(0,2.7,0,V3(0.7,0.68,0.13),bus ? 0xf4cb40 : 0x285fa5)
                box(0,1.54,0,V3(0.46,0.70,0.16),0xf0f0d7)
                for s: Float in [-0.16,0.16] { box(s,2.7,0,V3(0.09,0.42,0.15),bus ? 0x246442 : 0xffffff) }
                box(0,bus ? 2.7 : 2.51,0,V3(0.36,0.09,0.15),bus ? 0x246442 : 0xffffff)
            default: break
            }
        }
    }

    private func signs(_ items: [RealMapFeature],into m: inout WorldMesh) {
        var seen = Set<String>(), posts = [SceneryPoint]()
        var candidates = [(Double,SceneryPoint,SceneryPoint,String)]()
        for item in items where item.layer == "transportation_name" {
            guard let name = item.tags["name"], (2...24).contains(name.count),
                  name.rangeOfCharacter(from:.controlCharacters) == nil,
                  let way = RealSceneryMesh.Way(item), !way.path || way.cycleway else { continue }
            for line in item.paths where line.count >= 2 {
                var station = 8.0
                for i in 1..<line.count {
                    let delta = line[i]-line[i-1], span = length(delta)
                    guard span > 0.1 else { continue }
                    let d = delta/span, side = SceneryPoint(d.y,-d.x)
                    // Bound work by the visible span even on an unusually
                    // long or malformed geometry crossing the tile.
                    let along = dot(rider-line[i-1],d)
                    let first = station + max(0,ceil((along-120-station)/96))*96
                    for t in stride(from:first,to:min(span,along+120),by:96.0) {
                        let p = line[i-1]+d*t
                        for sign: Double in [1,-1] {
                            let width = max(way.width/2+1.05,land.track.isRoaming ? 0 : 5.4)
                            let origin = p+side*(sign*width)
                            let dist = length_squared(origin-rider)
                            if dist < 110*110 && clear(origin,0.32) {
                                candidates.append((dist,origin,d*sign,name))
                                break
                            }
                        }
                    }
                    station = (station-span).truncatingRemainder(dividingBy:96)
                    if station < 0 { station += 96 }
                }
            }
        }
        let limit = m.vertices.count+18_000
        for (_,p,d,name) in candidates.sorted(by:{ $0.0 < $1.0 }) {
            guard !posts.contains(where:{ length_squared($0-p)<18*18 }), seen.insert(name).inserted else { continue }
            let decal = KitDecal.text(name)
            guard decal.pixels.contains(true) else { continue }
            let width = min(3.35,max(1.4,Float(decal.width)*0.29/Float(decal.height)+0.21))
            let base = land.point(p), top = base+up*2.63, right = vector(SceneryPoint(d.y,-d.x))
            m.tube(base,top,0.054,0x78838a,n:5)
            m.box(top,V3(width,0.45,0.085),0xe5ece6,right:right)
            m.box(top,V3(width-0.045,0.405,0.092),0x194677,right:right)
            for s: Float in [-1,1] {
                let front = vector(d)*s
                let center = top+front*0.062
                decal.draw(&m,color:0xfffaeb,maxWidth:width-0.18,maxHeight:0.29,normal:front) { x,y in
                    center+right*(x * -s)+up*y
                }
            }
            posts.append(p)
            if posts.count >= 4 || m.vertices.count >= limit { break }
        }
    }

    /// Populate mapped green space, keeping the seed and lattice fixed as
    /// tiles recenter. Ground cover is stylised. Only a tree POI supplies
    /// an individual tree position, and bare terrain stays bare.
    func vegetation(_ items: [RealMapFeature],into m: inout WorldMesh) {
        var trees = [SceneryPoint](), shrubs = [SceneryPoint]()
        for item in items where item.layer == "poi" && (item.tags["subclass"] ?? item.category) == "tree" {
            trees.append(item.lo)
        }
        let step = RealSceneryTerrain.step
        let cx = Int(floor(rider.x/step)), cy = Int(floor(rider.y/step))
        for y in (cy-43)...(cy+43) {
            for x in (cx-43)...(cx+43) {
                var rng = LandscapeRandom(x*2521+y*8759)
                let offset = SceneryPoint(Double(rng.between(0.1,0.9)),Double(rng.between(0.1,0.9)))
                let p = (SceneryPoint(Double(x),Double(y))+offset)*step
                let d = length_squared(rider-p)
                guard d <= 275*275 else { continue }
                let value = rng.between(0,1)
                switch land.material(p) {
                case .woodland: if value < 0.67 { trees.append(p) }
                case .park,.garden:
                    if value < 0.35 { trees.append(p) }
                    else if d < 145*145 { shrubs.append(p) }
                case .grass:
                    if value < 0.15 { trees.append(p) }
                    else if value < 0.36 && d < 120*120 { shrubs.append(p) }
                case .scrub,.flowers: if d < 145*145 { shrubs.append(p) }
                default: break
                }
            }
        }
        let budget = m.vertices.count+95_000
        for p in trees.sorted(by:{ length_squared($0-rider) < length_squared($1-rider) }) {
            if m.vertices.count >= budget { break }
            let d = length_squared(p-rider)
            guard d < 280*280, clear(p,1.15) else { continue }
            var rng = LandscapeRandom(Int(p.x)*37+Int(p.y)*47)
            let h = rng.between(6.7,14.4), width = rng.between(0.21,0.33)*h
            let base = land.point(p,-0.23)
            let crown = base+up*(h*0.68)
            let tint = rng.pick([0x4a9b50,0x307554,0x69a23b,0x3e9766,0x488b43])
            m.tube(base,base+up*(h*0.62),0.21,0x785442,n:5)
            if d < 115*115 {
                let bough = V3(rng.between(-1,1),0,rng.between(-1,1))*width
                let heart = crown+bough*0.42
                m.tube(base+up*(h*0.32),heart,0.12,0x664737,n:4)
                m.ball(heart,V3(width*0.83,h*0.28,width*0.84),tint,n:7,rings:4)
                m.ball(crown-bough*0.60,V3(width*0.78,h*0.23,width*0.72),tint-0x0d0e08,n:6,rings:3)
                let cap = crown+up*(h*0.17)
                m.ball(cap,V3(width*0.76,h*0.21,width*0.69),tint+0x1e1702,n:6,rings:3)
            } else {
                m.ball(crown,V3(width,h*0.36,width),tint,n:6,rings:3)
            }
        }
        let undergrowth = m.vertices.count+24_000
        for p in shrubs.sorted(by:{ length_squared($0-rider) < length_squared($1-rider) }) {
            if m.vertices.count >= undergrowth { break }
            guard clear(p,0.85) else { continue }
            var rng = LandscapeRandom(Int(p.x)*53+Int(p.y)*71)
            let base = land.point(p), color = rng.pick([0x548944,0x528358,0x76a745,0x498957])
            let h = rng.between(0.42,1.15)
            m.ball(base+up*h*0.18,V3(1.35,h,0.88),color,n:6,rings:3)
            if land.material(p) == .flowers {
                for j in -2...2 {
                    let bloom = base+east*(Float(j)*0.34)+up*(h*1.12)
                    m.ball(bloom,V3(0.25,0.16,0.21),rng.pick([0xfac156,0xfc6f79,0xffddb4]),n:4,rings:2)
                }
            }
        }
    }
}

import Foundation
import simd

private typealias Cover = RealSceneryTerrain.Cover

/// Keep surveyed positions and dimensions distinct from inferred canopy
/// within a mapped area. No changes to the rider's collision surface.
private struct Tree {
    enum Source: Int { case measured, point, survey, row, orchard, cover }
    let p: SceneryPoint
    let source: Source
    let height, radius: Float?
    let needle: Bool?
    let evergreen: Bool

    init(_ p: SceneryPoint, canopy: SurveyDetails.Canopy) {
        self.p = p
        source = .survey
        height = canopy.height
        radius = canopy.diameter*0.5
        needle = nil
        evergreen = false
    }

    init(_ p: SceneryPoint, _ source: Source, _ tags: [String:String] = [:]) {
        self.p = p
        func meters(_ key: String, _ range: ClosedRange<Float>) -> Float? {
            guard var raw = tags[key]?.trimmingCharacters(in:.whitespaces) else { return nil }
            if raw.last == "m" { raw.removeLast() }
            guard let value = Float(raw.trimmingCharacters(in:.whitespaces)), range.contains(value) else { return nil }
            return value
        }
        height = meters("height",1...85)
        radius = meters("diameter_crown",0.5...32).map { $0/2 }
        self.source = source == .point && (height != nil || radius != nil) ? .measured : source
        switch tags["leaf_type"] {
        case "needleleaved": needle = true
        case "broadleaved": needle = false
        default: needle = nil
        }
        evergreen = tags["leaf_cycle"] == "evergreen"
    }

    func draw(on land: RealSceneryTerrain, distanceSquared: Double, into m: inout WorldMesh) {
        var rng = LandscapeRandom(Int(floor(p.x*4))*2531+Int(floor(p.y*4))*8779)
        let orchard = source == .orchard
        let conifer = needle ?? (evergreen || (land.material(p) == .woodland && rng.next() < 0.31))
        let h = height ?? (orchard ? rng.between(3.2,5.1) : rng.between(6.7,14.4))
        let width = radius ?? rng.between(0.21,0.33)*h*(conifer ? 0.74 : orchard ? 1.24 : 1)
        // Full crowns span the length of the upcoming route section.
        // Narrow the bands to keep room for distant silhouettes.
        let compact = !land.track.isRoaming
        let nearRadius: Double = compact ? 35 : 68
        let farRadius: Double = compact ? 95 : 142
        let near = distanceSquared < nearRadius * nearRadius, far = distanceSquared > farRadius * farRadius
        let base = land.point(p)
        let first = m.vertices.count
        defer { m.recordTree(from: first, at: base, height: h, radius: width, fir: conifer) }
        m.tube(base-up*0.19,base+up*(h*0.62),min(0.52,h*0.022),0x785442,n:far ? 4 : 5)
        if conifer {
            // Taper three overlapping tiers to the measured tip. Keep the
            // silhouette and crown diameter when dropping detail at range.
            let tint = rng.pick([0x175e53,0x23614a,0x205d45,0x285e55])
            let tiers = near ? 3 : far ? 1 : 2
            for i in 0..<tiers {
                let t = Float(i)/Float(tiers)
                let w = width*(1-t*0.83)
                let lower = base+up*((0.22+0.57*t)*h)
                let top = base+up*((1-0.57*Float(tiers-i-1)/Float(tiers))*h)
                m.solid(lower,top,tint+UInt32(i)*0x0c1504,
                        [.zero,V3(0,w,w),V3(1,0,0)],n:near ? 7 : 5)
            }
            return
        }
        let tint = evergreen ? UInt32(0x357855) : rng.pick([0x50934c,0x398255,0x72a13d,0x3e9766,0x658b3e])
        let rise: Float = orchard ? 0.29 : rng.between(0.29,0.40)
        let crown = base+up*(h*(1-rise))
        let radii = V3(width,h*rise,width*0.93)
        guard near else {
            m.ball(crown,radii,tint,n:far ? 5 : 6,rings:far ? 2 : 3)
            return
        }
        // Offset the lower boughs, keeping the cap at the measured height.
        let angle = rng.between(0,2 * .pi)
        let bough = V3(cos(angle),0,sin(angle))*(width*0.4)
        let fork = crown-up*(h*0.08)
        m.tube(base+up*(h*0.32),fork+bough,0.012*h,0x664737,n:4)
        m.ball(fork+bough,radii*0.65,tint-0x0d0e08,n:6,rings:3)
        m.ball(fork-bough,radii*0.64,tint,n:6,rings:3)
        m.ball(crown+up*(h*rise*0.29),radii*0.71,tint+0x1e1702,n:7,rings:3)
    }
}

/// A spatial index lets surveyed trees displace procedural greenery without
/// checking the whole stand for every candidate. Buffered tiles can overlap.
private struct TreeIndex {
    private var bins = [SIMD2<Int>:[SceneryPoint]]()

    mutating func insert(_ tree: Tree) -> Bool {
        let p = tree.p
        let x = Int(floor(p.x/4)), y = Int(floor(p.y/4))
        let separation: Double = tree.source.rawValue <= Tree.Source.point.rawValue ? 0.6 : 3.8
        for j in (y-1)...(y+1) {
            for i in (x-1)...(x+1) {
                if bins[SIMD2(i,j)]?.contains(where:{ length_squared($0-p) < separation*separation }) == true {
                    return false
                }
            }
        }
        bins[SIMD2(x,y),default:[]].append(p)
        return true
    }
}

private struct Plant {
    let point: SceneryPoint
    let cover: Cover
    var hedgeDirection: SceneryPoint? = nil

    func draw(on land: RealSceneryTerrain, into m: inout WorldMesh) {
        var rng = LandscapeRandom(Int(floor(point.x*3))*53+Int(floor(point.y*3))*71)
        let base = land.point(point)
        if hedgeDirection != nil || cover == .vineyard {
            let vine = hedgeDirection == nil
            let axis = hedgeDirection ?? SceneryPoint(1,0)
            let half = axis*(vine ? 1.32 : 1.06)
            let h: Float = vine ? 1.04 : rng.between(0.54,0.79)
            let a = land.point(point-half,Double(h)), b = land.point(point+half,Double(h))
            if vine { m.tube(base,base+up*1.65,0.051,0x835d3c,n:4) }
            let rise: Float = vine ? 0.47 : h+0.08, width: Float = vine ? 0.38 : 0.63
            let color: UInt32 = vine ? 0x658734 : rng.pick([0x387041,0x477f3e,0x457a39])
            m.solid(a,b,color,[.zero,V3(0,rise,width),V3(1,rise,width),V3(1,0,0)],n:6,right:up)
        } else if cover == .meadow || cover == .wetland {
            let reed = cover == .wetland
            let color: UInt32 = reed ? 0x879149 : 0xb8c563
            for _ in 0..<4 {
                let offset = V3(rng.between(-0.4,0.4),0,rng.between(-0.4,0.4))
                let foot = base+offset-up*0.03
                let h = reed ? rng.between(0.75,1.66) : rng.between(0.23,0.53)
                m.face(foot-east*0.12,foot+east*0.12,foot+offset*0.6+up*h,color,south)
                m.face(foot-south*0.11,foot+south*0.11,foot+offset*0.6+up*h,color,east)
            }
        } else {
            let color = rng.pick([0x548944,0x528358,0x76a745,0x498957])
            let h = rng.between(0.42,1.15)
            m.ball(base+up*h*0.18,V3(1.35,h,0.88),color,n:6,rings:3)
            if cover == .flowers {
                for j in -2...2 {
                    let bloom = base+east*(Float(j)*0.34)+up*(h*1.12)
                    m.ball(bloom,V3(0.25,0.16,0.21),rng.pick([0xfac156,0xfc6f79,0xffddb4]),n:4,rings:2)
                }
            }
        }
    }
}

extension RealSceneryDetails {
    /// Walk the whole line in metres, carrying the spacing through bends and
    /// skipping distant spans arithmetically. Only mapped rows supply lines.
    private func rows(_ shape: RealMapFeature, trees: inout [Tree], plants: inout [Plant]) {
        let hedge = shape.category == "hedge"
        let spacing = hedge ? 2.0 : 7.5, range = hedge ? 150.0 : 255.0
        let search = range + land.focus.radius
        for line in shape.paths where line.count > 1 {
            var station = line.count == 2 ? min(spacing,length(line[1]-line[0]))*0.5 : spacing*0.5
            for i in 1..<line.count {
                let delta = line[i]-line[i-1], span = length(delta)
                guard span.isFinite, span > 0.01 else { continue }
                let direction = delta/span
                let along = dot(land.focus.middle-line[i-1],direction)
                let first = station+max(0,ceil((along-search-station)/spacing))*spacing
                for t in stride(from:first,to:min(span,along+search),by:spacing) {
                    let p = line[i-1]+direction*t
                    guard land.focus.squared(p) < range*range else { continue }
                    if hedge {
                        guard plants.count < 4096 else { return }
                        plants.append(Plant(point:p,cover:.scrub,hedgeDirection:direction))
                    } else {
                        guard trees.count < 8192 else { return }
                        trees.append(Tree(p,.row,shape.tags))
                    }
                }
                station = (station-span).truncatingRemainder(dividingBy:spacing)
                if station < 0 { station += spacing }
            }
        }
    }

    /// The lattice is anchored to the map frame. A terrain page change or
    /// different feature ordering must not move any tree or crop row.
    private func scatter(trees: inout [Tree], plants: inout [Plant]) {
        let step = RealSceneryTerrain.step
        let lo = land.focus.low / step, hi = land.focus.high / step
        for y in (Int(floor(lo.y))-40)...(Int(floor(hi.y))+40) {
            for x in (Int(floor(lo.x))-40)...(Int(floor(hi.x))+40) {
                let cell = SceneryPoint(Double(x),Double(y))
                let center = (cell+0.5)*step
                let cover = land.material(center)
                if cover == .orchard {
                    if land.focus.squared(center) < 165*165 { trees.append(Tree(center,.orchard)) }
                    continue
                }
                var rng = LandscapeRandom(x*2521+y*8759)
                let offset = SceneryPoint(Double(rng.between(0.1,0.9)),Double(rng.between(0.1,0.9)))
                let p = (cell+offset)*step
                let d = land.focus.squared(p)
                guard d <= 255*255 else { continue }
                let value = rng.next()
                let material = land.material(p)
                let thinning: Float = d < 68*68 ? 1 : d < 142*142 ? 0.43 : 0.14
                switch material {
                case .woodland:
                    if value < 0.55*thinning { trees.append(Tree(p,.cover)) }
                case .park,.garden,.grass:
                    let density: Float = material == .grass ? 0.055 : 0.29
                    if value < density*thinning { trees.append(Tree(p,.cover)) }
                    else if value < density*2 && d < 130*130 { plants.append(Plant(point:p,cover:material)) }
                case .meadow,.wetland,.scrub,.flowers:
                    if d < 125*125 { plants.append(Plant(point:p,cover:material)) }
                default: break
                }
            }
        }
        if land.hasVines {
            let lo = land.focus.low / SceneryPoint(2.5,3.5), hi = land.focus.high / SceneryPoint(2.5,3.5)
            for j in (Int(floor(lo.y))-23)...(Int(floor(hi.y))+23) {
                for i in (Int(floor(lo.x))-32)...(Int(floor(hi.x))+32) {
                    let p = SceneryPoint(Double(i)*2.5,Double(j)*3.5)
                    guard land.focus.squared(p) < 78*78, land.material(p) == .vineyard else { continue }
                    plants.append(Plant(point:p,cover:.vineyard))
                }
            }
        }
    }

    func vegetation(_ items: [RealMapFeature],surveys: [SurveyDetails] = [],into m: inout WorldMesh) {
        var trees = [Tree](), plants = [Plant]()
        for item in items where item.isMappedTree {
            if trees.count >= 8192 { break }
            if land.focus.squared(item.lo) < 255*255 { trees.append(Tree(item.lo,.point,item.tags)) }
        }
        // A canopy center is less precise than a mapped trunk. Draw mapped
        // points first, then let the same spacing index suppress nearby rows
        // and random cover. Cull in tile space before projecting measurements.
        if !surveys.isEmpty {
            let fix = land.track.map.unproject(land.focus.middle,elevation:0)
            let tile = RealTileID.position(fix,zoom:14)
            let radius = (265 + land.focus.radius) / RealTileID.width(at:fix.latitude,zoom:14)
            for survey in surveys {
                var center = tile-SceneryPoint(Double(survey.id.x),Double(survey.id.y))
                center.x = center.x.remainder(dividingBy:16384)
                for canopy in survey.trees where length_squared(canopy.position-center) < radius*radius {
                    if trees.count >= 8192 { break }
                    let p = survey.id.project(canopy.position,track:land.track)
                    if land.focus.squared(p) < 255*255 { trees.append(Tree(p,canopy:canopy)) }
                }
            }
        }
        for item in items where item.layer == "vegetation" && item.kind == 2 {
            guard !Task.isCancelled else { return }
            if item.category == "hedge" || item.category == "tree_row" { rows(item,trees:&trees,plants:&plants) }
        }
        scatter(trees:&trees,plants:&plants)
        // Measure once per candidate, outside the sort comparator.
        func order(_ p: SceneryPoint) -> (Double, Double, Double) {
            (land.focus.squared(p), p.x, p.y)
        }
        var index = TreeIndex()
        var orderedTrees = trees.map { (key: order($0.p), tree: $0) }
        orderedTrees.sort { a,b in
            // Keep the roadside populated before spending the vertex budget
            // on a distant stand. Preserve survey priority within each band.
            if !land.track.isRoaming {
                let left = a.key.0 < 75*75
                let right = b.key.0 < 75*75
                if left != right { return left }
            }
            if a.tree.source != b.tree.source { return a.tree.source.rawValue < b.tree.source.rawValue }
            return a.key < b.key
        }
        // Leave room for one complete close tree or flowering shrub.
        let budget = m.vertices.count+95_000
        for (key,tree) in orderedTrees {
            if m.vertices.count+300 > budget || Task.isCancelled { break }
            guard land.material(tree.p) != .pitch, clear(tree.p,1.15), index.insert(tree) else { continue }
            tree.draw(on:land,distanceSquared:key.0,into:&m)
        }

        var orderedPlants = plants.map { (key: order($0.point), plant: $0) }
        orderedPlants.sort { a,b in
            if (a.plant.hedgeDirection == nil) != (b.plant.hedgeDirection == nil) { return a.plant.hedgeDirection != nil }
            return a.key < b.key
        }
        var hedgeCells = Set<SIMD2<Int>>()
        let undergrowth = m.vertices.count+24_000
        for (_,plant) in orderedPlants {
            if m.vertices.count+192 > undergrowth || Task.isCancelled { break }
            guard land.material(plant.point) != .pitch, clear(plant.point,0.85) else { continue }
            if let side = plant.hedgeDirection {
                let key = SIMD2(Int(floor(plant.point.x)),Int(floor(plant.point.y)))
                guard hedgeCells.insert(key).inserted, clear(plant.point-side,0.5), clear(plant.point+side,0.5) else { continue }
            }
            plant.draw(on:land,into:&m)
        }
    }
}

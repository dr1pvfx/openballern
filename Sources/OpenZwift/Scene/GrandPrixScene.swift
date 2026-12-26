import Foundation
import simd

/// Circuits are indexed by lap distance for streaming and by map coordinates
/// for placing surveyed structures. Only the small placement index survives a
/// world change. Each block owns the features closest to that piece of road.
enum GrandPrixScene {
    struct Sites {
        let marks: [(center: V3, radius: Float)]
        let blocks: [[(feature: GrandPrix.Feature, station: Int)]]
        let pit, stand: Bool
        let terrain: [[GrandPrixTerrain.Tile]]
        let survey: Nordschleife.Survey?
        let occupied: [(center: V3, radius: Float)]
        init(_ circuit: GrandPrix, _ line: GrandPrix.Line) {
            let landmarks: [(center: V3, radius: Float)]
            if let ring = circuit.ring {
                let index = Nordschleife.Survey(ring,line)
                survey = index
                landmarks = NordschleifeLandmarks.exclusions(line)
                terrain = index.tiles(circuit,line,landmarks)
            } else {
                survey = nil
                landmarks = GrandPrixLandmarks.exclusions(venue:circuit.venue,year:circuit.year,
                    length:Double(circuit.length),sample:line.sample,clear:line.clear)
                terrain = GrandPrixTerrain.tiles(circuit,line)
            }
            marks = landmarks
            var table = Array(repeating:[(GrandPrix.Feature, Int)](),count:circuit.sections)
            var lots = [(V3,Float)]()
            var hasPit = false, hasStand = false
            for item in circuit.surroundings?.features ?? [] where item.points.count >= 2 {
                if survey != nil && ["barrier","fence","wood"].contains(item.kind) { continue }
                let pts = item.points.map { V3($0[0],0,$0[1]) }
                let p = pts.reduce(.zero,+) / Float(pts.count)
                let closest = line.nearest(p)
                if ["building","stand","pit"].contains(item.kind) {
                    let radius = sqrt(pts.map { distance_squared($0,p) }.max()!)
                    guard !landmarks.contains(where: {
                        let v = p-$0.center
                        return hypot(v.x,v.z) < $0.radius + radius
                    }) else { continue }
                    // Do not wall off the racing line if survey eras differ.
                    guard pts.allSatisfy({ line.clear($0,radius:7.6) }) else { continue }
                    var intersects = false
                    for i in pts.indices {
                        let a = pts[i], b = pts[(i+1)%pts.count]
                        let subdivisions = max(1,Int(distance(a,b)/5))
                        for j in 1..<subdivisions where !line.clear(a+(b-a)*Float(j)/Float(subdivisions),radius:7.6) {
                            intersects = true
                            break
                        }
                    }
                    guard !intersects else { continue }
                    lots.append((p,radius))
                    if min(closest,circuit.length-closest) < 280 {
                        if item.kind == "pit" { hasPit = true }
                        if item.kind == "stand" { hasStand = true }
                    }
                }
                table[closest/Coast.block].append((item,closest))
            }
            occupied = lots
            pit = hasPit
            stand = hasStand
            blocks = table
        }

        func free(_ p: V3, _ radius: Float) -> Bool {
            for (center,r) in marks where hypot(center.x-p.x,center.z-p.z) < radius+r { return false }
            for (center,r) in occupied where hypot(center.x-p.x,center.z-p.z) < radius+r { return false }
            return true
        }
    }

    struct Style {
        let width: Float
        let urban, old, night, sand, woodland: Bool
        let grass, asphalt, runoff: UInt32
        let stripes: [UInt32]
        let ricard, brick, historicalRing: Bool
        let banks: [GrandPrix.Banking]
        init(_ c: GrandPrix) {
            banks = c.banks
            historicalRing = c.layout.id == "gpnurburgring1"
            brick = c.venue == "avus"
            urban = c.street
            old = c.year > 0 && c.year < 1970
            night = c.night
            sand = c.desert
            woodland = ["spa-francorchamps","nurburgring","hockenheimring","bremgarten","mont-tremblant",
                        "spielberg","zolder","mosport","brands-hatch","monza","rouen"].contains(c.venue)
            switch c.venue {
            case "monaco": width = 4.25
            case "baku": width = 4.6
            case "nurburgring" where c.length > 10000: width = 4.25
            default: width = urban ? 5.1 : old ? 4.5 : c.year < 1995 ? 5.5 : 6.4
            }
            grass = c.ground
            asphalt = old ? 0x626461 : 0x42454b
            ricard = c.venue == "paul-ricard" && c.year > 2000
            switch c.venue {
            case "interlagos": stripes = [0x138455,0xf6d63b,0xf8faf9]
            case "monza","imola","mugello": stripes = [0xd82730,0xfffcf4,0x108557,0xfffcf4]
            case "melbourne": stripes = [0xf8d54f,0x116346]
            case "spa-francorchamps", "montreal": stripes = [0xe83930,0xffcc34]
            case "yas-marina","miami": stripes = [0x18b5c3,0xffffff]
            case "las-vegas","jeddah","marina-bay": stripes = [0xeeeef1,0x222531]
            case "baku","lusail": stripes = [0x9d183b,0xf5f2f1]
            default: stripes = [0xed3536,0xf7f5eb]
            }
            switch c.venue {
            case "yas-marina","miami","jeddah": runoff = 0x16b8c2
            case "paul-ricard": runoff = ricard ? 0x2868bf : 0xbaba89
            case "austin","bahrain","spielberg": runoff = 0xb93b39
            default: runoff = old ? grass : c.year > 2000 ? 0x39836b : 0xcbb593
            }
        }
    }

    static func segment(_ index: Int, _ c: GrandPrix) -> (WorldMesh,Int) {
        let block = (index%c.sections+c.sections)%c.sections
        let start = block*Coast.block, end = min(start+Coast.block,c.length)
        let line = c.line, sites = c.sites, style = Style(c)
        var mesh = WorldMesh(), rng = LandscapeRandom(block+c.length)
        mesh.vertices.reserveCapacity(15000)
        for tile in sites.terrain[block] {
            mesh.quad(tile.a,tile.b,tile.c,tile.d,style.grass)
        }
        if let ring = c.ring, let survey = sites.survey {
            ring.pavement(&mesh,line,survey,start,end)
            let shadow = mesh.vertices.count
            for entry in sites.blocks[block] {
                feature(&mesh,entry.feature,line,entry.station,style,&rng,survey:survey)
            }
            ring.trackside(&mesh,line,survey,sites,start,end,&rng)
            NordschleifeLandmarks.draw(&mesh,line,start,end)
            return (mesh,shadow)
        }
        road(&mesh,line,style,start,end)
        let shadow = mesh.vertices.count
        for entry in sites.blocks[block] {
            feature(&mesh,entry.feature,line,entry.station,style,&rng)
        }
        for station in line.bridges where (start..<end).contains(station) {
            for side: Float in [-1,1] {
                for step in stride(from:Float(16),through:34,by:3) {
                    let road = line.sample(Float(station)+step*side)
                    // Check the lower lane explicitly. The bridge deck
                    // itself occupies the same horizontal coordinates.
                    guard line.bridges.allSatisfy({ upper in
                        let crossing = line.points[upper]
                        return !line.points.enumerated().contains { pair in
                            let v = pair.element-road.p
                            return abs(pair.offset-upper)>80 && pair.element.y < crossing.y-2 &&
                                v.x*v.x+v.z*v.z < 19*19
                        }
                    }) else { continue }
                    let foot = road.p-up*10
                    mesh.box(foot,V3(2*style.width+3.5,17.8,2.4),0x91968f,right:road.right)
                    mesh.box(road.p-up*1.6,V3(2*style.width+4.4,1.35,3.8),0xbfc4c1,right:road.right)
                    break
                }
            }
        }
        furniture(&mesh,c,style,line,sites,start,end,&rng)
        GrandPrixLandmarks.populate(&mesh,venue:c.venue,year:c.year,length:Double(c.length),
            from:Double(start),to:Double(end),sample:line.sample,clear:line.clear)
        return (mesh,shadow)
    }

    // Constrain the inside verge of a hairpin and trim embankments at
    // underpasses. Each endpoint is a pure function of the lap station.
    struct Row {
        let r: RoadPoint
        let width, bend, slope: Float
        let bridge: Bool
        init(_ i: Int, _ line: GrandPrix.Line, _ style: Style) {
            let d = Float(i)
            r = line.sample(d)
            slope = style.banks.first(where:{ $0.start <= d && d <= $0.end })?.crossSlope(at:d) ?? 0
            let turn = line.sample(d+4).forward - line.sample(d-4).forward
            bend = dot(turn,r.right)
            width = min(style.width, max(3.2,6.3 / max(0.01,abs(bend))))
            bridge = line.bridges.contains { abs(i-$0) <= 36 }
        }
        func edge(_ side: Float,_ extra: Float = 0,_ y: Float = 0) -> V3 {
            let rise = slope*side*(width+min(1.05,extra))
            return r.point(side*(width+extra),y+rise)
        }
    }

    private static func road(_ m: inout WorldMesh, _ line: GrandPrix.Line, _ s: Style, _ start: Int, _ end: Int) {
        var a = Row(start,line,s)
        for i in stride(from:start,to:end,by:2) {
            let b = Row(min(i+2,end),line,s)
            let d = Float(i)
            let approach = line.sample(d+18).forward-line.sample(d-14).forward
            let turn = dot(approach,a.r.right)
            let deck = a.bridge || b.bridge
            let banked = abs(a.slope) > 0.02
            let pavement: UInt32 = s.brick && banked ? (i%4 == 0 ? 0x9b624c : 0x995f48) : s.asphalt
            if s.historicalRing && banked {
                let left = a.r.point(0.65,a.slope*0.65), right = b.r.point(0.65,b.slope*0.65)
                m.quad(a.edge(-1),left,right,b.edge(-1),i%8 < 4 ? 0xb5b0a5 : 0xc3bcae)
                m.quad(left,a.edge(1),b.edge(1),right,pavement)
                if i%4 == 0 {
                    let p = a.edge(-1,0,0.012), q = left+up*0.012
                    let v = a.r.forward*0.07
                    m.quad(p,q,q+v,p+v,0x635e58)
                }
            } else {
                m.quad(a.edge(-1),a.edge(1),b.edge(1),b.edge(-1),pavement)
            }
            for side: Float in [-1,1] {
                func strip(_ l: Float,_ h: Float,_ r: Float,_ k: Float,_ tint: UInt32) {
                    m.quad(a.edge(side,l,h),b.edge(side,l,h),b.edge(side,r,k),a.edge(side,r,k),tint)
                }
                let curb = !s.old && (turn*side > 0.095 || a.bend*side > 0.03 || turn*side < -0.26)
                strip(-0.19,0.012,0,0.012,0xf8f8ef)
                if curb {
                    let paint = s.stripes[(i/2)%s.stripes.count]
                    strip(0,0.01,0.86,0.08,paint)
                    strip(0.86,0.08,1.05,0.008,paint)
                } else {
                    strip(0,0,1.05,0,s.urban ? 0x777779 : s.old ? 0xb4a58c : 0x616468)
                }
                strip(1.05,0,2.1,-0.01,curb ? s.runoff : s.urban ? 0x9c9b95 : s.grass)
                if deck {
                    strip(2.1,0,2.1,-0.95,0x6d727c)
                } else {
                    let shoulder: UInt32 = curb && !s.urban && abs(turn) > 0.23 ? (s.ricard ? 0x2868bf : 0xd0b88e) : s.grass
                    let room = line.clear(a.edge(side,6),radius:5.5) && line.clear(b.edge(side,6),radius:5.5)
                    if room { strip(2.1,-0.01,6,-0.18,shoulder) }
                    let wide = room && s.ricard && line.clear(a.edge(side,14),radius:9)
                    if wide {
                        for j in 0..<4 {
                            let t = Float(j)
                            strip(6+t*3,-0.18-t*0.1,9+t*3,-0.28-t*0.1,j == 3 ? 0xdc304d : j%2 == 0 ? 0x155098 : 0x4685d7)
                        }
                    }
                    let edge: Float = wide ? 18 : room ? 6 : 2.1
                    let level: Float = wide ? -0.58 : room ? -0.18 : -0.01
                    strip(edge,level,edge,-15,s.grass)
                }
                if abs(turn) > 0.13 {
                    let x = -a.width+0.73
                    strip(x-0.18,0.009,x+0.18,0.009,s.old ? 0x585956 : 0x393c42)
                }
                if banked && a.slope*side > 0 {
                    strip(1.05,0,1.05,0.82,s.old ? 0xb9afa0 : 0xd1d7dc)
                    strip(1.05,0.82,1.32,0.82,0xf5ebca)
                    if i%6 == 0 {
                        m.box(a.edge(side,1.2,0.2),V3(0.16,1.35,0.16),0x6a7074)
                    }
                }
                if deck || s.urban || i < 160 || i > line.points.count-145 {
                    let x: Float = deck ? 2 : 1.86
                    if !s.old {
                        let paint: UInt32 = i%24 < 12 ? 0xdde1dd : s.stripes[0]
                        m.quad(a.edge(side,x,-0.2),b.edge(side,x,-0.2),b.edge(side,x,1),a.edge(side,x,1),paint,-a.r.right*side)
                        strip(x,1,x+0.32,1,0xefefed)
                        if i%6 == 0 {
                            let p = a.edge(side,x+0.1,1)
                            m.box(p+up*1.1,V3(0.085,2.2,0.085),0x637079)
                        }
                        if i%6 == 0 {
                            let r = line.sample(d+6)
                            let p = a.edge(side,x+0.1,3.2), q = r.point(side*(a.width+x+0.1),3.2)
                            m.quad(p,q,q-up*0.065,p-up*0.065,0x5c6973)
                        }
                    }
                }
            }
            if deck {
                m.quad(a.edge(-1,2.1,-0.95),a.edge(1,2.1,-0.95),b.edge(1,2.1,-0.95),b.edge(-1,2.1,-0.95),0x4c5059,-up)
            }
            a = b
        }
    }

    private static func furniture(_ m: inout WorldMesh,_ c: GrandPrix,_ s: Style,_ line: GrandPrix.Line,
                                  _ sites: Sites,_ start: Int,_ end: Int,_ rng: inout LandscapeRandom) {
        let w = s.width
        if start == 0 {
            let r = line.sample(0)
            for i in 0..<32 {
                let x = w * (Float(i)/16-1), step = w/16
                for j in 0..<3 {
                    let p = r.point(x,0.026) + r.forward * (Float(j-1)*step)
                    let a = r.right*step, b = r.forward*step
                    m.quad(p,p+a,p+a+b,p+b,(i+j)%2 == 0 ? 0xfafafa : 0x141720)
                }
            }
            gantry(&m,r,title:c.layout.name.uppercased(),width:w,accent:s.stripes[0],start:true,old:s.old)
        }
        for d in [250,450] where (start..<end).contains(d) {
            gantry(&m,line.sample(Float(d)),title:d == 250 ? "200 M" : "FINISH",
                   width:w,accent:0x25ec7c,start:false,old:s.old)
        }
        for i in stride(from:start,to:end,by:5) {
            let d = Float(i), r = line.sample(d), gap = c.length-i
            let onGrid = i < 145 || gap < 135
            if gap <= 145 && gap > 4 && gap%10 < 5 {
                let side: Float = gap%20 < 10 ? -1 : 1
                let x = side*2.35
                for offset: Float in [-1,1] {
                    let p = r.point(x+offset,0.024)
                    m.quad(p,p-r.forward*1.2,p-r.forward*1.2+r.right*0.1,p+r.right*0.1,0xf5f3df)
                }
                let p = r.point(x-1,0.024)
                m.quad(p,p+r.right*2.1,p+r.right*2.1+r.forward*0.13,p+r.forward*0.13,0xf5f3df)
            }
            if i%10 != 0 { continue }
            let side: Float = i%20 == 0 ? 1 : -1
            if s.night && i%30 == 0 {
                let base = r.point(side*(w+2.6),-0.5)
                if line.clear(base,radius:w+1) {
                    let top = base + up*15
                    m.box(base+up*7.5,V3(0.18,15,0.18),0x6c7074)
                    m.box(top,V3(0.8,0.6,3.8),0x515864,right:r.right)
                    m.box(top-r.right*side*0.42,V3(0.1,0.55,3.7),0xfff9d5,right:r.right)
                }
            }
            if i%20 == 0 && !onGrid {
                let ahead = line.sample(d+82)
                let approach = abs(dot(ahead.forward,r.right))
                if approach > 0.63 && abs(dot(line.sample(d+62).forward,r.right)) < 0.4 {
                    let side: Float = dot(ahead.forward,r.right) > 0 ? -1 : 1
                    let p = r.point(side*(w+2.7),2)
                    if line.clear(p,radius:w+1) {
                        m.box(p-up*1.2,V3(0.1,2.4,0.1),0x878b90)
                        m.box(p,V3(1.65,1,0.1),0xf7fbf6,right:r.right)
                        KitDecal.text("75").draw(&m,color:0x152334,maxWidth:1.35,maxHeight:0.82,normal:-r.forward) { x,y in
                            p+r.right*x+up*y-r.forward*0.09
                        }
                    }
                }
            }
            for side: Float in [-1,1] {
                if !onGrid && !s.urban && !s.ricard && !s.old && !s.sand && c.crossSlope(at:d) == 0 && !line.bridges.contains(where: { abs($0-i) < 40 }) {
                    let distance = side*(w+5.4)
                    let a = r.point(distance,-0.05)
                    let b = line.sample(Float(min(i+10,c.length))).point(distance,-0.05)
                    let p = (a+b)/2
                    // A low double rail along the outer verge. Leave the
                    // inside of tight turns and the approaches to bridges open.
                    if line.clear(p,radius:w+2) && line.clear(b,radius:w+2) && line.clear(a,radius:w+2) {
                        let n = -r.right*side
                        m.quad(a,b,b+up*0.83,a+up*0.83,0x596573,n)
                        for height: Float in [0.27,0.68] {
                            let v = up*height+n*0.045
                            m.quad(a+v,b+v,b+v+up*0.14,a+v+up*0.14,0xb7c4c9,n)
                        }
                        if i%50 == 0 {
                            m.box(a+up*0.73,V3(0.17,1.58,0.24),0xf0f0dd,right:r.right)
                            m.box(a+up*1.23,V3(0.2,0.32,0.26),s.stripes[0],right:r.right)
                        }
                    }
                }
                if onGrid {
                    let offset: Float = side > 0 ? 20 : 16
                    let center = r.point(side*offset)
                    if (side > 0 ? !sites.pit : !sites.stand) && sites.free(center,7) && line.clear(center,radius:14) {
                        if side > 0 { garages(&m,r,s,i/10) }
                        else { stand(&m,r,s,&rng) }
                    }
                } else if s.urban && c.surroundings == nil {
                    let p = r.point(side*rng.between(20,35))
                    if sites.free(p,8) && line.clear(p,radius:16) {
                        let span = r.right*rng.between(4,9), depth = cross(up,r.right)*4.65
                        building(&m,[p-span-depth,p+span-depth,p+span+depth,p-span+depth],
                                 rng.between(10,s.old ? 21 : 61),"building",s,&rng)
                    }
                } else if !s.sand && !s.urban && (s.woodland || rng.next() < 0.6) {
                    let count = s.woodland ? 3 : 1
                    for j in 0..<count {
                        let span = rng.between(17,34) + Float(j)*15
                        let p = r.point(side*span,-1.7)+r.forward*rng.between(-5,5)
                        if sites.free(p,4) && line.clear(p,radius:14) {
                            tree(&m,p,s.woodland,&rng)
                        }
                    }
                }
            }
        }
    }

    private static func gantry(_ m: inout WorldMesh,_ r: RoadPoint,title: String,width: Float,accent: UInt32,start: Bool,old: Bool) {
        let height: Float = start ? 7.7 : 6.5
        let span = width+1.35
        for sign: Float in [-1,1] {
            let p = r.point(span*sign,-0.2)
            m.box(p+up*height*0.5,V3(0.36,height+0.5,0.44),old ? 0x67513a : 0x414953,right:r.right)
            m.box(p+up*1.05,V3(0.58,2.2,0.64),accent,right:r.right)
        }
        let top = r.point(0,height)
        let h: Float = start ? 2.15 : 1.15
        m.box(top,V3(span*2+0.45,h,0.52),old ? 0x27483d : 0x152431,right:r.right)
        m.box(top-up*h*0.5,V3(span*2+0.48,0.14,0.56),accent,right:r.right)
        KitDecal.text(title).draw(&m,color:0xffffff,maxWidth:span*1.64,maxHeight:h*0.63,normal:-r.forward) { x,y in
            top+r.right*x+up*y-cross(up,r.right)*0.32
        }
        if start && !old {
            m.box(top-up*1.65,V3(4.5,0.98,0.45),0x11151a,right:r.right)
            for i in -2...2 {
                let p = top+r.right*(Float(i)*0.79)-up*1.65-cross(up,r.right)*0.25
                for h: Float in [-0.2,0.2] {
                    m.ball(p+up*h,V3(0.16,0.16,0.08),0xe43329,n:6,rings:3)
                }
            }
        }
    }

    private static func garages(_ m: inout WorldMesh,_ r: RoadPoint,_ s: Style,_ bay: Int) {
        let normal = -r.right, along = cross(up,r.right)
        let wall = r.point(15)
        let h: Float = s.old ? 4.8 : 9.5
        m.box(wall+r.right*4.5+up*(h/2-1),V3(9,h+2,10.05),s.old ? 0xe9ddb7 : 0xcfd4d8,right:r.right)
        m.box(wall+up*h+r.right*2,V3(14,0.35,10.08),0xf7f5e9,right:r.right)
        m.box(wall+up*3.9,V3(1,0.48,10),s.stripes[0],right:r.right)
        if !s.old {
            m.box(wall+up*6.7,V3(0.16,3.8,10),0x285069,right:r.right)
            for i in -2...2 {
                m.box(wall+up*6.7+along*(Float(i)*2),V3(0.25,4,0.095),0xa7babf,right:r.right)
            }
        }
        for side: Float in [-1,1] {
            let p = wall+along*side*2.45
            m.box(p+up*1.5,V3(0.14,3.8,4.45),0x222833,right:r.right)
            m.box(p+up*2.9,V3(0.18,0.7,4.4),bay%3 == 0 ? 0xe1ad36 : 0xafc2c7,right:r.right)
            m.quad(p-along*2.45,p+along*2.45,p+along*2.45+normal*6,p-along*2.45+normal*6,0xa4a3a0)
        }
    }

    private static func stand(_ m: inout WorldMesh,_ r: RoadPoint,_ s: Style,_ rng: inout LandscapeRandom) {
        let along = cross(up,r.right)*5.02
        let roof = r.point(-17,s.old ? 7.4 : 11)
        let base = r.point(-11,0.9)
        m.quad(base-along,base+along,base+along-up*3,base-along-up*3,0xa2a39b,r.right)
        for tier in 0..<8 {
            let p = base+(up*(s.old ? 0.6 : 0.91)-r.right*1.38)*Float(tier)
            let q = p-r.right*1.39+up*(s.old ? 0.6 : 0.91)
            m.quad(p-along,p+along,q+along,q-along,tier%3 == 1 ? s.stripes[0] : 0x536375)
            for _ in 0..<6 {
                let a = p+along*rng.between(-0.96,0.82)
                let b = a+along*rng.between(0.1,0.27)
                m.quad(a,b,b+up*0.65,a+up*0.65,rng.pick([0x263540,0x4583b3,0xe64238,0xfbe693,0xf0f0dd]),r.right)
            }
        }
        m.box(roof,V3(14,0.32,10.2),0xe1e6e9,right:r.right)
        m.box(roof+r.right*7,V3(0.18,0.6,10.2),s.stripes[0],right:r.right)
        m.box(roof-r.right*4-up*6,V3(0.24,13,0.26),0x808689,right:r.right)
    }

    private static func tree(_ m: inout WorldMesh,_ p: V3,_ woodland: Bool,_ rng: inout LandscapeRandom) {
        let h = rng.between(9,woodland ? 24 : 16), r = rng.between(3,5.6)
        let pine = woodland && rng.next() > 0.35
        let tint = rng.pick(pine ? [0x234d41,0x366647,0x325d42,0x326055] : [0x4c8035,0x558236,0x779638,0x486734])
        let tip = p+up*h
        let base = p+up*(h*0.25)
        // Extend the crossed trunk down into the sloping verge.
        let foot = p-up*25
        for axis in [east,south] {
            m.quad(foot-axis*0.41,foot+axis*0.41,base+axis*0.28,base-axis*0.28,0x594a35,cross(axis,up))
        }
        let branches = [east,south,-east,-south,east]
        for i in 0..<4 {
            let a = branches[i]*r, b = branches[i+1]*r
            if pine {
                let v = up*(h*0.25)
                m.face(base+a,base+b,tip-v,tint)
                m.face(base+a*0.73+v,base+b*0.73+v,tip,tint)
            } else {
                let mid = p+up*(h*0.58), crown = p+up*(h*0.89)
                m.face(base,mid+a,mid+b,tint,-up)
                m.quad(mid+a,mid+b,crown+b*0.73,crown+a*0.73,tint)
                m.face(crown+a*0.73,crown+b*0.73,tip,tint)
            }
        }
    }

    private static func feature(_ m: inout WorldMesh,_ feature: GrandPrix.Feature,
                                _ line: GrandPrix.Line,_ station: Int,_ s: Style,_ rng: inout LandscapeRandom,
                                survey: Nordschleife.Survey? = nil) {
        var y = line.points[station].y
        if let survey, ["building","stand","pit"].contains(feature.kind) {
            let footprint = feature.points.map { survey.height(V3($0[0],y,$0[1])) }
            y = footprint.reduce(0,+) / Float(footprint.count)
        }
        let pts = feature.points.map { V3($0[0],y,$0[1]) }
        switch feature.kind {
        case "stand":
            grandstand(&m,pts,max(4,feature.height),line.points[station],s,&rng)
        case "building","pit":
            building(&m,pts,max(3,feature.height),feature.kind,s,&rng)
        case "pit_lane":
            polygon(&m,pts,0x63696d,ground:line)
        case "barrier":
            let rail = pts.map { V3($0.x,line.points[line.nearest($0)].y,$0.z) }
            let h = min(3,max(0.55,feature.height))
            for (p,q) in zip(rail,rail.dropFirst()) {
                let v = q-p
                guard length(v) > 0.1 else { continue }
                guard line.clear(p,radius:s.width+1), line.clear(q,radius:s.width+1),
                      line.clear((p+q)/2,radius:s.width+1) else { continue }
                m.quad(p-up*1.6,q-up*1.6,q+up*h,p+up*h,0xb7bdc2,cross(v,up))
                let n = normalize(cross(v,up))
                for side: Float in [-1,1] {
                    let inset = n*side*0.03+up*(h-0.18)
                    m.quad(p+inset,q+inset,q+inset+up*0.07,p+inset+up*0.07,0x69767e,n*side)
                }
            }
        case "wood":
            for p in pts where rng.next() < 0.65 && line.clear(p,radius:14) {
                let ground = line.points[line.nearest(p)].y
                tree(&m,V3(p.x,ground-2,p.z),s.woodland,&rng)
            }
        case "sand":
            polygon(&m,pts,0xdabe8d,ground:line)
        case "water":
            let level = pts.map { line.points[line.nearest($0)].y }.min()! - 0.6
            polygon(&m,pts.map { V3($0.x,level,$0.z) },0x328ea9)
        default: break
        }
    }

    /// Use the actual footprint as the roof. Rake the seating up from the
    /// nearest side, retaining the curve of a stand wrapped around a bend.
    private static func grandstand(_ m: inout WorldMesh,_ pts: [V3],_ h: Float,_ track: V3,
                                   _ s: Style,_ rng: inout LandscapeRandom) {
        let center = pts.reduce(.zero,+) / Float(pts.count)
        guard distance(track,center) > 0.1 else { return }
        let front = normalize(track-center)
        let roof = pts.map { $0 + up*h }
        polygon(&m,roof,0xe3e6e5)
        for i in pts.indices {
            let j = (i+1)%pts.count
            let a = pts[i], b = pts[j], edge = b-a
            let span = length(edge)
            guard span > 0.1 else { continue }
            let n = normalize(cross(edge,up))
            let out = dot(n,(a+b)*0.5-center) > 0 ? n : -n
            let depth = min(24,max(1,2*dot(out,a-center)))
            m.quad(roof[i],roof[j],roof[j]-up*0.58,roof[i]-up*0.58,s.stripes[0],out)
            if dot(out,front) < 0.28 || span < 1.8 {
                m.quad(a-up*15,b-up*15,b+up*h*0.73,a+up*h*0.73,0x7d8c99,out)
            } else {
                m.quad(a-up*15,b-up*15,b+up*0.8,a+up*0.8,0xb2bdba,out)
                let tiers = min(16,max(4,Int(h*0.8)))
                let step = (up*(h*0.69-0.8)-out*depth)/Float(tiers)
                for k in 0..<tiers {
                    let p = a+up*0.8+step*Float(k), q = p+edge
                    let tint: UInt32 = k%4 == 0 ? s.stripes[0] : 0x455b70
                    m.quad(p,q,q+step,p+step,tint)
                    let seats = min(52,Int(span*0.65))
                    for seat in 0..<seats where rng.next() > 0.19 {
                        let l = p+edge*(Float(seat)/Float(seats))
                        let r = l+edge*(0.78/Float(seats))
                        let v = up*rng.between(0.52,0.93)
                        m.quad(l,r,r+v,l+v,rng.pick([0x263346,0xe63429,0xfdeac0,0x3768a2,0xffffff]),out)
                    }
                }
            }
            let posts = max(1,Int(span/13))
            for k in 0..<posts {
                let post = a+edge*(Float(k)/Float(posts))
                m.box(post+up*(h/2),V3(0.24,h,0.24),0x526372)
            }
        }
    }

    private static func building(_ m: inout WorldMesh,_ pts: [V3],_ height: Float,_ kind: String,
                                 _ s: Style,_ rng: inout LandscapeRandom) {
        guard pts.count >= 3 else { return }
        let wall = rng.pick(s.old ? [0xdebd8e,0xdeb395,0xc0ad99,0xe9debc] :
                                [0xbec5ce,0xede3c8,0xb7bac2,0xf5ebd7,0xb4a69e,0xdedbd5])
        let roof: UInt32 = s.old ? 0xbd7050 : 0xb9c4c7
        let glass: UInt32 = s.night && rng.next() > 0.4 ? 0xffda86 : 0x39607a
        let center = pts.reduce(.zero,+) / Float(pts.count)
        polygon(&m,pts.map { $0+up*height },roof)
        for i in pts.indices {
            let p = pts[i], q = pts[(i+1)%pts.count], mid = (p+q)*0.5
            guard distance(p,q) > 0.1 else { continue }
            let n = normalize(cross(up,q-p))
            let normal = dot(n,mid-center) > 0 ? n : -n
            m.quad(p-up*65,q-up*65,q+up*height,p+up*height,wall,normal)
            if distance_squared(p,q) < 6 { continue }
            let step: Float = max(3.35,height/10)
            var h: Float = 0.85
            while h < height-1 {
                let offset = up*h+normal*0.045
                let l = p+offset+(q-p)*0.045, r = q+offset+(p-q)*0.045
                let cap = up*min(height-h-0.42,step*0.65)
                m.quad(l,r,r+cap,l+cap,glass,normal)
                if kind == "pit" || (s.urban && distance(l,r) > 16 && height < 55) {
                    let windows = min(20,Int(distance(l,r)/3.6))
                    for k in 1..<max(1,windows) {
                        let u = l+(r-l)*(Float(k)/Float(windows))+normal*0.01
                        let v = u+normalize(r-l)*0.19
                        m.quad(u,v,v+cap,u+cap,wall,normal)
                    }
                }
                h += step
            }
            if kind == "pit" {
                let bays = max(1,Int(distance(p,q)/5))
                let bay = (q-p)/Float(bays)
                for k in 0..<bays {
                    let u = p+bay*(Float(k)+0.06)+normal*0.12
                    let v = u+bay*0.88, h = up*min(3.2,height-0.5)
                    m.quad(u,v,v+h,u+h,0x202c35,normal)
                    m.quad(u+h,v+h,v+h-up*0.55,u+h-up*0.55,s.stripes[k%s.stripes.count],normal)
                    m.quad(u,v,v+normal*2,u+normal*2,0xaaa79c)
                }
                let a = p+up*height, b = q+up*height
                m.quad(a,b,b+normal*3,a+normal*3,0xf1f1e5)
                let l = a+normal*3, r = b+normal*3
                m.quad(l,r,r-up*0.7,l-up*0.7,s.stripes[0],normal)
            }
        }
    }

    /// A mapped pit road can join or cross an earlier layout. Subdivide
    /// long triangles, follow the local road height and leave clear space
    /// where a pit road merges with the racing line. With edges under 8 m,
    /// the centroid is within 5.34 m of every point in the triangle.
    private static func drape(_ m: inout WorldMesh,_ a: V3,_ b: V3,_ c: V3,
                              _ tint: UInt32,_ line: GrandPrix.Line) {
        let ab = distance_squared(a,b), bc = distance_squared(b,c), ac = distance_squared(a,c)
        if max(ab,bc,ac) > 64 {
            let u: V3, v: V3, w: V3
            if ab >= bc && ab >= ac { (u,v,w) = (a,b,c) }
            else if bc >= ac { (u,v,w) = (b,c,a) }
            else { (u,v,w) = (c,a,b) }
            let p = (u+v)/2
            drape(&m,u,p,w,tint,line)
            drape(&m,p,v,w,tint,line)
            return
        }
        guard line.clear((a+b+c)/3,radius:7.8) else { return }
        func surface(_ p: V3) -> V3 {
            V3(p.x,line.points[line.nearest(p)].y-0.18,p.z)
        }
        m.face(surface(a),surface(b),surface(c),tint)
    }

    /// Ear clipping preserves courtyards and indented façades on concave
    /// outlines. Ignore degenerate or self-intersecting remnants.
    private static func polygon(_ m: inout WorldMesh,_ points: [V3],_ tint: UInt32,
                                ground: GrandPrix.Line? = nil) {
        guard points.count > 2 else { return }
        func turn(_ a: V3,_ b: V3,_ c: V3) -> Float {
            (b.x-a.x)*(c.z-a.z)-(b.z-a.z)*(c.x-a.x)
        }
        var p = points
        var area: Float = 0
        for i in p.indices { area += turn(p[0],p[i],p[(i+1)%p.count]) }
        if area < 0 { p.reverse() }
        var skip = 0, i = 0
        while p.count >= 3 && skip < p.count {
            let j = (i+1)%p.count, k = (i+2)%p.count
            let a = p[i], b = p[j], c = p[k]
            if turn(a,b,c) >= 0 && !p.contains(where: {
                turn(a,b,$0) > 0 && turn(b,c,$0) > 0 && turn(c,a,$0) > 0
            }) {
                if let ground {
                    drape(&m,a,b,c,tint,ground)
                } else {
                    m.face(a,b,c,tint)
                }
                p.remove(at:j)
                i = 0
                skip = 0
            } else {
                skip += 1
                i = j
            }
        }
    }
}

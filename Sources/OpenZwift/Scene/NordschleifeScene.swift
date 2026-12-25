import Foundation
import simd

extension Nordschleife {
    /// All strips meet on identical cross sections. Spans are positive on
    /// either verge, while signed road coordinates are positive to the right.
    struct Row {
        let road: RoadPoint
        let width, slope, extra: Float
        let rails, fences: SIMD2<Float>
        let turn: Float

        init(_ ring: Nordschleife,_ line: GrandPrix.Line,_ survey: Survey,_ index: Int) {
            let i = index % ring.layout.length
            let d = Float(i)
            road = line.sample(d)
            width = survey.width[i]
            slope = ring.crossSlope(at:d)
            extra = (ring.lift(at:d,across:-4.25)+4.25*slope) / -2.75
            rails = survey.rails[i/2]
            fences = survey.fences[i/2]
            turn = dot(line.sample(d+16).forward-line.sample(d-16).forward,road.right)
        }

        func point(_ x: Float,_ y: Float = 0) -> V3 {
            let dx = min(width,max(-width,x))
            return road.point(x,dx*slope + min(0,max(-4.25,dx)+1.5)*extra+y)
        }

        func span(_ side: Float) -> Float {
            let rail = rails[side < 0 ? 0 : 1]
            return max(width+1.23,min(rail > 0 ? rail : width+3.6,25))
        }

        func fence(_ side: Float) -> Float {
            let fence = fences[side < 0 ? 0 : 1]
            return fence > 0 ? max(span(side)+0.4,fence) : 0
        }
    }

    // Approximate red/white runs along each edge inferred from DOP20
    // orthophotos. See GrandPrix.md for method, coverage and later work.
    // ©GeoBasis-DE / LVermGeoRP2026, dl-de/by-2-0, www.lvermgeo.rlp.de [Daten bearbeitet].
    static let leftKerbs: [Range<Int>] = [
        106..<169,185..<326,821..<841,961..<984,1173..<1221,1309..<1375,1585..<1689,
        2613..<2664,2786..<2911,3011..<3211,3562..<3609,3654..<3671,3709..<3758,4047..<4067,
        4970..<5020,5146..<5178,5231..<5304,5353..<5430,5978..<6012,6039..<6084,6203..<6281,6814..<6876,
        7434..<7521,7929..<8152,9949..<9975,10111..<10128,10701..<10765,10877..<10925,11537..<11625,
        11698..<11755,11818..<11985,12001..<12032,12622..<12642,12843..<12893,12980..<13076,13170..<13251,
        13510..<13575,13603..<13618,13683..<13801,14062..<14189,14328..<14344,14387..<14448,14539..<14563,
        14598..<14638,14745..<14820,15098..<15146,15254..<15343,15555..<15633,15821..<15841,15852..<15887,
        16050..<16138,16742..<16865,16981..<17098,17131..<17180,17193..<17369,19855..<20032,20295..<20324,
        20672..<20794
    ]
    static let rightKerbs: [Range<Int>] = [
        273..<299,311..<334,397..<458,595..<668,993..<1028,1057..<1070,1246..<1266,
        1400..<1413,1505..<1532,1551..<1567,1678..<1715,2336..<2386,2463..<2491,3860..<3989,
        5087..<5161,5302..<5372,6341..<6373,6480..<6548,7170..<7198,7372..<7445,7528..<7604,
        7783..<7892,8051..<8065,9005..<9080,11305..<11371,11617..<11775,11926..<11981,12000..<12024,
        12246..<12279,12903..<12986,13150..<13177,13391..<13494,13621..<13646,13829..<13925,14247..<14334,
        14451..<14572,14816..<14830,14888..<14911,15183..<15236,15351..<15515,15966..<16064,16160..<16242,
        16563..<16640,16815..<16843,16857..<16990,17380..<17493,17625..<17752,17911..<17961,20402..<20431,
        20598..<20633,20662..<20698
    ]

    private static func gravel(_ i: Int,_ side: Float) -> Bool {
        if side < 0 {
            return (3770..<4060).contains(i) || (5120..<5310).contains(i) ||
                (14260..<14610).contains(i) || (15320..<15560).contains(i) ||
                (17600..<17840).contains(i)
        }
        return (3600..<3770).contains(i) || (5350..<5470).contains(i) ||
            (7400..<7660).contains(i) || (12050..<12190).contains(i) ||
            (14620..<14850).contains(i) || (16960..<17080).contains(i)
    }

    func pavement(_ m: inout WorldMesh,_ line: GrandPrix.Line,_ survey: Survey,_ start: Int,_ end: Int) {
        var a = Row(self,line,survey,start)
        for i in stride(from:start,to:end,by:2) {
            let b = Row(self,line,survey,i+2)
            let concrete = (12052..<12186).contains(i) || (16996..<17074).contains(i)
            // Surface changes and rubbered-in lines through the bends.
            let asphalt: UInt32
            switch i {
            case 11400..<11580, 14700..<15852: asphalt = 0x383c40
            case 188..<768, 4110..<5000, 13050..<14210, 16110..<16530: asphalt = 0x45484b
            case 5500..<6250, 7660..<8880, 17230..<17920: asphalt = 0x515354
            default: asphalt = 0x4b4d50
            }
            func strip(_ ax: Float,_ bx: Float,_ ay: Float,_ cx: Float,_ dx: Float,_ cy: Float,_ color: UInt32) {
                m.quad(a.point(ax,ay),b.point(bx,ay),b.point(dx,cy),a.point(cx,cy),color)
            }
            if concrete || abs(a.extra)+abs(b.extra) > 0.0001 {
                let left = Self.concrete.lowerBound, right = Self.concrete.upperBound
                let tints: [UInt32] = [0xb2ac9e,0xcac1ae,0xbfb8aa,0xc6beb1,0xb8b3a5]
                let panel = concrete ? tints[(i/4)%tints.count] : asphalt
                strip(-a.width,-b.width,0,left,left,0,asphalt)
                strip(left,left,0,-1.5,-1.5,0,panel)
                strip(-1.5,-1.5,0,right,right,0,panel)
                strip(right,right,0,a.width,b.width,0,asphalt)
                if concrete {
                    // Individual cast panels, two worn paths and a dark lip
                    // where the inside line drops down from the asphalt.
                    for x: Float in [-3.6,-1.98] {
                        strip(x,x,0.009,x+0.38,x+0.38,0.009,0x948f88)
                    }
                    strip(right-0.1,right-0.1,0.009,right,right,0.009,0x655e57)
                    if i%4 == 0 {
                        for (x,z) in [(left,Float(-1.5)),(-1.5,right)] {
                            let p = a.point(x,0.017), q = a.point(z,0.017), v = a.road.forward*0.07
                            m.quad(p,q,q+v,p+v,0x78726c)
                        }
                    }
                }
            } else {
                strip(-a.width,-b.width,0,a.width,b.width,0,asphalt)
                if abs(a.turn) > 0.105 {
                    let x = min(1.7,max(-1.7,a.turn*5))
                    let y = min(1.7,max(-1.7,b.turn*5))
                    for shift: Float in [-0.86,0.86] {
                        strip(x+shift-0.24,y+shift-0.24,0.009,x+shift+0.24,y+shift+0.24,0.009,0x414347)
                    }
                }
            }
            for side: Float in [-1,1] {
                let aw = side*a.width, bw = side*b.width
                func margin(_ l: Float,_ h: Float,_ r: Float,_ k: Float,_ tint: UInt32) {
                    strip(aw+l*side,bw+l*side,h,aw+r*side,bw+r*side,k,tint)
                }
                margin(-0.15,0.011,0,0.011,0xf5f2e7)
                if Self.deck(i) || Self.apron(i,side) {
                    let span: Float = Self.deck(i) ? 6.5 : i >= 19200 && i < 19450 ? 6.03 : 5.53
                    let p = a.point(aw), q = b.point(bw)
                    m.quad(p,q,b.road.point(span*side),a.road.point(span*side),0x55585a)
                    continue
                }
                let angle = a.turn*side
                let runs = side < 0 ? Self.leftKerbs : Self.rightKerbs
                let curb = runs.contains { $0.contains(i) }
                let edge: Float = curb ? 0.91 : 0.37
                if curb {
                    let highKerb = side < 0 && (4970..<5020).contains(i)
                    let top: Float = highKerb ? 0.18 : angle > 0 ? 0.115 : 0.065
                    let red = (i/2)%2 == 0
                    margin(0,0.01,0.64,top,red ? 0xe43435 : 0xfffcf0)
                    margin(0.64,top,edge,0,red ? 0xb42529 : 0xd4d3c7)
                } else {
                    margin(0,0,edge,0,i%8 == 0 ? 0x807d72 : 0x908e84)
                }
                let ax = side*a.span(side), bx = side*b.span(side)
                let gravel = Self.gravel(i,side)
                let verge: UInt32 = gravel ? 0xc6ac86 : 0x749342
                strip(aw+side*edge,bw+side*edge,0,ax,bx,-0.08,verge)
                // Drop the skirt behind the steel so sloping ground cannot
                // leave open cracks below the outer edge.
                strip(ax,bx,-0.08,ax+side*0.7,bx+side*0.7,-9,0x556b35)
                if curb && !gravel && min(a.span(side)-a.width,b.span(side)-b.width) > 1.65 {
                    margin(edge,0.006,1.56,0.005,0x8e995f)
                    if i%4 == 0 { margin(1.49,0.011,1.56,0.011,0x516638) }
                }
            }
            a = b
        }
        paint(&m,line,start,end)
    }

    func trackside(_ m: inout WorldMesh,_ line: GrandPrix.Line,_ survey: Survey,
                   _ sites: GrandPrixScene.Sites,_ start: Int,_ end: Int,_ rng: inout LandscapeRandom) {
        var a = Row(self,line,survey,start)
        for i in stride(from:start,to:end,by:4) {
            let b = Row(self,line,survey,min(i+4,end))
            for side: Float in [-1,1] {
                if !Self.apron(i,side) && !Self.deck(i+1) {
                    barrier(&m,a,b,i,side,survey)
                }
            }
            a = b
        }
        signs(&m,line,survey,start,end)
        forest(&m,line,survey,sites,start,end,&rng)
    }

    private func barrier(_ m: inout WorldMesh,_ a: Row,_ b: Row,_ i: Int,_ side: Float,_ survey: Survey) {
        let p = a.point(a.span(side)*side), q = b.point(b.span(side)*side)
        let n = -side*a.road.right
        let orange = Self.marshal.contains { abs($0-Int(side)*i) <= 2 }
        // Three fluted steel beams with a shaded recess between the ribs.
        let rail: UInt32 = orange ? 0xe45019 : 0xa2abb1
        let rim: UInt32 = orange ? 0xff9140 : 0xdce1df
        m.quad(p-up*0.24,q-up*0.24,q+up*0.94,p+up*0.94,rail,n)
        for h: Float in [0.18,0.51,0.84] {
            let v = up*h+n*0.035
            m.quad(p+v,q+v,q+v+up*0.068,p+v+up*0.068,rim,n)
            m.quad(p+v,q+v,q+v-up*0.07,p+v-up*0.07,orange ? 0xb53f17 : 0x65727c,n)
        }
        m.quad(p+up*0.94,q+up*0.94,q+up*0.94-n*0.14,p+up*0.94-n*0.14,rim)
        let post = p+up*0.98-n*0.085
        m.quad(post,post+a.road.forward*0.15,post+a.road.forward*0.15-up*1.6,post-up*1.6,0x687278,n)
        if i%32 == 0 {
            m.box(post+up*0.08,V3(0.1,0.25,0.1),0xeeeeea,right:a.road.right)
            m.box(post+up*0.11-a.road.forward*0.056,V3(0.085,0.09,0.02),side > 0 ? 0xe2842f : 0xf6f5dd,right:a.road.right)
        }
        let sa = a.fence(side), sb = b.fence(side)
        guard sa > 0, sb > 0, abs(sa-sb) < 6 else { return }
        func foot(_ row: Row,_ distance: Float) -> V3 {
            let pt = row.point(side*distance)
            return V3(pt.x,max(pt.y-2,survey.height(pt)),pt.z)
        }
        let u = foot(a,sa), v = foot(b,sb)
        let upper = up*3.1, tip = up*3.65+n*0.48
        let beam = a.road.forward*0.085
        m.quad(u-up*3,u+beam-up*3,u+beam+upper,u+upper,0x434d52,n)
        m.quad(u+upper,u+beam+upper,u+beam+tip,u+tip,0x485256,n)
        for rise in [up*1.35,up*2.15,upper,tip] {
            m.quad(u+rise,v+rise,v+rise+up*0.034,u+rise+up*0.034,0x4f5654,n)
        }
        if i%20 == 0 {
            m.quad(u+upper,v+up,v+up+up*0.036,u+upper+up*0.036,0x5a6769,n)
        }
    }
}

extension Nordschleife {
    /// Seed trees in world coordinates so neighbouring blocks and switchbacks
    /// share a single treeline. Keep the castle approach and spectator slopes
    /// open. The terrain is cut back beside the road, so sink trunks below it.
    private func forest(_ m: inout WorldMesh,_ line: GrandPrix.Line,_ survey: Survey,
                        _ sites: GrandPrixScene.Sites,_ start: Int,_ end: Int,_ rng: inout LandscapeRandom) {
        for tile in sites.terrain[start/Coast.block] {
            let key = Survey.Key(Int(tile.a.x/10),Int(tile.a.z/10))
            guard survey.woodland.contains(key) else { continue }
            let center = (tile.a+tile.c)/2
            let i = line.nearest(center)
            let r = line.sample(Float(i))
            let x = dot(center-r.p,r.right)
            if (19825...20130).contains(i) && x > 0 { continue }
            if x < 0 && ((14250...14595).contains(i) || (15215...15435).contains(i)) && abs(x) < 70 { continue }
            let far = abs(x) > 74
            if far && rng.next() < 0.34 { continue }
            let count = far ? 1 : abs(x) < 35 ? 3 : 2
            for _ in 0..<count {
                let p = tile.a+V3(rng.between(0.1,9.9),0,rng.between(0.1,9.9))
                let span = survey.rails[i/2][x < 0 ? 0 : 1]
                guard line.clear(p,radius:max(10,min(span+3,28))), sites.free(p,3.8) else { continue }
                let base = V3(p.x,survey.height(p),p.z)
                let h = rng.between(10,far ? 29 : 23)
                let size = rng.between(3.2,far ? 8.5 : 6.1)
                let pine = rng.next() < (i > 12500 ? 0.68 : 0.48)
                let tint = pine ? rng.pick([0x153e32,0x245746,0x305842,0x254d3f,0x1e483c]) :
                    rng.pick([0x3c682e,0x739331,0x537827,0x628b37,0x498038,0x395e24])
                let trunk = base+up*(h*0.37)
                let foot = base-up*15
                let crown = base+up*h
                for axis in [east,south] {
                    let v = axis*(far ? 0.49 : 0.25)
                    m.quad(foot-v,foot+v,trunk+v,trunk-v,0x4a3d32,cross(axis,up))
                }
                let axes = [east,south,-east,-south,east]
                for k in 0..<4 {
                    let a = axes[k]*size, b = axes[k+1]*size
                    if pine || far {
                        m.face(trunk+a-up*2,trunk+b-up*2,crown,tint)
                        if !far {
                            let mid = base+up*h*0.55
                            m.face(mid+a*0.78,mid+b*0.78,crown+up*2,tint+0x040704)
                            m.face(base+a*0.83,base+b*0.83,mid,tint)
                        }
                    } else {
                        let top = base+up*(h*0.78)
                        m.face(trunk-up*2,trunk+a,trunk+b,tint,-up)
                        m.quad(trunk+a,trunk+b,top+b*0.88,top+a*0.88,tint)
                        m.face(top+a*0.88,top+b*0.88,crown,tint+0x0b0c02)
                    }
                }
            }
        }
        // Low shrubs close the gap between the barrier and the distant canopy.
        for i in stride(from:start,to:end,by:6) {
            let r = line.sample(Float(i))
            for side: Float in [-1,1] {
                guard !Self.apron(i,side), !Self.deck(i), !(side > 0 && (19825...20130).contains(i)) else { continue }
                let width = max(survey.width[i]+3.6,survey.rails[i/2][side < 0 ? 0 : 1]+2.5)
                let p = r.point(side*(width+rng.between(0,3.5)))
                let key = Survey.Key(Int(floor(p.x/10)),Int(floor(p.z/10)))
                guard survey.woodland.contains(key), line.clear(p,radius:8), sites.free(p,1.8) else { continue }
                let h = rng.between(1.8,4.7)
                let crown = V3(p.x,max(survey.height(p),p.y)+h,p.z)
                let tint = rng.pick([0x456629,0x567532,0x697f32,0x31582b])
                let v = crown-up*h*0.72
                let fore = r.forward*rng.between(2,4.2)
                let inward = r.right*(-side*1.9)
                m.face(v-fore,v+inward,crown,tint)
                m.face(v+inward,v+fore,crown,tint)
                m.quad(v-fore,v+fore,v+fore-up*8,v-fore-up*8,tint,inward)
            }
        }
    }
}

import simd
import Foundation

extension Coast {
    /// Sky, distant ranges and sea move with the floating origin of the camera.
    static func horizon(world: RideWorld = .azure, ultra: Bool = false) -> WorldMesh {
        var m = WorldMesh()
        if world.track != nil {
            m.joint = 1
            let y = Float(world.minElevation)-55
            m.quad(V3(-4000,y,4000),V3(4000,y,4000),V3(4000,y,-4000),V3(-4000,y,-4000),0x637b69)
            return m
        }
        var rnd = LandscapeRandom(152)
        m.joint = world == .azure || world == .fjord ? 3 : 1
        let floor: UInt32 = world == .midnight ? 0x0d152c : world.materials.shoulder[9]
        m.quad(V3(-2800,0,1800),V3(2800,0,1800),V3(2800,0,-2500),V3(-2800,0,-2500),floor)
        if world == .midnight {
            m.skyline(&rnd)
            return m
        }
        m.joint = 2
        let base: Float = world == .azure ? 0 : Float(world.minElevation+world.maxElevation)*0.46
        for i in -10...10 {
            if world == .dunes && i%4 != 0 { continue }
            let a = Float(i) * 0.19
            let d = V3(sin(a),0,-cos(a))
            let e = V3(cos(a),0,sin(a))
            let anchor = d*2010 + up*(base+rnd.between(260,620))
            let count = Int(rnd.between(6,12))
            let size = rnd.between(48,108)
            for k in 0...count {
                let t = Float(k)/Float(count)
                let offset = e*(t-0.5)*size*4.8 + d*rnd.between(-75,75)
                let h = size * (0.25 + rnd.between(0.55,1.58)*sin(t * .pi))
                // Unreal supplies its own atmosphere. Keep the RNG sequence
                // so the ranges and the volcano stay in their original places.
                if !ultra { m.ball(anchor+offset+up*h*0.68, V3(size,h,size),0xfffeef,n:11,rings:7) }
            }
        }

        m.joint = 1
        if world == .blossom || world == .ember { m.volcano(world,&rnd) }
        let heights: [Float]
        let caps: UInt32?
        let palette: [[UInt32]]
        switch world {
        case .real: return m
        case .azure, .midnight:
            heights = [340,135,58]
            caps = 0xf3fbff
            palette = [[0x6a8bb1,0x829fc3,0x7197b8,0x5c82a8],
                       [0x448894,0x468d92,0x4d958c,0x4e8494],
                       [0x3a8b75,0x2b7977,0x408783,0x52926a]]
        case .dunes:
            heights = [148,98,63]
            caps = nil
            palette = [[0xbb7062,0xc17a60],[0xdd8f41,0xe68c47],[0xffb03f,0xf9bd57]]
        case .fjord:
            heights = [542,278,85]
            caps = 0xe7fbff
            palette = [[0x3e668c,0x36577c],[0x3e778a,0x337488],[0x35877b,0x477885]]
        case .alpine:
            heights = [630,340,86]
            caps = 0xfafcff
            palette = [[0x587098,0x6b82ac],[0x8db0d1,0x83a2c3],[0xc0e2f4,0x395c78]]
        case .blossom:
            heights = [162,136,62]
            caps = nil
            palette = [[0x597399,0x7867a2],[0x51798f,0x518781],[0x527d66,0x5f914d]]
        case .canyon:
            heights = [276,185,106]
            caps = nil
            palette = [[0xac3b32,0xc44432],[0xc14931,0xc16440],[0xe4783b,0xd64417]]
        case .ember:
            heights = [240,141,54]
            caps = nil
            palette = [[0x38283f,0x3c2a52],[0x492642,0x602332],[0x662637,0x491c39]]
        }
        for layer in 0...2 {
            let dist: Float = [1400,850,550][layer]
            let height = heights[layer]
            var last: [V3] = []
            for i in -64...64 {
                let yaw = Float(i)*0.032
                let d = V3(sin(yaw),0,-cos(yaw))
                let e = V3(cos(yaw),0,sin(yaw))
                let wave = cos(yaw*16+Float(layer)*8 - 1.6) * 0.17
                let ridge = 0.095 * sin(yaw*67 + Float(layer))
                let bay: Float = world == .azure || world == .fjord ? 1 - 0.6*exp(-pow((yaw-0.75)/0.28, 2)) : 1
                let h = height*(rnd.between(0.76,1.02)+ridge+wave)*bay
                let mesa = world == .canyon || world == .dunes
                let y = mesa ? height*(0.78+0.28*sin(floorf(yaw*4)*4+Float(layer)))+h*0.14 : h
                let r = dist * rnd.between(0.97,1.035)
                let snow = min(y, height * rnd.between(0.56,0.85))
                let peak = d*r + up*(y+base)
                let line = d*(r-(y-snow)*0.72) + up*(snow+base) + e*rnd.between(-16,16)
                let mid = d*(r-y*0.64) + up*(y*0.3+base) + e*rnd.between(-22,22)
                let toe = d*(r-y*0.7) - up*15
                let colors = palette[layer]
                if let p = last.first {
                    let tint: UInt32 = layer == 0 ? (caps ?? rnd.pick(colors)) : rnd.pick(colors)
                    let face = rnd.pick(colors), foot = rnd.pick(colors)
                    if ultra {
                        // Break the silhouette into ridges with a shared edge
                        // down to the valley floor. Leave both endpoints fixed.
                        var detail = LandscapeRandom(i + layer*130)
                        var left = last
                        for k in 1...8 {
                            let t = Float(k)/8
                            let u = k == 8 ? 0 : sin(.pi*t)
                            let height = u * h * (mesa ? 0.045 : 0.15)
                            let lift = up * (height * detail.between(-0.74, 0.56))
                            let ridge = d * (u * dist * detail.between(-0.018, 0.022))
                            let top: V3 = mixPoint(p, peak, t) + lift + ridge
                            let cap: V3 = mixPoint(last[1], line, t) + lift*0.6 + ridge*1.1
                            let slope: V3 = mixPoint(last[2], mid, t) + lift*0.4 + ridge*1.2
                            let basePoint: V3 = mixPoint(last[3], toe, t) + ridge
                            let right = [top, cap, slope, basePoint]
                            m.quad(left[0],right[0],right[1],left[1],tint,up-d)
                            m.quad(left[1],right[1],right[2],left[2],face,up-d)
                            m.quad(left[2],right[2],right[3],left[3],foot,up-d)
                            left = right
                        }
                    } else {
                        m.quad(p,peak,line,last[1],tint,up-d)
                        m.quad(last[1],line,mid,last[2],face,up-d)
                        m.quad(last[2],mid,toe,last[3],foot,up-d)
                    }
                }
                last = [peak,line,mid,toe]
            }
        }
        return m
    }

    private static func mixPoint(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b-a)*t }
}

private extension WorldMesh {
    mutating func skyline(_ rnd: inout LandscapeRandom) {
        for layer in 0...2 {
            let distance: Float = 1100-Float(layer)*274
            for i in -60...60 {
                let yaw = Float(i)*0.038
                let x = V3(cos(yaw),0,sin(yaw))
                let h = rnd.between(0.10,0.52)*distance/(1+Float(layer)*0.68)
                let w = distance*rnd.between(0.033,0.063)
                let p = V3(sin(yaw),0,-cos(yaw))*distance
                let wall = rnd.pick([0x242968,0x25163e,0x202c52,0x4e2764])
                let light = rnd.pick([0xff31ec,0x8f76ff,0x46ffff,0xff715b])
                box(p+up*h*0.5,V3(w,h,w),wall,right:x)
                box(p+up*h,V3(w*1.03,1.9,w*1.03),light,right:x)
                if i.isMultiple(of:4) {
                    tube(p+up*h,p+up*h*1.20,1.23,light)
                    ball(p+up*h*1.20,V3(repeating:2.7),light,n:4,rings:2)
                }
            }
        }
    }

    mutating func volcano(_ world: RideWorld,_ rnd: inout LandscapeRandom) {
        let active = world == .ember
        let origin = V3(active ? 430 : -320,0,-1230)
        let h: Float = active ? 681 : 486
        let lava: UInt32 = active ? 0xff5d19 : 0xf5fcff
        let stone: [UInt32] = active ? [0x28142d,0x3f1e38,0x542a3c] : [0x486797,0x626796,0x4a5998]
        var last: [V3] = []
        for i in 0...52 {
            let t = Float(i%52)*Float.pi/26
            let d = V3(sin(t),0,cos(t))
            let peak = origin+up*h+d*92
            let shoulder = origin+up*h*0.78+d*rnd.between(215,258)
            let slope = origin+up*h*0.45+d*rnd.between(388,450)
            let toe = origin+d*750
            if !last.isEmpty {
                quad(last[0],peak,shoulder,last[1],active && i%3 != 0 ? rnd.pick(stone) : lava,up+d)
                quad(last[1],shoulder,slope,last[2],rnd.pick(stone),up+d)
                quad(last[2],slope,toe,last[3],rnd.pick(stone),up+d)
                if active && i%5 == 0 {
                    tube(peak,shoulder,7,lava)
                    tube(shoulder,slope,5,lava)
                }
            }
            last = [peak,shoulder,slope,toe]
        }
    }
}

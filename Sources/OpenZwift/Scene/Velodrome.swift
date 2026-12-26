import Foundation
import simd

/// An outdoor concrete oval inspired by Calgary's Glenmore Velodrome.
/// The league specifies 400 m and 29° banks (https://cbtl.ca/about-us/).
/// The transition lengths, straights and park are our own approximation.
enum Velodrome {
    // Start halfway down the home straight. Two 80 m straights and two
    // 120 m left turns, each with a 16 m linear curvature ramp at each end.
    // The integral of the normalized curvature per turn is 120 - 16 = 104.
    static func heading(_ distance: Double) -> Double {
        let half = floor(distance / 200)
        let s = max(0, min(120, distance - 200 * half - 40))
        let arc: Double
        if s < 16 { arc = s*s / 32 }
        else if s > 104 { arc = 104 - (120-s)*(120-s) / 32 }
        else { arc = s - 8 }
        return -.pi * (half + arc / 104)
    }

    /// The black measuring line stays level. Cross slope never enters
    /// grade, trainer resistance or ascent. Match the WebGL passing lanes.
    static func bank(_ road: RoadPoint) -> Float {
        let station = (road.phase * (200 / .pi)).truncatingRemainder(dividingBy: 200)
        let t = min(1, max(0, (min(station, 200-station) - 24) / 36))
        return (3 + 26 * t*t*(3-2*t)) * .pi / 180
    }

    static func surface(_ road: RoadPoint, _ across: Float) -> V3 {
        let angle = bank(road)
        return road.point(across * cos(angle), across * sin(angle))
    }

    static func segment(_ index: Int) -> (WorldMesh, Int) {
        let world = RideWorld.glenmore
        var mesh = WorldMesh()
        var rng = LandscapeRandom(index + 400)
        let start = index * Coast.block
        let blue: UInt32 = 0x1884cd, rail: UInt32 = 0x58bee9
        let grass: Float = Float(world.minElevation) - 1
        let concrete: [UInt32] = [0xc6c5bd,0xbfbfb9,0xcac9c2,0xc2c3be,0xc7c8c4]
        if index == 0 {
            // A single lawn beneath the bowl, with stripes in the infield.
            for i in -28..<28 {
                let z = Float(i*8)
                let tint: UInt32 = i.isMultiple(of:2) ? 0x84b54a : 0x8dbf50
                mesh.quad(V3(-260,grass,z),V3(260,grass,z),V3(260,grass,z+8),V3(-260,grass,z+8),tint)
            }
            // Painted turf faces the home stand.
            var middle = (world.sample(0).p + world.sample(200).p) * 0.5
            middle.y = grass + 0.025
            KitDecal.text("GLENMORE").draw(&mesh,color:0xe6f4ce,maxWidth:44,maxHeight:7,normal:up) { x,y in
                middle - south*x - east*y
            }
            KitDecal.text("CALGARY   /   400 M").draw(&mesh,color:0x427b44,maxWidth:28,maxHeight:2.5,normal:up) { x,y in
                middle - south*x + east*(6-y)
            }
        }
        // Adjacent strips share their vertices, including the painted lines.
        // Leave the apron clear of traffic, street furniture and road gates.
        for meter in start..<(start + Coast.block) {
            let a = world.sample(Float(meter)), b = world.sample(Float(meter + 1))
            let slab = concrete[(meter/5) % concrete.count]
            let strips: [(Float,UInt32)] = [
                (-0.20,0x55bcef), (-0.032,slab), (0.032,0x192331),
                (0.66,slab), (0.74,0xdb2542), (2.43,slab), (2.52,0x1558b6),
                (7.55,slab), (7.70,0xf5f2e7), (8,blue)
            ]
            var u = surface(a,-1), v = surface(b,-1)
            let inner = a.point(-3.8,-0.51), nextInner = b.point(-3.8,-0.51)
            mesh.quad(inner,nextInner,v,u,0x919999)
            mesh.quad(inner,nextInner,b.point(-4.3,-1),a.point(-4.3,-1),0x6da042)
            for (x,color) in strips {
                let p = surface(a,x), q = surface(b,x)
                mesh.quad(u,v,q,p,color)
                u = p
                v = q
            }
            mesh.quad(u,v,v+up*(grass-v.y),u+up*(grass-u.y),0x80969a,a.right)
            if meter.isMultiple(of:5) {
                let near = surface(a,-0.2) + up*0.003
                let far = surface(a,7.55) + up*0.003
                mesh.quad(near,far,far+a.forward*0.019,near+a.forward*0.019,0x8f9696)
            }
            // The finish stripe and the opposite flying-200 start are centred
            // exactly on the timing stations, both on straight concrete.
            if meter.isMultiple(of:200) {
                let low = surface(a,-0.2), high = surface(a,7.7)
                func stripe(_ half: Float, _ height: Float, _ ink: UInt32) {
                    let p = low + up*height, q = high + up*height, d = a.forward*half
                    mesh.quad(p-d,q-d,q+d,p+d,ink)
                }
                stripe(0.25,0.008,0xffffff)
                stripe(0.035,0.012,meter == 0 ? 0x151b29 : 0xe2253d)
            }
        }
        let shadowStart = mesh.vertices.count
        for meter in stride(from:start,to:start+Coast.block,by:2) {
            let r = world.sample(Float(meter)), q = world.sample(Float(meter+2))
            let p = surface(r,8), end = surface(q,8)
            mesh.tube(p,p+up*1.12,0.046,rail,n:5)
            mesh.tube(p+up*1.10,end+up*1.10,0.064,rail,n:6)
            mesh.tube(p+up*0.63,end+up*0.63,0.032,rail,n:4)
            mesh.quad(p,end,end+up*0.23,p+up*0.23,blue,-r.right)
            if meter.isMultiple(of:4) {
                let foot = r.point(rng.between(20,39),-1)
                if meter.isMultiple(of:12) { mesh.tree(foot,rng.between(9,17),&rng) }
                else { mesh.pine(foot,rng.between(8,21),&rng) }
            }
            if meter % 50 == 24 {
                let foot = r.point(16,-1), top = foot + up*17
                mesh.tube(foot,top,0.115,0x697f8a,n:7)
                mesh.box(top,V3(0.42,1.35,3.8),0x29435c,right:r.right)
                for i in -2...2 {
                    mesh.box(top-r.right*0.24+r.forward*(Float(i)*0.72),V3(0.12,1.05,0.6),0xfdf6d9,right:r.right)
                }
            }
            if meter.isMultiple(of:200) {
                markers(&mesh,r,meter == 0)
                stand(&mesh,r,&rng)
            }
        }
        return (mesh,shadowStart)
    }

    private static func markers(_ m: inout WorldMesh, _ r: RoadPoint, _ finish: Bool) {
        let navy: UInt32 = 0x102d49
        let post = r.point(-4.4,-1)
        m.tube(post,post+up*3.2,0.065,navy)
        let panel = post + up*2.7
        m.box(panel,V3(2.6,0.98,0.16),navy,right:r.right)
        m.box(panel+up*0.49,V3(2.6,0.10,0.17),0x25ec7c,right:r.right)
        KitDecal.text(finish ? "FINISH" : "200 m").draw(&m,color:0xffffff,
            maxWidth:2.24,maxHeight:0.62,normal:-r.forward) { x,y in
            panel + r.right*x + up*y - r.forward*0.085
        }
        // Infield timing hut with a glazed upper deck.
        guard finish else { return }
        let base = r.point(-10,-1) - r.forward*5
        m.box(base+up*1.3,V3(5,2.6,8),0xefe9d3,right:r.right)
        m.box(base+up*3.44,V3(4.7,1.68,7.7),0x25546a,right:r.right)
        for i in -2...2 {
            m.box(base+up*3.44+r.forward*(Float(i)*1.9),V3(4.82,1.68,0.13),0xf9f7ed,right:r.right)
        }
        m.box(base+up*4.36,V3(5.8,0.24,8.8),navy,right:r.right)
        m.box(base+up*2.62,V3(5.6,0.2,8.6),0xe74a36,right:r.right)
        m.box(base+up*1.14+r.right*2.51,V3(0.08,2.28,1.3),navy,right:r.right)
        for side: Float in [-1,1] {
            let window = base + r.forward*(side*2.38) + up*1.52
            m.box(window,V3(5.04,1.17,2.26),0x2d5366,right:r.right)
            m.box(window-up*0.6,V3(5.24,0.13,2.47),navy,right:r.right)
            m.box(base+up*1.52+r.forward*(side*4.02),V3(3.66,1.17,0.06),0x2d5366,right:r.right)
        }
        // Trackside team canopies, clear of the inner apron.
        for (station,tint) in [(12,UInt32(0xe74a36)),(20,0x147bab)] {
            let p = r.point(-11,-1) + r.forward*Float(station)
            let top = p + up*3.65
            var corners = [V3]()
            for (x,z): (Float,Float) in [(2.6,3),(-2.6,3),(-2.6,-3),(2.6,-3)] {
                let foot = p + r.right*x + r.forward*z
                m.tube(foot,foot+up*2.55,0.05,navy,n:5)
                corners.append(foot+up*2.55)
            }
            for i in corners.indices {
                let a = corners[i], b = corners[(i+1)%4]
                m.face(a,b,top,tint)
                m.quad(a,b,b-up*0.24,a-up*0.24,0xeef7fe,(a+b)*0.5-p-up*2.55)
            }
            m.box(p+up*0.83,V3(0.9,0.12,3.8),0xe5b78c,right:r.right)
            for sign: Float in [-1,1] {
                m.box(p+r.forward*(sign*1.56)+up*0.4,V3(0.7,0.8,0.16),navy,right:r.right)
            }
        }
    }

    private static func stand(_ m: inout WorldMesh, _ r: RoadPoint, _ rng: inout LandscapeRandom) {
        let base = r.point(9.4,-1)
        let navy: UInt32 = 0x164164
        let shirts: [UInt32] = [0xf6a039,0x3377da,0xe04436,0x445667,0xfaf4ee,0x45b5ba]
        for row in 0..<7 {
            let bench = base + r.right*(Float(row)*0.87) + up*(1.9+Float(row)*0.48)
            m.box(bench-up*0.88,V3(0.87,1.76,44),0x637b8a,right:r.right)
            m.box(bench,V3(0.88,0.15,44),0xe1b57c,right:r.right)
            for i in -22...22 where i % 8 != 0 && rng.next() < 0.41 {
                let p = bench + r.forward*(Float(i)*0.92)
                let shirt = rng.pick(shirts)
                let skin = rng.pick([0xbd7958,0xfab98d,0x855640])
                let shoulders = p+up*0.62-r.right*0.07
                m.solid(p+up*0.12,shoulders,shirt,[V3(0,0.14,0.16),V3(1,0.16,0.22),V3(1,0,0)],n:5,right:r.right)
                m.ball(shoulders+up*0.17,V3(0.125,0.16,0.13),skin,n:5,rings:3)
                for side: Float in [-1,1] {
                    let hip = p+r.forward*(side*0.11)+up*0.14
                    let knee = hip-r.right*0.48
                    m.tube(hip,knee,0.092,navy,n:4)
                    m.tube(knee,knee-up*0.39,0.076,navy,n:4)
                    let arm = shoulders+r.forward*(side*0.21)
                    let elbow = arm-up*0.29-r.right*0.08
                    m.tube(arm,elbow,0.076,shirt,n:4)
                    m.tube(elbow,knee+up*0.12,0.057,skin,n:4)
                }
            }
        }
        let fascia = base + up*7.4
        for i in -2...2 {
            let post = base+r.forward*Float(i*10)+r.right*5
            m.tube(post,post+up*7.3,0.115,navy)
        }
        m.box(fascia+r.right*2.9,V3(7.6,0.22,46),0x3394ba,right:r.right)
        let face = fascia - r.right*0.92
        m.box(face,V3(0.12,1.42,46),navy,right:r.right)
        KitDecal.text("GLENMORE").draw(&m,color:0xfff9ea,maxWidth:16,maxHeight:1.04,normal:-r.right) { x,y in
            face - r.forward*x + up*y - r.right*0.065
        }
    }
}

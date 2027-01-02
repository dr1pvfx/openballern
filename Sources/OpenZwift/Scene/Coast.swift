import simd
import Foundation

/// One repeatable kilometre marker every ten blocks. Scenery is keyed to the
/// block rather than the frame, so returning to a segment restores every tree.
enum Coast {
    static let block = 100
    static let lap = Int(RideRoute.length) / block

    private static func ground(_ r: RoadPoint, _ x: Float, world: RideWorld) -> V3 {
        var p = r.point(x)
        if x < -5 {
            let d = -x-5
            let slope: Float = 0.41 + 0.16 * sin(-r.phase * 51) + 0.22 * cos(r.phase * 20)
            p.y += d * slope + max(d - 10, 0) * 0.35
        } else if x > 5 {
            let roughness = sin(-r.phase*216) + cos(r.phase*369)
            p.y -= (x - 5) * 1.65 - min(x - 5,22)*0.14*roughness
        }
        // Keep the outside of tight bends from turning back on itself.
        if abs(x) > 40 {
            p += (world.terrainRight(r) - r.right) * (x - copysign(40, x))
        }
        return p
    }

    static func segment(_ index: Int, world: RideWorld = .azure) -> (WorldMesh, Int) {
        if let circuit = world.circuit { return GrandPrixScene.segment(index,circuit) }
        if let track = world.track { return RealScenerySnapshot.fallback(index,track:track) }
        let lap = Int(world.length) / block
        let local = (index % lap + lap) % lap
        if world == .glenmore { return Velodrome.segment(local) }
        // Repeat the exact mesh across the lap seam. Generating distant copies
        // in-place loses sub-millimetre detail to single-precision coordinates.
        if index != local {
            let (original, offset) = segment(local,world:world)
            var repeatBlock = original
            let lapDelta = world.sample(Float((index-local)*block)).p - world.sample(0).p
            for i in repeatBlock.vertices.indices {
                repeatBlock.vertices[i].x += lapDelta.x
                repeatBlock.vertices[i].y += lapDelta.y
                repeatBlock.vertices[i].z += lapDelta.z
            }
            return (repeatBlock, offset)
        }
        var rng = LandscapeRandom(local)
        var m = WorldMesh()
        m.vertices.reserveCapacity(84000)
        let start = Float(index * block)
        let colors = world.materials
        let road = colors.road, paint = colors.paint
        let edge = colors.shoulder
        // Reuse shared corners across adjoining strips and successive rows.
        // Each pair gives a strip's right edge and tint, starting at -190 m.
        let strips: [(x: Float, color: UInt32)] = [
            (-46, edge[0]), (-23, edge[1]), (-10, edge[2]), (-5, edge[3]),
            (-4.15, edge[4]), (-3.76, colors.gravel), (-3.50, road), (-3.37, paint),
            (-3.27, colors.track), (-2.71, road), (-2.15, colors.track), (-1.13, road),
            (-0.64, colors.track), (-0.07, road), (0.07, colors.center), (0.64, road),
            (1.13, colors.track), (2.15, road), (2.71, colors.track), (3.27, road),
            (3.37, colors.track), (3.50, paint), (3.76, road), (4.15, colors.gravel),
            (5, edge[5]), (8, edge[6]), (16, edge[7]), (29, edge[8]),
            (66, edge[9]), (190, edge[9]),
        ]
        func ground(_ r: RoadPoint, _ x: Float) -> V3 { Coast.ground(r, x, world: world) }
        let isCoast = world.scenery == .azure
        let count = isCoast ? strips.count - 1 : strips.count
        func sampleRow(_ row: inout [V3], at r: RoadPoint) {
            for i in row.indices {
                let x: Float = i == 0 ? -190 : strips[i-1].x
                row[i] = isCoast ? ground(r, x) : world.site(r, x)
            }
        }
        var previous = [V3](repeating: .zero, count: count + 1)
        var current = [V3](repeating: .zero, count: count + 1)
        sampleRow(&previous, at: world.sample(start))
        for slice in 0..<50 {
            let after = world.sample(start + Float(slice*2) + 2)
            sampleRow(&current, at: after)
            for i in 0..<count {
                let (hi,tint) = strips[i]
                let color = hi == 0.07 && slice % 4 != 0 ? road : tint
                m.quad(previous[i], previous[i+1], current[i+1], current[i], color)
            }
            swap(&previous, &current)
            for _ in 0..<9 {
                let x = rng.between(-3.3, 3.3)
                let p = after.point(x, 0.006) - after.forward * rng.between(0, 2)
                let d = after.forward * rng.between(0.02, 0.21)
                m.face(p, p + d, p + after.right * rng.between(0.01, 0.045), rng.pick([road+0x101010,road-0x0b0b0b]))
            }
            guard isCoast else { continue }
            // Paired tufts of tall meadow grass and tiny wildflowers.
            for x in [rng.between(-10, -5.3), rng.between(-6, -4.3), rng.between(4.21, 4.88)] {
                let p = ground(after, x) - up*0.08
                for _ in 0..<7 {
                    let center = p + after.forward*rng.between(-0.4,0.4)
                    let leaf = center + up*rng.between(0.18, 0.45) + east*rng.between(-0.12,0.12)
                    m.face(center, center + east*0.12, leaf, rng.pick([0xb4dc52,0x82bb3c,0x76ad3e]), south)
                    if rng.next() < 0.16 {
                        m.ball(leaf, V3(repeating:0.065), rng.pick([0xffc62c,0xfffcdd,0xff7541,0xf393cc]), n:4, rings:2)
                    }
                }
            }
        }
        let shadowStart = m.vertices.count
        for location in [world.sprintStart,world.sprintEnd] where Int(location)/block == local {
            m.sprintGate(world.sample(Float(location)),finish:location == world.sprintEnd)
        }
        if world.isFlat && local == 0 {
            m.lapGate(world.sample(0), accent: world.accent)
        }
        if !isCoast {
            world.populate(&m,local,&rng)
            return (m,shadowStart)
        }
        // Coast Curves passes through two fishing villages, forest,
        // exposed headlands and a final harbour on its way back to town.
        let sector = world == .coastStraight
            ? [0,0,1,1,3,6,2,2,5,4,4,1,6,6,3,4,7,5,5,0][local/10]
            : (local/10) % 8
        let coastal = local % 5 != 3
        let village = [0,2,5,7].contains(sector) && (local % 4 < 2 || sector == 5)
        let pineDensity: Float = [0.63,0.95,0.32,0.72,0.9,0.16,0.84,0.6][sector]
        for meter in stride(from: 0, to: block, by: 4) {
            let r = world.sample(start + Float(meter))
            if coastal {
                let wood = local % 3 == 2
                let h: Float = wood ? 0.68 : 0.6
                let p = r.point(4.40, h)
                let end = world.sample(start + Float(meter+4)).point(4.40, h)
                m.box(r.point(4.48, 0.35), V3(0.15, 0.85, 0.16), wood ? 0x946241 : 0x636c73, right: r.right)
                m.solid(p,end,wood ? 0xb47c4c : 0xc3c7c0, [.init(0,0.068,0.13), .init(1,0.068,0.13)], n: 6, right:r.right)
                if meter % 12 == 0 {
                    m.box(r.point(4.45,0.83),V3(0.14,0.19,0.16),0xff632d,right:r.right)
                }
            }
            if meter % 20 == 0 {
                for x: Float in (coastal ? [-4.26] : [-4.26, 4.45]) {
                    m.box(r.point(x,0.4), V3(0.15,0.88,0.18), 0xfffce9, right:r.right)
                    m.box(r.point(x,0.68), V3(0.154,0.23,0.187), 0x293449, right:r.right)
                    m.box(r.point(x,0.68)-r.forward*0.1, V3(0.09,0.1,0.02), 0xff9f37, right:r.right)
                }
            }
        }

        for _ in 0..<42 {
            let s = start + rng.next()*Float(block)
            let r = world.sample(s)
            let x = -rng.between(7.5, 44)
            let p = ground(r,x) - up
            if village && s-start < 54 && x > -21 { continue }
            let height = rng.between(5.2, 15.0)
            if rng.next() < pineDensity {
                m.pine(p, height, &rng)
            } else {
                m.tree(p,height*0.7, &rng)
            }
        }

        // Angular coastal outcrops and groups of firs break up long cliff faces.
        for _ in 0..<16 {
            let r = world.sample(start + rng.next()*Float(block))
            let x = rng.between(13,49)
            let width = rng.between(4,10)
            let color = rng.pick([0x8e8883,0x746e6b,0x948977,0xa69783])
            m.ball(ground(r,x), V3(width,width*1.1,width*1.7),color,n:7,rings:5)
            if rng.next() < 0.4 && local % 7 != 0 { m.pine(ground(r,9)-up*2, rng.between(6,12),&rng) }
        }
        for _ in 0..<18 {
            let r = world.sample(start + rng.next()*Float(block))
            let x = -rng.between(5.8, 10.1)
            let scale = rng.between(0.45,1.35)
            let rock = rng.next() < 0.44
            let color: UInt32 = rock ? rng.pick([0x93968d,0xc0ad98,0xb2a58d]) : rng.pick([0x77ae42,0x6dad39,0x489451])
            m.ball(ground(r,x), V3(scale,scale*0.8,scale*1.35), color, n:7, rings:5)
        }

        if village {
            let road = world.sample(start + 43)
            let site = ground(road,-14)
            m.house(site, road.right, &rng)
            m.tree(ground(road,-8.5)+road.forward*8, 8.5, &rng)
            m.pine(ground(road,-8.2)+road.forward*12, 9.5, &rng)
        }
        if local % 3 == 1 {
            for i in 0...3 {
                let r = world.sample(start + 12 + Float(i)*18)
                m.tree(r.point(5.8,-1.7), rng.between(6,11), &rng)
            }
        }
        if local % 10 == 0 && (!world.isFlat || local != 0) {
            m.gate(world.sample(start + 76))
        }
        if local % 10 == 0 || local % 10 == 5 {
            for j in 0..<4 {
                let r = world.sample(start + 13 + Float(j)*17)
                m.flag(r, side: -1, bright: j % 2 == 0)
                if local % 10 == 0 { m.flag(r, side: 1, bright: j % 2 != 0) }
            }
        }
        if sector == 3 || sector == 6 || (local == 1 || local == 2) {
            var balloon = world.sample(start + 77).point(rng.between(62,157))
            balloon.y += rng.between(18,56)
            m.balloon(balloon, &rng)
        }
        if world == .coastStraight ? [1,38,64,92,124,159,187].contains(local) : local % 7 == 0 {
            let r = world.sample(start + 116)
            var p = r.point(98)
            p.y = 0
            m.lighthouse(p, &rng)
        }
        if world == .coastStraight ? (sector == 5 || local % 6 == 0) : local % 2 == 0 {
            let r = world.sample(start + rng.between(40,100))
            var p = r.point(rng.between(95, 235))
            p.y = 0
            m.boat(p,&rng)
        }
        return (m,shadowStart)
    }
}

extension WorldMesh {
    mutating func pine(_ p: V3, _ height: Float, _ rnd: inout LandscapeRandom) {
        tube(p, p+up*height*0.6, height*0.026, 0x7d5343, n: 5)
        let width = height*rnd.between(0.16, 0.26)
        let dark: [UInt32] = [0x166758,0x236b57,0x285e55]
        let top: [UInt32] = [0x38975d,0x389265,0x4ea556]
        for j in 0...2 {
            let start: Float = 0.21 + 0.2 * Float(j)
            let w = width * (1 - 0.18*Float(j))
            let tint = j == 0 ? rnd.pick(dark) : (j == 1 ? 0x2a835a : rnd.pick(top))
            solid(p+up*(start*height),p+up*((start+0.39)*height),tint,
                  [.zero,V3(0,w,w),V3(1,0,0)],n:7)
        }
    }

    mutating func tree(_ p: V3, _ h: Float, _ rnd: inout LandscapeRandom) {
        let t = p + up*(0.62*h)
        tube(p,t, 0.04*h, 0x815846)
        let colors: [UInt32] = [0x66af3d,0x99bf3d,0x63ac4b,0x83bf44,0xd3c342]
        let tint = rnd.pick(colors)
        for i in 0...5 {
            let yaw = Float(i)*2.399
            let d = V3(sin(yaw),0,cos(yaw))
            let c = t + d*(i == 0 ? 0 : 0.17*h) + up*(i == 0 ? 0.21*h : rnd.between(-0.05,0.12)*h)
            tube(p+up*h*0.28,c,0.022*h,0x815846,n:5)
            let size = i == 0 ? 0.22 : rnd.between(0.15,0.215)
            ball(c,V3(size,size*1.14,size)*h,i%3 == 2 ? rnd.pick(colors) : tint,n:7,rings:5)
        }
    }

    mutating func house(_ p: V3, _ x: V3, _ rnd: inout LandscapeRandom) {
        let z = cross(x,up)
        let wall = rnd.pick([0xffe6bb,0xfff2d5,0xf7ba7a,0xffd789])
        let roof = rnd.pick([0xcc5032,0xdf5c35,0xdb6b49])
        box(p, V3(8, 10, 10),wall,right:x)
        for sign: Float in [-1,1] {
            let e = p+x*(4.7*sign)+up*4.84
            let r = p+up*7.7
            quad(e-z*5.57,e+z*5.57,r+z*5.57,r-z*5.57,roof)
            let edge = p+z*5*sign
            face(edge-x*4.4+up*4.98,edge+x*4.4+up*4.98,edge+up*7.7,wall,sign*z)
            let gable = edge + up*5.87 + z*(sign*0.04)
            box(gable,V3(0.91,1.21,0.13),0x305066,right:x)
            box(gable-up*0.62,V3(1.17,0.13,0.24),0xfff1de,right:x)
            for w: Float in [-1,1] {
                let sideWindow = edge + x*w*1.94 + up*3.47
                box(sideWindow,V3(1.48,1.82,0.08),0x385265,right:x)
                for q: Float in [-1,1] {
                    box(sideWindow+x*q*0.99,V3(0.41,1.82,0.115),0x327978,right:x)
                }
                box(sideWindow-up*0.92,V3(1.68,0.17,0.49),0xfff0d7,right:x)
                box(sideWindow+z*0.058*sign,V3(0.08,1.82,0.08),0xfff1dc,right:x)
            }
        }
        box(p + x*1.66 + up*6.38, V3(0.76,2.4,0.83),wall,right:x)
        for i in -1...1 {
            let align = p + x*4.05 + up*3.44
            let win = align + z*Float(i*3)
            box(win, V3(0.12,1.83,1.65),0x395366,right:x)
            for s: Float in [-1,1] {
                box(win+z*s*1.1,V3(0.13,1.83,0.5),0x277875,right:x)
            }
            box(win-up*0.93, V3(0.52,0.16,2),0xfff5dd,right:x)
        }
    }

    mutating func flag(_ r: RoadPoint, side: Float, bright: Bool) {
        let pole = r.point(4.24*side)
        let a = pole + up*4.26
        let outward = r.right * side
        let b = a + outward*0.77 - up*0.27
        tube(pole,a,0.032,0x253d55)
        let tint: UInt32 = bright ? 0xff5922 : 0x165773
        quad(a,b,b-up*2.74,a-up*3.26,tint,-r.forward)
        for j in 0...1 {
            let c = a - up*(0.86+Float(j)*0.43) - r.forward*0.02
            let corner = c + outward*0.76 + up*0.3
            quad(c,corner,corner-up*0.19,c-up*0.19,0xfff7dd,-r.forward)
        }
    }

    mutating func sprintGate(_ r: RoadPoint, finish: Bool) {
        let green: UInt32 = 0x25ec7c, dark: UInt32 = 0x086647, white: UInt32 = 0xf6ffe8
        let x = r.right, front = -r.forward
        for sign: Float in [-1,1] {
            let base = r.point(4.02*sign)
            box(base+up*2.6,V3(0.60,5.25,0.64),dark,right:x)
            box(base+up*2.56,V3(0.44,4.52,0.68),green,right:x)
            for i in 0...2 {
                let p = base+front*0.36+up*(2.15+Float(i)*0.43)
                for side: Float in [-1,1] {
                    let end = p+x*(side*0.24)-up*0.19
                    quad(p,end,end-up*0.13,p-up*0.13,white,front)
                }
            }
        }
        box(r.point(0,5.21),V3(8.82,1.10,0.75),green,right:x)
        box(r.point(0,5.17),V3(8.35,0.76,0.80),dark,right:x)
        for i in -12...12 {
            let center = r.point(Float(i)*0.31,5.17)+front*0.41
            if finish {
                let dy: Float = i.isMultiple(of:2) ? 0.16 : -0.16
                box(center+up*dy,V3(0.31,0.32,0.03),white,right:x)
            } else if i.isMultiple(of:2) {
                let top = center+up*0.26
                for sign: Float in [-1,1] {
                    let low = center+x*(sign*0.26)-up*0.06
                    quad(top,low,low-up*0.18,top-up*0.18,green,front)
                }
            }
        }
        for i in 0..<24 {
            let p = r.point(Float(i-12)*0.28,0.018)
            let a = p-front*0.27, b = p+front*0.27
            let side = x*0.28
            let bright = finish && i.isMultiple(of:2)
            quad(a,a+side,p+side,p,bright ? white : green)
            quad(p,p+side,b+side,b,finish && !bright ? white : green)
        }
    }

    mutating func lapGate(_ r: RoadPoint, accent: UInt32) {
        let dark: UInt32 = 0x142434, white: UInt32 = 0xfffdf5
        for sign: Float in [-1,1] {
            box(r.point(sign*4.05,2.7), V3(0.52,5.4,0.65), dark, right:r.right)
            box(r.point(sign*4.05,2.7), V3(0.56,3.8,0.69), accent, right:r.right)
        }
        box(r.point(0,5.4), V3(9,1.12,0.75), accent, right:r.right)
        for i in -12..<12 {
            for j in 0..<2 {
                let tint = (i+j).isMultiple(of:2) ? white : dark
                let x = (Float(i)+0.5)*0.28
                let y = (Float(j)-0.5)*0.32
                box(r.point(x,5.4+y), V3(0.28,0.32,0.78), tint, right:r.right)
                box(r.point(x,0.016)+r.forward*y, V3(0.28,0.012,0.32), tint, right:r.right)
            }
        }
    }

    mutating func gate(_ r: RoadPoint) {
        let x = r.right
        for j: Float in [-1,1] {
            let a = r.point(4.02*j, 2.45)
            box(a,V3(0.58,4.92,0.69),0x163951,right:x)
            box(a+up*1.68,V3(0.62,0.76,0.72),0xff632d,right:x)
            box(a-up*1.78,V3(0.85,1.4,0.82),0xf3ebd8,right:x)
        }
        box(r.point(0,5.17),V3(8.7,0.96,0.74),0xff6226,right:x)
        for i in -16...16 {
            let a = r.point(Float(i)*0.25,4.92 + Float(abs(i)%2)*0.25) - r.forward*0.38
            box(a,V3(0.25,0.25,0.04),0xfff4ce,right:x)
        }
    }

    mutating func lighthouse(_ p: V3, _ rnd: inout LandscapeRandom) {
        ball(p,V3(34,12,25),0x899093,n:10)
        ball(p+up*8,V3(22,5,17),0x93bd4d,n:8)
        for _ in 0...8 {
            let a = p + east*rnd.between(-33,33) + south*rnd.between(-20,25)
            ball(a, V3(6, rnd.between(1,7),7),0x818691,n:5,rings:3)
        }
        for i in 0...3 {
            let a = p + up*(11 + Float(i)*5.5)
            let w: Float = 4 - Float(i)*0.39
            solid(a,a+up*5.5, i % 2 == 0 ? 0xfff5d6 : 0xf45837,
                  [.init(0,w,w),.init(1,w-0.39,w-0.39)],n:12)
        }
        tube(p+up*33,p+up*34,3.8,0x25394b,n:12,caps:true)
        tube(p+up*34,p+up*37,2.3,0xffda73,n:10)
        for j in 0..<8 {
            let angle = Float(j) * .pi / 4
            let delta = V3(sin(angle),0,cos(angle))
            let win = p + delta*2.3
            tube(win+up*34,win+up*37,0.16,0x243b52,n:4)
            let balcony = p + delta*3.6
            tube(balcony+up*34,balcony+up*35,0.1,0x243b52,n:4)
        }
        tube(p+up*39,p+up*42,0.12,0x25394b)
        solid(p+up*37,p+up*40,0xcb3e26,[.zero,.init(0,3.5,3.5),.init(1,0,0)])
    }

    mutating func balloon(_ p: V3, _ rnd: inout LandscapeRandom) {
        let color = rnd.pick([0xed4836,0xff8824,0x218bbf,0xff5d34])
        let pale: UInt32 = 0xfff1c9
        solid(p,p+up*19,color,[V3(0,1.3,1.3),V3(0.28,5.2,5.2),V3(0.5,7.23,7.23)])
        solid(p,p+up*19,pale,[V3(0.5,7.23,7.23),V3(0.64,7.6,7.6)])
        solid(p,p+up*19,color,[V3(0.64,7.6,7.6),V3(0.84,6.43,6.43),V3(0.96,3.8,3.8),V3(1,0,0)])
        for side: Float in [-1,1] {
            tube(p+east*side,p+east*side-up*2.35,0.085,0x473634)
        }
        box(p-up*3,V3(2.5,1.8,2.1),0x935735)
    }

    mutating func boat(_ p: V3, _ rnd: inout LandscapeRandom) {
        let sail = rnd.pick([0xffb439,0xff663e,0xfff5e1])
        let d = V3(0.68,0,0.74)
        ball(p,V3(4,1.3,5.5),0x345875)
        tube(p,p+up*16,0.12,0x524953,n:4)
        face(p+up*16,p+up*2,p+up*2+d*6,0xfffaeb)
        face(p+up*14,p+up*2.3,p+up*2.3-d*4.8,sail)
    }
}

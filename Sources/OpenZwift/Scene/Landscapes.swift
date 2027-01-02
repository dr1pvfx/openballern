import Foundation
import simd

extension RideWorld {
    struct Materials {
        let road, track, paint, center, gravel: UInt32
        /// Five terrain bands on each verge, ordered from left to right.
        let shoulder: [UInt32]
    }

    var materials: Materials {
        switch scenery {
        case .azure, .real, .glenmore, .grandPrix:
            return Materials(road:0x686f7b,track:0x656c77,paint:0xfff9df,center:0xffe6a3,gravel:0xdac6a0,
                shoulder:[0x5b9768,0x80b255,0x92be4d,0xa2cc4c,0x9eca50,0xa1c953,0x84b547,0x729646,0x93867c,0x73787b])
        case .dunes:
            return Materials(road:0x81706b,track:0x786966,paint:0xfff8dd,center:0xffce42,gravel:0xe9b778,
                shoulder:[0xe6a24d,0xf5bd69,0xf8c978,0xffd686,0xf3cb87,0xffda96,0xffcd75,0xf5b251,0xec9751,0xf8ac58])
        case .fjord:
            return Materials(road:0x515e6b,track:0x4d5763,paint:0xd7e9ef,center:0xffcf48,gravel:0x9aa8a6,
                shoulder:[0x697683,0x748286,0x6a8e7c,0x71a879,0x88b95a,0x81b565,0x6e9a6d,0x638271,0x637787,0x506273])
        case .alpine:
            return Materials(road:0x687282,track:0x5e6876,paint:0xfff9d7,center:0xffd75a,gravel:0xa7acbe,
                shoulder:[0xbbcedf,0x96a6b8,0xe2f3ff,0xd1e8f4,0xf2fbff,0xf0faff,0xd5eafc,0xe4f0ff,0xa3bfd0,0x84a4c1])
        case .blossom:
            return Materials(road:0x716776,track:0x695f6e,paint:0xfff4dd,center:0xf9d259,gravel:0xdebaa5,
                shoulder:[0x718c70,0x96bf64,0xa5cc6f,0xc0d670,0xe8c698,0xf4c6a9,0xc8d675,0xaae06e,0x83a959,0x6cb081])
        case .canyon:
            return Materials(road:0x695958,track:0x605253,paint:0xffecc9,center:0xfcbb38,gravel:0xc08050,
                shoulder:[0xb44e37,0xc4663d,0xde8b46,0xf9b25d,0xe6a55a,0xe79a54,0xd98846,0xa34b2c,0x9d462d,0xe87f41])
        case .ember:
            return Materials(road:0x383748,track:0x31303c,paint:0xfd9653,center:0xff4a21,gravel:0x654453,
                shoulder:[0x562b40,0x603446,0x4c3a4d,0x3e3445,0x453747,0x573743,0x5e3846,0x472536,0xfa3d18,0x622b36])
        case .midnight:
            return Materials(road:0x222740,track:0x1a2038,paint:0x1cfdff,center:0xff46bd,gravel:0x3c4774,
                shoulder:[0x12162d,0x20243f,0x292b59,0x3d3f6b,0x9358fa,0x7358fa,0x393d6e,0x282f5d,0x202544,0x171731])
        }
    }

    /// Beyond the verge, follow the broad direction of the loop. A fixed
    /// eastward extension puts the cliffs across the road on the return leg.
    func terrainRight(_ r: RoadPoint) -> V3 {
        guard isFlat else { return east }
        let d = r.phase * (Float(length) / (2 * .pi))
        return normalize(cross(sample(d+150).p - sample(d-150).p, up))
    }

    /// The same height function positions the ground and the roots, footings
    /// and cliffs. All noise is periodic in route phase, including across zero.
    func site(_ r: RoadPoint,_ x: Float) -> V3 {
        var p = r.point(x)
        let d = abs(x)-5
        guard d > 0 else { return p }
        let sign: Float = x < 0 ? -1 : 1
        let t = r.phase*Float(Int(length)/1000)
        let wave = sin(t*5+sign*1.6)+0.4*cos(t*13-sign*1.3)
        switch scenery {
        case .azure, .real, .glenmore, .grandPrix: break
        case .dunes:
            let crest = sin(d*0.095 + t*8)*0.13
            p.y += min(d,60)*(0.16+wave*0.13+crest)
        case .fjord:
            p.y += x < 0 ? d*(1.15+wave*0.48) : -d*(1.85+wave*0.31)
        case .alpine:
            p.y += x < 0 ? d*(0.78+wave*0.36) : d*(-0.41+wave*0.29)
        case .blossom:
            p.y += d*(x < 0 ? 0.18+wave*0.1 : 0.04+wave*0.08)
        case .canyon:
            if x < 0 { p.y += d*(0.74+wave*0.31) }
            else { p.y += -min(27,d)*(1.55+wave*0.34)+max(0,d-38)*0.36 }
        case .ember:
            p.y += x < 0 ? d*(0.63+wave*0.25) : min(15,d)*(-0.49+wave*0.1)+max(0,d-19)*0.16
        case .midnight:
            p.y -= max(0,d-8)*0.19
        }
        if abs(x) > 40 { p += (terrainRight(r)-r.right)*(x-copysign(40,x)) }
        return p
    }

    func populate(_ m: inout WorldMesh,_ index: Int,_ rng: inout LandscapeRandom) {
        let start = Float(index*Coast.block)
        if scenery != .midnight {
            verges(&m,start,index,&rng)
            if index%10 == 0 && (!isFlat || index != 0) { m.gate(sample(start+76)) }
        }
        switch scenery {
        case .azure, .real, .glenmore, .grandPrix: break
        case .dunes: dunesScene(&m,start,index,&rng)
        case .fjord: fjordScene(&m,start,index,&rng)
        case .alpine: alpineScene(&m,start,index,&rng)
        case .blossom: blossomScene(&m,start,index,&rng)
        case .canyon: canyonScene(&m,start,index,&rng)
        case .ember: emberScene(&m,start,index,&rng)
        case .midnight: midnightScene(&m,start,index,&rng)
        }
    }

    private func verges(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let rail: UInt32?
        switch scenery {
        case .fjord: rail = 0xb9cbd8
        case .alpine: rail = 0x956447
        case .canyon: rail = 0xc98b57
        case .ember: rail = 0x374151
        default: rail = nil
        }
        for step in 0..<20 {
            let r = sample(start+Float(step*5))
            if let rail {
                let q = sample(start+Float(step*5+5))
                m.box(r.point(4.38,0.3),V3(0.17,0.96,0.17),rail,right:r.right)
                m.tube(r.point(4.38,0.7),q.point(4.38,0.7),0.10,rail,n:6)
                if scenery == .ember || scenery == .fjord {
                    let light: UInt32 = scenery == .ember ? 0xff6a00 : 0x95c6d3
                    m.tube(r.point(4.38,0.4),q.point(4.38,0.4),0.04,light,n:4)
                }
                if step.isMultiple(of:2) {
                    m.box(r.point(4.38,0.80),V3(0.17,0.14,0.18),0xff9642,right:r.right)
                }
            }
            if step.isMultiple(of:4) && scenery != .blossom {
                let h: Float = scenery == .alpine ? 1.7 : 0.64
                m.tube(r.point(-4.33),r.point(-4.33,h),0.063,0xffebcc,caps:true)
                m.tube(r.point(-4.33,h*0.63),r.point(-4.33,h*0.87),0.067,0xed4e2f)
            }
        }
        let vegetation: [UInt32]
        switch scenery {
        case .dunes: vegetation = [0x9e8d44,0xd2a54d,0xecba58]
        case .fjord: vegetation = [0x529e63,0x72a655,0x93c157]
        case .alpine: vegetation = [0xf3fcff,0xa9d0eb,0xd4e7fd]
        case .blossom: vegetation = [0xb4dc55,0x9bc644,0x6aad55]
        case .canyon: vegetation = [0xc1963d,0xecbb68,0x9e9c4a]
        case .ember: vegetation = [0x39263f,0xf86a10,0x6f3a43]
        default: return
        }
        for i in 0..<118 {
            let r = sample(start+rng.next()*100)
            let x = i%2 == 0 ? rng.between(-7.3,-4.29) : rng.between(4.35,5.23)
            let p = site(r,x)-up*0.04
            if scenery == .alpine || scenery == .ember {
                let size = rng.between(0.09,0.44)
                m.ball(p,V3(size,size*0.6,size*1.35),rng.pick(vegetation),n:5,rings:3)
            } else {
                for _ in 0...5 {
                    let leaf = p + up*rng.between(0.13,0.54) + east*rng.between(-0.28,0.28)
                    m.face(p-east*0.07,p+east*0.07,leaf,rng.pick(vegetation),south)
                }
            }
        }
    }
}

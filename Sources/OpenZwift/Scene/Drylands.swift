import Foundation
import simd

extension RideWorld {
    func dunesScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        for i in 0..<18 {
            let r = sample(start+rng.next()*100)
            let sign: Float = i%2 == 0 ? 1 : -1
            let w = rng.between(14,22)
            let x = sign*rng.between(w*1.6+10,92)
            let p = site(r,x)-up*5
            m.ball(p,V3(w,rng.between(7,21),w*1.6),rng.pick([0xffc15c,0xf6ac57,0xffcf79]),n:11,rings:5)
        }
        enum Stage { case dunes, oasis, fort, balloons }
        // Each stage covers a kilometre of Desert Drift.
        let stages: [Stage] = [
            .oasis, .dunes, .dunes, .fort, .oasis, .oasis, .balloons, .dunes, .fort, .dunes,
            .balloons, .oasis, .fort, .fort, .dunes, .oasis, .balloons, .dunes, .dunes, .oasis,
            .fort, .balloons, .oasis, .dunes, .dunes, .fort, .oasis, .dunes, .balloons, .balloons,
            .dunes, .oasis, .fort, .dunes, .balloons, .dunes, .oasis, .fort, .fort, .oasis
        ]
        let stage = self == .desertStraight ? stages[index/10] : nil
        let oasis = stage.map { $0 == .oasis || $0 == .fort } ?? (index%4 != 2)
        for i in 0..<(oasis ? 16 : 4) {
            let r = sample(start+rng.next()*100)
            let sign: Float = i%3 == 2 ? 1 : -1
            let h = rng.between(5.5,12)
            let p = site(r,sign*rng.between(6.7,14))-up*0.52
            let q = p+up*h+r.right*rng.between(-1.3,1.3)
            m.solid(p,q,0x985e38,[V3.zero,V3(0,0.44,0.44),V3(1,0.18,0.18)],n:7)
            for leaf in 0..<12 {
                let yaw = Float(leaf)*2.399
                let d = V3(sin(yaw),0,cos(yaw)), w = cross(d,up)*0.63
                let length = h*rng.between(0.35,0.52)
                let mid = q+d*(length*0.51)+up*rng.between(0.21,1.38)
                let tip = q+d*length+up*rng.between(-1.3,0.98)
                let tint = rng.pick([0x548443,0x8db348,0x498c52,0x768c37])
                for s: Float in [-1,1] {
                    let e = mid+s*w-up*0.31
                    m.face(q,mid,e,tint)
                    m.face(tip,mid,e,tint)
                }
            }
        }
        if stage.map({ $0 == .fort && index%3 == 0 }) ?? (index%5 == 0 || index%5 == 3) {
            let r = sample(start+50)
            let p = site(r,23)-up*3
            let x = r.right, z = cross(x,up)
            m.box(p+up*4,V3(11,10,26),0xdc9062,right:x)
            m.ball(p+up*9,V3(4.6,4.2,4.6),0x38afa9,n:18,rings:9)
            for sign: Float in [-1,1] {
                let tower = p+z*sign*12
                m.box(tower+up*6,V3(7,16,7),0xf6b473,right:x)
                m.box(tower+up*13,V3(7.7,0.63,7.7),0xffcf99,right:x)
                for k in -2...2 {
                    m.box(tower+up*14+x*3+z*Float(k)*1.4,V3(1,1.2,0.78),0xffcc88,right:x)
                    m.box(tower+up*14-x*3+z*Float(k)*1.4,V3(1,1.2,0.78),0xffcc88,right:x)
                }
            }
            for j in -2...2 {
                let door = p+z*Float(j)*3-x*5.52+up*4.86
                m.box(door,V3(0.12,3,1.9),0x4e3a4b,right:x)
                m.ball(door+up*1.5,V3(0.12,1.32,0.95),0x4e3a4b,n:8)
            }
        }
        if stage.map({ $0 == .balloons && index%2 == 0 }) ?? (index%4 == 2) {
            m.balloon(sample(start+85).point(55,29),&rng)
        }
    }

    func canyonScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let open = self == .copperFlats
            ? [1,2,5,8,9,10,14,16,17,21,23].contains(index/10) : index%6 >= 4
        for i in 0..<(open ? 11 : 23) {
            let r = sample(start+rng.next()*100)
            let close = i < (open ? 7 : 13)
            let x = close ? -rng.between(16,46) : rng.between(43,94)
            let w = close ? rng.between(4,8) : rng.between(8,19)
            let h = close ? rng.between(15,46) : rng.between(54,130)
            let base = site(r,x)-up*w*1.5
            let stripe: [UInt32] = [0x9d3f27,0xd55930,0xffaf63,0xca4f29,0xf28246,0x87372c,0xd2532d]
            let radii: [Float] = [1.32,1,1,0.74,0.92,0.84,0.95,0.83]
            let levels: [Float] = [0,0.33,0.46,0.53,0.73,0.85,0.90,1]
            for j in 0..<7 {
                let a = radii[j]*w, b = radii[j+1]*w
                let lo = base+up*h*levels[j], hi = base+up*h*levels[j+1]
                var rings = [V3(0,a,a*1.4),V3(1,b,b*1.4)]
                if j == 6 { rings.append(V3(1,0,0)) }
                m.solid(lo,hi,stripe[j],rings,n:7,right:r.right)
            }
        }
        for i in 0..<(index%3 == 2 ? 6 : 16) {
            let r = sample(start+rng.next()*100)
            let x: Float = i%3 == 0 ? 5.3 : -rng.between(6.6,13)
            let p = site(r,x)-up*0.35
            let h = rng.between(1.65,5.1)
            let cactus = rng.pick([0x327757,0x45875e,0x4e8d55])
            m.tube(p,p+up*h,0.19,cactus,n:8,caps:true)
            for sign: Float in [-1,1] {
                let q = p+up*h*rng.between(0.28,0.57)
                let tip = q+r.right*sign*0.68+up*0.23
                m.tube(q,tip,0.15,cactus)
                m.tube(tip-up*0.08,tip+up*h*0.33,0.14,cactus,caps:true)
                if i%4 == 0 { m.ball(tip+up*h*0.33,V3(repeating:0.14),0xff5461,n:5,rings:3) }
            }
        }
        if self == .copperFlats ? !open && index%7 == 0 : index%4 == 0 {
            let r = sample(start+38)
            let p = r.point(0,-6)
            for j in 0..<14 {
                let a = Float(j)*Float.pi/14, b = Float(j+1)*Float.pi/14
                let lo = p+r.right*cos(a)*15+up*sin(a)*24
                let hi = p+r.right*cos(b)*15+up*sin(b)*24
                m.tube(lo,hi,4.2,0xde6635,n:7)
                m.ball(lo,V3(4.2,4.25,4.45),0xd55e30,n:8,rings:5)
            }
        }
    }

    func emberScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let flow = self == .lavaFlow
            ? [0,3,4,6,9,10,13].contains(index/10) : index%5 == 3 || index%5 == 4
        for i in 0..<(flow ? 46 : 86) {
            let r = sample(start+rng.next()*100)
            if flow && i%3 == 0 { continue }
            let x = i%3 == 0 ? rng.between(36,61) : -rng.between(8.7,37)
            let p = site(r,x)
            let w = rng.between(0.7,min(abs(x)*0.15,4.7))
            let h = w*rng.between(2.4,6.8)
            let rock = rng.pick([0x39263e,0x472e43,0x251d31,0x564350])
            let top = p+up*h+east*rng.between(-1.8,1.8)
            m.solid(p-up*w*1.6,top,rock,[V3(0,w,w),V3(1,w*0.76,w*0.76),V3(1,0,0)],n:6)
            if i%5 == 0 {
                let a = top-up*h*0.18
                m.tube(a,top,w*0.79,0xff5514,n:6,caps:true)
            }
        }
        for i in 0..<(self == .lavaFlow && !flow ? 8 : 64) {
            let r = sample(start+rng.next()*100)
            let x = rng.between(17,26)
            // Interpolate across the planar lava band to keep the brighter
            // flows and floating fragments in contact with its surface.
            let p = mix(site(r,16),site(r,29),t:V3(repeating:(x-16)/13))
            if i.isMultiple(of:3) {
                let w = rng.between(0.7,1.8)
                m.ball(p,V3(w,w*0.81,w*1.21),0x432139,n:6,rings:4)
            } else {
                m.ball(p+up*0.24,V3(0.48,0.24,rng.between(1,8)),0xffaa26,n:6,rings:3)
            }
        }
        for i in 0..<26 {
            let r = sample(start+Float(i)*3.8)
            let x = i.isMultiple(of:2) ? rng.between(6,10) : -rng.between(6,10)
            let p = site(r,x)-up*0.24
            let h = rng.between(0.8,3.8)
            m.solid(p,p+up*h+east*(h*0.28),i%4 == 0 ? 0xff7532 : 0x7d3850,
                    [V3(0,0.44,0.44),V3(0.79,0.35,0.35),V3(1,0,0)],n:5)
        }
    }
}

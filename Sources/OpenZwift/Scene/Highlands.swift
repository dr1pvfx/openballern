import Foundation
import simd

extension RideWorld {
    func fjordScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let falls = (14...22).contains(index) || (63...74).contains(index)
        let harbour = (32...42).contains(index) || (88...97).contains(index)
        for _ in 0..<(self == .polarStraight && harbour ? 9 : 38) {
            let r = sample(start+rng.next()*100)
            let x = -rng.between(7.5,35)
            let p = site(r,x)-up*2
            m.pine(p,rng.between(7,18),&rng)
        }
        for i in 0..<14 {
            let r = sample(start+rng.next()*100)
            let x = i%2 == 0 ? -rng.between(15,35) : rng.between(12,46)
            let w = rng.between(2.4,6.8)
            m.ball(site(r,x),V3(w,w*2.7,w*1.5),rng.pick([0x586673,0x617381,0x84919d]),n:7,rings:5)
        }
        if self == .polarStraight ? falls && index.isMultiple(of:2) : index%5 == 0 || index%5 == 3 {
            let r = sample(start+44), x = r.right, z = cross(x,up)
            let p = r.point(-20)
            m.box(p+up*17,V3(12,45,19),0x526372,right:x)
            m.box(p+up*39,V3(13,2.1,19.4),0xd6f3ff,right:x)
            for i in -5...5 {
                let a = p+x*5.4+up*40.2+z*Float(i)*0.82
                let b = p+x*10+up*3.1+z*Float(i)*0.85
                let mid = a+x*2.5-up*2
                let water: UInt32 = i%3 == 0 ? 0x9be8f9 : 0xe7fcff
                m.tube(a,mid,0.64,water)
                m.tube(mid,b,0.64,water)
                m.ball(b,V3(2.1,rng.between(0.8,2.7),1.1),0xd4f3fc,n:6,rings:3)
            }
        }
        // Low offshore islands frame the boathouses and sailboats.
        guard self == .polarStraight ? harbour || index%7 == 1 : index%3 != 2 else { return }
        let r = sample(start+64)
        var island = r.point(98)
        island.y = 0
        m.ball(island,V3(36,8,41),0x69848b,n:12,rings:6)
        m.ball(island+up*5,V3(29,4,36),0x639465,n:12)
        if index.isMultiple(of:2) {
            for k in -1...1 {
                let p = island+up*7+south*Float(k*15)
                m.cabin(p,east,tint:k == 0 ? 0xe2a049 : 0xca433a)
            }
        } else {
            for _ in 0..<12 {
                let p = island+up*6+south*rng.between(-19,19)+east*rng.between(-13,13)
                m.pine(p,rng.between(8,16),&rng)
            }
        }
        var boat = r.point(72) + (self == .polarStraight ? -r.forward : south)*55
        boat.y = 0
        m.boat(boat,&rng)
    }

    func alpineScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let resort = (10...18).contains(index) || (54...62).contains(index)
        let crossing = self == .snowline ? resort && index%3 == 0 : index%7 == 0 || index%7 == 3
        let highPass = self == .snowline ? (26...48).contains(index) : sample(start).p.y > 320
        for i in 0..<(highPass ? 16 : 44) {
            let meter = rng.next()*100
            let r = sample(start+meter)
            let sign: Float = i%3 == 0 ? 1 : -1
            if crossing && (abs(meter-58) < 11 || (sign > 0 && meter < 58)) { continue }
            let x = sign*rng.between(7,38)
            let p = site(r,x)-up*1.3
            if index%5 == 3 && sign > 0 { continue }
            let h = rng.between(6.7,18)
            m.tube(p,p+up*h*0.59,0.23,0x584543)
            for k in 0...2 {
                let radius = h*(0.22-Float(k)*0.04)
                let lo = p+up*h*(0.24+Float(k)*0.19)
                let hi = lo+up*h*0.41
                m.solid(lo,hi,0x23505c,[V3.zero,V3(0,radius,radius),V3(1,0,0)],n:7)
                m.solid(lo+up*h*0.071,hi+up*0.25,0xe4f7ff,
                        [V3.zero,V3(0,radius*0.96,radius*0.96),V3(1,0,0)],n:7)
            }
        }
        if index%3 == 1 && !crossing && (self != .snowline || resort) { m.cabin(site(sample(start+48),-14),sample(start+48).right,tint:0x995039) }
        if crossing {
            let r = sample(start+58)
            let a = r.point(-19,21), b = r.point(24,10)
            for anchor in [a,b] {
                m.tube(anchor-up*36,anchor,0.53,0x647481,n:8)
                m.tube(anchor-r.forward*3,anchor+r.forward*3,0.27,0x394252)
            }
            for sign: Float in [-1,1] {
                let d = r.forward*sign*2
                m.tube(a+d,b+d,0.061,0x2a3346)
                let roof = a+d+(b-a)*(sign > 0 ? 0.39 : 0.69)
                m.tube(roof,roof-up*1.26,0.1,0x394252)
                m.box(roof-up*2.72,V3(3.21,3.3,2.33),0xe64431,right:r.right)
                m.box(roof-up*2.36,V3(3.32,1.63,2.44),0x155579,right:r.right)
                m.box(roof-up*2.36,V3(0.17,1.65,2.52),0x262946,right:r.right)
            }
        }
    }
}

private extension WorldMesh {
    mutating func cabin(_ p: V3,_ x: V3,tint: UInt32) {
        let z = cross(x,up)
        box(p,V3(8,10,10),tint,right:x)
        for sign: Float in [-1,1] {
            let edge = p+z*sign*5
            let eave = p+x*sign*5+up*4.74
            let ridge = p+up*8.6
            face(edge-x*4.2+up*4.93,edge+x*4.2+up*4.93,edge+up*8.6,tint,sign*z)
            quad(eave-z*6,eave+z*6,ridge+z*6,ridge-z*6,0xe5f2ff)
            tube(eave-z*6,eave+z*6,0.21,0x392b32)
            for i in -1...1 {
                let win = p+up*3+x*sign*4.03+z*Float(i*3)
                box(win,V3(0.19,2.2,1.74),0xfff5e1,right:x)
                box(win,V3(0.23,1.85,1.39),0x37536e,right:x)
                box(win,V3(0.27,1.86,0.11),0xfff5e1,right:x)
            }
        }
        box(p+up*7.9+x*2.3,V3(0.72,3.35,0.86),0x814031,right:x)
    }
}

import Foundation
import simd

extension RideWorld {
    func blossomScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let pink: [UInt32] = [0xffc7d9,0xffd5e0,0xffa4c3,0xffaac6,0xff85b0,0xffeded]
        // Petal Path opens out into a temple garden between two blossom groves.
        let garden = (9...16).contains(index) || (24...26).contains(index)
        let grove = self == .petalPath ? !garden : index%7 != 3 && index%7 != 6
        for i in 0..<18 {
            let r = sample(start + Float(i)*5.45+rng.between(1,3))
            let sign: Float = i.isMultiple(of:2) ? -1 : 1
            if !grove && sign > 0 { continue }
            let x = sign*rng.between(6.6,9.3)
            let h = rng.between(5.1,8.5)
            let base = site(r,x)-up*0.52
            let fork = base+up*h*0.46+r.right*sign*0.45
            m.tube(base,fork,h*0.047,0x68444a,n:7)
            let petal = rng.pick(pink)
            for k in 0...6 {
                let yaw = Float(k)*2.399
                let d = V3(sin(yaw),0,cos(yaw))
                let c = fork+d*h*(k == 0 ? 0 : 0.30)+up*h*(k == 0 ? 0.54 : rng.between(0.18,0.42))
                m.tube(fork,c,h*0.017,0x603e42,n:5)
                let size = h*rng.between(0.23,0.37)
                m.ball(c,V3(size,size*0.71,size),k%3 == 0 ? rng.pick(pink) : petal,n:8,rings:5)
            }
            for _ in 0..<28 {
                let p = r.point(sign*rng.between(2.0,4.2),0.018)+r.forward*rng.between(-3,3)
                let d = r.right*rng.between(0.025,0.10)
                m.face(p-d,p+d,p+r.forward*0.13,rng.pick(pink))
            }
        }
        // Stone lanterns and a vermilion gate mark the shrine approach.
        for j in 0..<10 {
            let r = sample(start+4+Float(j*10))
            let p = r.point(-4.76)
            m.tube(p,p+up*1.16,0.12,0x657077,n:6)
            m.box(p+up*1.15,V3(0.65,0.13,0.65),0x526167,right:r.right)
            m.box(p+up*1.45,V3(0.44,0.54,0.44),0xffbf55,right:r.right)
            m.solid(p+up*1.71,p+up*2.08,0x394554,[V3(0,0.6,0.6),V3(1,0,0)],n:4)
        }
        if self == .petalPath ? [3,8,9,10,16,24,27].contains(index) : index%3 == 0 || index%5 == 4 {
            let r = sample(start+36)
            for sign: Float in [-1,1] {
                let p = r.point(sign*4.12)
                m.tube(p,p+up*7.5,0.31,0xec452a,n:10)
                m.tube(p,p+up*0.86,0.4,0x312c41,n:10)
                m.box(p+up*6.86,V3(0.96,0.48,0.9),0xd03319,right:r.right)
                m.ball(p+up*4.91-r.right*sign*0.89,V3(0.35,0.57,0.35),0xff8151,n:8)
            }
            m.box(r.point(0,5.75),V3(11.4,0.54,0.58),0xe23a21,right:r.right)
            m.box(r.point(0,7.36),V3(12.1,0.68,0.88),0xf34a1f,right:r.right)
            m.box(r.point(0,7.76),V3(12.5,0.27,1.18),0x241e31,right:r.right)
            m.box(r.point(0,6.42),V3(0.86,1.55,0.84),0x292235,right:r.right)
        }
        if self == .petalPath ? [1,10,13,16,25].contains(index) : index%5 == 0 || !grove {
            let r = sample(start+51)
            let base = site(r,25)-up*2
            let x = r.right, z = cross(x,up)
            for tier in 0..<5 {
                let p = base+up*Float(tier*4)
                let w = 6.5-Float(tier)*0.82
                m.box(p+up*1.52,V3(w*1.5,3.8,w*1.5),0xffe6ce,right:x)
                for side: Float in [-1,1] {
                    m.box(p+x*side*w*0.73+up*1.68,V3(0.38,3.7,w*1.56),0xdb3c1f,right:x)
                    m.box(p+z*side*w*0.76+up*1.53,V3(w*1.52,0.61,0.27),0xb22d17,right:x)
                }
                m.solid(p+up*3.1,p+up*5.2,0x284553,
                     [V3(0,1.68*w,1.68*w),V3(0.2,1.33*w,1.33*w),V3(1,0.72*w,0.72*w)],n:4,right:normalize(x+z))
            }
            m.tube(base+up*20,base+up*25,0.23,0xd19332)
            m.ball(base+up*25,V3(repeating:0.62),0xffae47)
        }
    }

    func midnightScene(_ m: inout WorldMesh,_ start: Float,_ index: Int,_ rng: inout LandscapeRandom) {
        let neon: [UInt32] = [0x1afafa,0xff48c8,0xff8041,0x906aff,0x12d6ff]
        for sign: Float in [-1,1] {
            for j in 0..<10 {
                let r = sample(start+Float(j*10)), q = sample(start+Float(j*10+10))
                let p = r.point(4.41*sign)
                let color = neon[(index+j/5)%neon.count]
                m.tube(p+up*0.51,q.point(4.41*sign,0.51),0.06,color,n:5)
                m.box(p+up*0.28,V3(0.24,0.72,0.24),0x1c2046,right:r.right)
                if j%3 == 1 {
                    let top = p+up*6.84
                    let end = top-r.right*(sign*2.28)+up*0.62
                    m.tube(p,top,0.14,0x223356,n:7)
                    m.tube(top,end,0.14,0x263957,n:7)
                    m.tube(top-up*0.15,end-up*0.15,0.08,0x72ffff,n:6)
                    m.tube(p+up*1.8,p+up*6.32,0.16,color,n:6)
                }
            }
            // Alternating gaps between blocks expose the distant skyline
            // and break up the fully enclosed light tunnels.
            let waterfront = self == .neonStraight
                ? (sign > 0 ? (6...16).contains(index) || (32...38).contains(index) : (19...24).contains(index))
                : (sign > 0 ? index%6 < 2 : index%6 == 4)
            for j in 0..<9 {
                let near = j<5
                if waterfront && near { continue }
                let s = near ? Float(j*20+10) : Float((j-5)*25+15)
                let r = sample(start+s)
                let p = site(r,sign*(near ? 16 : (waterfront ? 89 : 43)))
                let x = r.right, z = cross(x,up)
                let width: Float = near ? 13 : 21
                let height = near ? rng.between(14,44) : (waterfront ? rng.between(15,35) : rng.between(55,124))
                let wall = rng.pick([0x161636,0x131936,0x292c50,0x25204a])
                let light = rng.pick(neon)
                m.box(p+up*(height*0.5-2),V3(width,height+6,width),wall,right:x)
                let facade = p-x*(width*0.505*sign)
                let front = p+z*width*0.505
                for level in 1...Int(height/3.2) {
                    let y = up*(Float(level)*3.2)
                    let tint = level%4 == 0 ? light : rng.pick([0x6256b1,0x376aad,0x6750ae,0x4188b4])
                    m.box(facade+y,V3(0.07,0.61,width*0.87),tint,right:x)
                    m.box(front+y,V3(width*0.82,0.61,0.08),tint,right:x)
                }
                for k in -2...2 {
                    let offset = Float(k)*width/5
                    let y = up*(height*0.5)
                    m.box(facade+z*offset+y,V3(0.18,height,0.71),wall,right:x)
                    m.box(front+x*offset+y,V3(0.73,height,0.18),wall,right:x)
                }
                m.box(p+up*(height+0.9),V3(width+0.4,0.41,width+0.4),light,right:x)
                m.box(p+up*(height+1.74),V3(width*0.57,2.1,width*0.72),wall,right:x)
                if near && !j.isMultiple(of:2) {
                    let signboard = facade-x*(sign*0.32)+up*5.6
                    m.box(signboard,V3(0.61,6.2,8.4),light,right:x)
                    m.box(signboard-x*(sign*0.27),V3(0.21,5.7,7.9),0x281b42,right:x)
                    for k in -1...1 {
                        let corner = signboard-x*(sign*0.48)+z*(Float(k)*2.24-0.8)
                        for side: Float in [-1,1] {
                            let end = corner+z*1.52+up*side*1.78
                            m.tube(corner,end,0.19,light,n:4)
                        }
                    }
                }
            }
        }
        let tunnel = (2...5).contains(index) || (26...30).contains(index) || (46...49).contains(index)
        if self == .neonStraight ? tunnel : index%4 == 0 || index%5 == 3 {
            for j in 0...3 {
                let r = sample(start+13+Float(j*8))
                for side: Float in [-1,1] {
                    let a = r.point(5.4*side), b = r.point(4.08*side,7.95)
                    m.tube(a,b,0.2,0x241e4c)
                    m.tube(a-r.forward*0.2,b-r.forward*0.2,0.063,neon[j])
                }
                m.tube(r.point(-4.16,7.95),r.point(4.16,7.95),0.23,neon[j])
            }
        }
    }
}

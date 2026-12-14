import Foundation
import simd

extension BikeMesh {
    /// Faceplate fasteners, steerer compression cap and its recessed socket.
    static func stemHardware(_ m: inout WorldMesh, base: V3, bar: V3, integrated: Bool) {
        let cap = base+up*0.019
        m.tube(cap,cap+up*0.003,0.020,rubber,n:12,caps:true)
        m.tube(cap+up*0.003,cap+up*0.004,0.0065,silver,n:8,caps:true)
        m.tube(cap+up*0.004,cap+up*0.0045,0.0036,rubber,n:6,caps:true)
        guard !integrated else { return }
        for side: Float in [-1,1] {
            let mount = bar + east*side*0.016 - south*0.014
            m.tube(mount-up*0.017,mount+up*0.017,0.007,graphite,n:6,caps:true)
            for sign: Float in [-1,1] {
                let p = mount + up*sign*0.012
                m.tube(p,p-south*0.010,0.004,silver,n:6,caps:true)
            }
        }
        m.tube(base-east*0.022+south*0.012,base+east*0.022+south*0.012,0.004,silver,n:6,caps:true)
    }

    /// The bevel, lens, bezel and navigation graphic share one tilted plane.
    /// No simulated metric values are printed on the accessory.
    static func headUnit(_ m: inout WorldMesh, bar: V3, indoor: Bool, kind: String?) {
        let w,h: Float
        let paper, ink, path: UInt32
        switch kind {
        case "Nimvale Mono": (w,h,paper,ink,path) = (0.054,0.092,0xc0ccd3,rubber,0x405e60)
        case "Cartovale Color": (w,h,paper,ink,path) = (0.066,0.102,0x203c5a,0xd7e9f9,0x52cbe9)
        case "Navirun Tour": (w,h,paper,ink,path) = (0.062,0.108,0xaed3b2,0x223547,0x376bdf)
        default: (w,h,paper,ink,path) = (0.056,0.085,0x95c6b5,0x202c38,0x2260ad)
        }
        let center = bar - south*(0.030+h*0.5) + up*(indoor ? 0.109 : 0.026)
        let normal = normalize(up+south*0.24)
        let forward = cross(normal,east)
        func point(_ x: Float,_ y: Float,_ z: Float = 0) -> V3 {
            center + east*(x*w) + forward*(y*h) + normal*z
        }
        let foot = center-normal*0.014
        line(&m,[bar,bar+east*0.026-up*0.005,foot+east*0.018,foot],0.007,graphite)
        m.tube(foot-normal*0.003,foot+normal*0.008,0.017,rubber,n:10,caps:true)
        let bevel: [(Float,Float)] = [(-0.4,-0.5),(0.4,-0.5),(0.5,-0.43),(0.5,0.43),
                                      (0.4,0.5),(-0.4,0.5),(-0.5,0.43),(-0.5,-0.43)]
        for i in bevel.indices {
            let a = bevel[i], b = bevel[(i+1)%bevel.count]
            func rim(_ xy: (Float,Float),_ z: Float,_ scale: Float) -> V3 {
                point(xy.0*scale,xy.1*scale,z)
            }
            let p = rim(a,0.010,0.94), q = rim(b,0.010,0.94)
            let edge = (p+q)*0.5-center
            m.face(p,q,center+normal*0.010,rubber,normal)
            m.quad(p,q,rim(b,0.006,1),rim(a,0.006,1),0x445161,edge)
            m.quad(rim(a,0.006,1),rim(b,0.006,1),rim(b,-0.009,0.94),rim(a,-0.009,0.94),rubber,edge)
            m.face(rim(a,-0.009,0.94),rim(b,-0.009,0.94),center-normal*0.009,graphite,-normal)
        }
        func panel(_ x: Float,_ y: Float,_ dx: Float,_ dy: Float,_ z: Float,_ color: UInt32) {
            m.quad(point(x,y,z),point(x+dx,y,z),point(x+dx,y+dy,z),point(x,y+dy,z),color,normal)
        }
        panel(-0.411,-0.352,0.822,0.768,0.0105,paper)
        panel(-0.410,0.315,0.82,0.101,0.0109,ink)
        for i in 0..<4 {
            panel(0.13+Float(i)*0.064,0.334,0.04,0.018+Float(i)*0.014,0.0113,paper)
        }
        let route = [point(-0.35,-0.13),point(0.17,-0.05),point(-0.18,0.14),point(0.31,0.27)]
        for (a,b) in zip(route,route.dropFirst()) {
            let t = normalize(cross(b-a,normal))*0.0023
            let z = normal*0.0111
            m.quad(a+z-t,b+z-t,b+z+t,a+z+t,path,normal)
        }
        m.face(point(-0.11,-0.08,0.0116),point(0.03,-0.077,0.0116),point(-0.053,0.037,0.0116),0xfe502d,normal)
        for (i,y) in [Float(0.066),0.105,0.07,0.046,0.084,0.135,0.09,0.059].enumerated() {
            panel(-0.38+Float(i)*0.095,-0.316,0.078,y,0.011,ink)
        }
        for i in -1...1 {
            panel(Float(i)*0.24-0.085,-0.44,0.17,0.049,0.011,i == -1 ? 0xff9827 : silver)
        }
    }

    /// Flared brake blades outside, a shorter independent shift paddle
    /// inside, and a raised thumb switch on the Italian-style hood.
    static func controls(_ m: inout WorldMesh, kit: RiderKit, cosmetics: BikeCosmetics, grip: V3, side x: V3,
                         cover: UInt32, blade: UInt32) {
        let shift = kit.designerGroupset?.shift
        let wireless = shift == .wireless
        let thumb = shift?.hasThumbPaddle == true
        let retro = kit.model == .retro
        let hood = grip - south*(wireless ? 0.024 : 0.018) + up*(wireless ? 0.047 : 0.036)
        let bottom = grip - up*0.041
        m.solid(bottom,hood,cover,[V3(0,0.016,0.012),V3(0.34,0.022,0.031),
                                  V3(0.69,0.019,0.025),V3(0.96,0.018,0.019),V3(1.09,0.012,0.013),V3(1.12,0,0)],n:10)
        let rib = mix(cover,contrast(cover),0.20)
        for i in 0..<3 {
            let t = 0.62+Float(i)*0.096
            let w = 0.021-Float(i)*0.0006
            let d = 0.028-Float(i)*0.0015
            m.solid(bottom,hood,rib,[V3(t,w,d),V3(t+0.026,w,d)],n:10)
        }
        let pivot = grip-south*0.030+up*0.001
        let toe = grip + V3(0,-0.094,-0.050) + x*0.007
        if !cosmetics.noBrakes {
            m.tube(pivot-x*0.019,pivot+x*0.020,0.010,blade,n:8,caps:true)
            m.tube(pivot+x*0.020,pivot+x*0.021,0.0048,silver,n:6,caps:true)
            let mid = grip + V3(0,-0.046,-0.048)
            let tip = toe - up*0.025 - south*0.012 + x*0.005
            let shine = mix(blade,cream,0.30)
            let path: [(V3,Float,Float)] = [(pivot,0.011,0.014),(mid,0.008,0.011),(toe,0.006,0.007),(tip,0.008,0.005)]
            for (a,b) in zip(path,path.dropFirst()) {
                m.solid(a.0,b.0,blade,[V3(0,a.1,a.2),V3(1,b.1,b.2)],n:8)
                let l = a.0+x*a.1, r = b.0+x*b.1
                m.quad(l,r,r-south*0.003,l-south*0.004,shine,x)
            }
            m.ball(tip,V3(0.008,0.005,0.006),blade,n:6,rings:3)
        }
        if !retro && !cosmetics.singleSpeed {
            let paddle = toe - x*0.012 + south*(wireless ? 0.023 : 0.016)
            m.solid(pivot-x*0.012,paddle,graphite,[V3(0,0.005,0.007),V3(0.57,0.004,0.006),
                                                  V3(0.83,0.006,wireless ? 0.015 : 0.010),V3(1,0,0)],n:6)
            if thumb {
                m.box(grip-x*0.024+south*0.018,V3(0.027,0.009,0.025),blade)
            }
        }
    }
}

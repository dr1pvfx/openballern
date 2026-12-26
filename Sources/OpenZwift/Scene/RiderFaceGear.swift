import Foundation
import simd

extension RiderMesh {
    /// Lenses have a separate shading channel. The contour and the broad
    /// horizon reflection follow the mould, including around the temples.
    func glasses(_ m: inout WorldMesh) {
        let style = kit.designValue("glasses")
        guard style != "None" else { return }
        let frame = kit.designRGB("eyewearColor") ?? ink
        let paint = kit.designRGB("lensColor") ?? 0x1675b5
        let reflection: UInt32 = 0x20000000
        let dark = kit.designRGB("lensColor") == nil ? 0x231e67 : mix(paint,ink,0.65)
        let light = kit.designRGB("lensColor") == nil ? 0x2fe3ee : mix(paint,pearl,0.53)
        let glazing = style == "Shield"
        for side: Float in [-1,1] {
            func p(_ x: Float,_ y: Float,_ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
            let hinge = p(85,10,-55)
            m.solid(hinge,p(89,9,3),frame,[V3(0,0.009,0.0045),V3(0.42,0.007,0.004),
                                            V3(1,0.004,0.0035)],n:6,right:up)
            m.tube(p(89,9,3),p(87,2,21),0.0042,frame)
            let normal = east*side
            m.quad(p(90,14,-53),p(93,12,-21),p(93,8,-17),p(90,9,-45),jersey,normal)
            m.quad(p(90,14,-57),p(90,14,-54),p(90,8,-49),p(90,8,-52),pearl,normal)
            if style == "Round" || style == "Sport" {
                let sport = style == "Sport"
                // Convex dual lenses with a chamfered bezel. The round
                // frames are open, so prescription-style eyes stay visible.
                func lens(_ j: Int,_ r: Float,_ lift: Float = 0) -> V3 {
                    let t = Float(j) * Float.pi / 12
                    let u = cos(t)*r
                    let v = sin(t)*r
                    let x = 36+u*(sport ? 30.5 : 25.5)
                    let y = -4+v*(sport ? 20 : 23)+u*(sport ? 6.6 : 1)
                    return p(x,y,-112 + 0.0065*(x*x-780)+r*r*4.4-lift)
                }
                for j in 0..<24 {
                    let a = lens(j,1), b = lens(j+1,1)
                    let edge = lens(j,1.15), next = lens(j+1,1.15)
                    m.quad(a,b,next,edge,frame,-south)
                    let axis = Float(j)*Float.pi/12
                    m.quad(edge,next,next+south*0.004,edge+south*0.004,frame,V3(side*cos(axis),sin(axis),0))
                    if sport {
                        func vertex(_ i: Int,_ r: Float) -> WorldVertex {
                            let t = Float(i) * Float.pi / 12
                            let direction = V3(side*(0.37+0.38*r*cos(t)),0.13+0.48*r*sin(t),-1)
                            return WorldVertex(lens(i,r),paint | reflection,normalize(direction),m.joint)
                        }
                        m.vertices += [vertex(j,1),vertex(j+1,1),vertex(0,0)]
                    } else if (14...20).contains(j) {
                        m.quad(lens(j,1.04,0.5),lens(j+1,1.04,0.5),lens(j+1,1.13,0.5),lens(j,1.13,0.5),paint,-south)
                    }
                }
                m.solid(lens(1,1.07),hinge,frame,[V3(0,0.005,0.003),V3(1,0.009,0.004)],n:6,right:up)
                m.tube(lens(11,1.07),p(0,2,-112),0.0033,frame)
                continue
            }
            // The nose cutout rounds over the bridge, with a swept lower
            // edge that clears the cheek when the rider smiles.
            func lens(_ i: Int,_ v: Float) -> V3 {
                let t = Float(i)/14
                let u = t*1.12
                let top = 17 + 8.5*sin(t * .pi*0.91) - max(0,t-0.8)*31
                let clearance = max(0,1-t*t*20.25)
                let outer = max(0,t-0.51)
                let bottom: Float = (glazing ? -40 : -32) + outer*53 + clearance*(glazing ? 33 : 25)
                let y = bottom+(top-bottom)*v
                let x = (91+5*v)*sin(u)
                let z = -(118-11*(v-0.33)*(v-0.33))*cos(u)
                return p(x,y,z)
            }
            // Interpolate the mirrored coating across the curved lens.
            // Keep the frame separate so it never reflects the sky.
            let coating = [mix(dark,light,0.54),dark,mix(paint,dark,0.38),paint,light,mix(paint,dark,0.24)]
            func samples(_ i: Int) -> [(p: V3,n: V3)] {
                let t = Float(i)/14
                let horizon = 0.41+0.08*sin(4*t)
                let stops: [Float] = [0,0.045,horizon-0.11,horizon-0.03,horizon,0.74,0.905,1]
                return stops.map { v in
                    let pos = lens(i,v)
                    let n = V3(side*sin(1.12*t),0.015+pos.y*10,-cos(1.12*t))
                    return (pos,normalize(n))
                }
            }
            var prev = samples(0)
            for i in 1...14 {
                let next = samples(i)
                for k in 0..<7 {
                    let isRim = k == 0 || k == 6
                    let low = isRim ? frame : coating[k-1] | reflection
                    let high = isRim ? frame : coating[k] | reflection
                    let a = WorldVertex(prev[k].p,low,prev[k].n,m.joint)
                    let b = WorldVertex(next[k].p,low,next[k].n,m.joint)
                    let c = WorldVertex(next[k+1].p,high,next[k+1].n,m.joint)
                    let d = WorldVertex(prev[k+1].p,high,prev[k+1].n,m.joint)
                    m.vertices += [a,b,c,a,c,d]
                }
                let trim = V3(0,-0.002,0.006)
                m.quad(prev[7].p,next[7].p,next[7].p+trim,prev[7].p+trim,frame,up)
                prev = next
            }
            m.quad(lens(14,0),lens(14,1),hinge+up*0.008,hinge-up*0.009,frame,normal)
            for j in 0..<3 {
                let a = lens(j,0), b = lens(j+1,0)
                let inset = V3(-side*0.0015,-0.002,0.009)
                m.quad(a,b,b+inset,a+(j == 0 ? V3(0,inset.y,inset.z) : inset),frame,-up)
            }
        }
    }

    /// The shell, vent walls and floors share vertices, so an air channel
    /// has real depth in profile and casts a shadow on the foam underneath.
    func helmet(_ m: inout WorldMesh) {
        let aero = kit.shell == .aero
        let paint = kit.designRGB("helmetColor") ?? kit.helmet.rgb
        let decal = kit.designRGB("helmetTrim") ?? (kit.designRGB("helmetColor") == nil ? kit.helmet.marking : contrast(paint))
        let gloss: UInt32 = 0x80000000
        func normal(_ u: Float,_ v: Float) -> V3 {
            V3(sin(u),cos(u)*cos(v),cos(u)*sin(v))
        }
        func surface(_ u: Float,_ v: Float,_ lift: Float = 0) -> V3 {
            let c = cos(u), s = sin(v)
            let tail = max(s,0)*max(s,0)
            let depth: Float = s < 0 ? 0.126 : aero ? 0.177 : 0.151
            // The brow dips at the temples. The crown flattens into a
            // swept tail instead of continuing the sphere of the skull.
            let height: Float = (0.084 + 0.023*tail)*cos(v)
            let brow = max(-s,0)*(0.011-0.016*c*c)
            let y = 0.032+c*(0.016+height-0.068*tail-brow)
            return V3(0.097*sin(u),y,depth*s*c)+normal(u,v)*lift
        }
        struct Rib {
            let p: V3
            let color: UInt32
            let n: V3
            let wall: Bool
        }
        let steps = 16
        for sign: Float in [-1,1] {
            let main = (kit.shell == .split && sign > 0 ? decal : paint) | gloss
            let stripe = kit.shell == .stripe ? decal | gloss : main
            var previous = [Rib]()
            for i in 0...steps {
                let t = Float(i)/Float(steps)
                let v = (t-0.5) * .pi
                var ribs = [Rib]()
                func station(_ x: Float,_ lift: Float,_ tint: UInt32,_ wall: Bool = false, slope: Float = 0) {
                    let u = x*sign
                    ribs.append(Rib(p:surface(u,v,lift),color:tint,n:normal(u+sign*slope,v),wall:wall))
                }
                station(0,0,stripe)
                station(0.145,0,stripe)
                for k in 0..<3 {
                    // A shorter central web between the inlet and exhaust.
                    let vented = kit.shell == .vented
                    let open = vented || (!aero && k==1) || (aero && k==2 && i>8)
                    let start = k, stop = 8-k
                    let end = 16-k/2
                    let d = min(Float(i-start),Float(stop-i))
                    let e = min(Float(i-9),Float(end-i))
                    let aperture = open ? min(1,max(0,max(d,e)*0.72)) : 0
                    let angle: Float = 0.29+0.332*Float(k)+0.052*sin(t * 4.7)
                    let half = 0.024+aperture*(vented ? 0.085 : 0.104)
                    let hollow = aperture>0
                    // A beveled lip on each side catches a fine highlight
                    // as the helmet rolls with the pedal stroke.
                    let bevel = aperture*0.17
                    station(angle-half,0,main,slope:bevel)
                    station(angle-half*0.62,aperture * -0.011,hollow ? graphite : main,hollow)
                    station(angle+half*0.62,aperture * -0.011,hollow ? ink : main)
                    station(angle+half,0,hollow ? ink : main,hollow)
                    if k < 2 { station(angle+0.169,0.003*aperture,main,slope:-bevel) }
                }
                let signet = !aero && i >= 3 && i<=11
                station(1.16,0,main)
                station(1.16+0.072*max(0.03,sin(Float(i-2) * .pi/10)),0,signet ? decal | gloss : main)
                station(1.39,0,main,slope:0.11)
                station(.pi/2,0,main)
                if i > 0 {
                    for j in 1..<ribs.count {
                        let a = previous[j-1], b = previous[j], c = ribs[j], d = ribs[j-1]
                        let hint = a.n+b.n+c.n+d.n
                        let tint = !c.wall && (b.wall || b.color == ink) ? b.color : c.color
                        if c.wall || b.wall || c.color == ink || b.color == ink {
                            m.quad(a.p,b.p,c.p,d.p,tint,hint)
                        } else {
                            let aa = WorldVertex(a.p,tint,a.n,m.joint), cc = WorldVertex(c.p,tint,c.n,m.joint)
                            if j < ribs.count-1 { m.vertices += [aa,.init(b.p,tint,b.n,m.joint),cc] }
                            m.vertices += [aa,cc,.init(d.p,tint,d.n,m.joint)]
                        }
                    }
                }
                previous = ribs
            }
            for end: Float in [-1,1] {
                let v = end * Float.pi / 2
                for j in 0..<13 {
                    let a = Float(j)*sign * .pi/26, b = Float(j+1)*sign * .pi/26
                    let p = surface(a,v), q = surface(b,v)
                    let e = surface(a,v,-0.003)-up*0.005, f = surface(b,v,-0.003)-up*0.005
                    let g = surface(a,v,-0.008)-up*0.012, h = surface(b,v,-0.008)-up*0.012
                    let direction = normal(a,v)
                    let trim = j >= 8 && j <= 10 && !aero
                    m.quad(p,q,f,e,trim ? decal | gloss : main,direction)
                    m.quad(e,f,h,g,ink,direction)
                    m.quad(g,h,h*0.66,g*0.66,graphite,-up)
                }
            }
        }
        if let value = kit.designValue("helmetLogo") {
            if kit.shell == .split || kit.shell == .stripe {
                // A contrasting backing keeps the emblem readable when the
                // livery already paints the centre stripe in the trim colour.
                for i in -3..<3 {
                    let a = Float(i)*0.076, b = Float(i+1)*0.076
                    for j in -2..<2 {
                        let u = Float(j)*0.115-1.31, v = u+0.115
                        m.quad(surface(a,u,0.001),surface(b,u,0.001),
                               surface(b,v,0.001),surface(a,v,0.001),contrast(decal),-south)
                    }
                }
            }
            KitDecal.logo(value).draw(&m,color:decal,maxWidth:0.038,maxHeight:0.038,normal:-south) { x,y in
                surface(-x/0.097,-1.31+y/0.098,0.002)
            }
        }
        // Rear retention bridge and ratchet, visible in the chase camera.
        for side: Float in [-1,1] {
            let a = V3(0,-0.035,0.121), b = V3(0.058*side,-0.029,0.094)
            m.solid(a,b,graphite,[V3(0,0.009,0.006),V3(1,0.012,0.004)],n:5,right:up)
            for j in 0..<3 {
                let t = Float(j)*0.073
                let p = surface((0.082+t)*side,1.54-t*0.21,0.001)
                let q = surface((0.139+t)*side,1.528-t*0.21,0.001)
                m.quad(p,q,q+up*0.005,p+up*0.005,pearl,south)
            }
        }
        m.tube(V3(0,-0.035,0.119),V3(0,-0.035,0.134),0.013,ink,n:12,caps:true)
        m.tube(V3(0,-0.035,0.134),V3(0,-0.035,0.135),0.008,decal,n:10,caps:true)
    }
}

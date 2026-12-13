import Foundation
import simd

extension RiderMesh {
    /// The shoe is lofted along the foot. The outsole rocks up at the toe,
    /// narrows at the arch and cups the heel. Closures use the same last as
    /// the upper, so the cables run over its surface, not through the foot.
    private struct Last {
        let z, x, width, base, height: Float
        init(_ z: Float, _ x: Float, _ width: Float, _ base: Float, _ height: Float) {
            (self.z,self.x,self.width,self.base,self.height) = (z,x,width,base,height)
        }

        func point(_ angle: Float, _ side: Float, lift: Float = 0) -> V3 {
            let t = sin(angle)
            let reach = (width + lift) * t
            let rise = (height + lift) * cos(angle)
            return V3((x+reach)*side,base+rise,z)*0.001
        }
    }

    private static let last: [Last] = [
        Last(-98,-10,5,34,4), Last(-94,-10,19,32,14),
        Last(-86,-9,32,28,21), Last(-69,-6,42,24,27),
        Last(-43,-3,49,21,34), Last(-16,-1,52,20,41),
        Last(6,1,51,21,49), Last(26,3,48,23,58),
        Last(46,4,45,26,68), Last(65,5,43,29,71),
        Last(88,4,42,30,66), Last(109,2,41,29,64),
        Last(129,1,39,28,65), Last(146,0,33,27,64),
        Last(157,0,23,26,58), Last(163,0,12,27,44), Last(165,0,5,28,25)
    ]

    func shoe(_ m: inout WorldMesh, _ i: Int8) {
        m.joint = 11+3*i
        let side: Float = i == 0 ? 1 : -1
        let leather = kit.designRGB("shoeColor") ?? pearl
        let guardColor = mix(leather,ink,0.17)
        let eyelet = mix(leather,ink,0.48)
        let last = Self.last
        func top(_ z: Float, _ angle: Float, _ lift: Float = 0) -> V3 {
            let i = last.firstIndex { $0.z >= z } ?? last.count-1
            let a = last[max(0,i-1)], b = last[i]
            let f = (z-a.z)/max(1,b.z-a.z)
            return a.point(angle,side,lift:lift)*(1-f) + b.point(angle,side,lift:lift)*f
        }

        // Carbon sole and rigid cleat stay centred on the pedal spindle.
        let pedal = kit.designValue("pedals")
        let platform = pedal == "Race Face Chester" || (pedal == nil &&
            [.retro,.stahlmaschine,.muellrad,.kubikes,.intec].contains(kit.model))
        if platform {
            // Textured pads rest on the rails of both platform types.
            for delta: Float in [-0.030,0,0.030] {
                m.box(V3(0,0.010,delta),V3(0.086,0.008,0.027),graphite)
            }
        } else {
            m.solid(up*0.003,up*0.015,graphite,[
                V3(0,0.021,0.024),V3(0.5,0.030,0.032),V3(1,0.032,0.035)
            ],n:10)
        }
        m.box(V3(0,0.015,0.138),V3(0.041,0.009,0.021),ink)
        let edge = Float.pi/2
        for (a,b) in zip(last,last.dropFirst()) {
            let bottom = up*0.010
            for sign: Float in [-1,1] {
                let x = east*side*sign
                let l = a.point(edge*sign,side), r = b.point(edge*sign,side)
                m.quad(l,r,r-bottom-x*0.003,l-bottom-x*0.003,ink,x)
            }
            let l = a.point(-edge,side), r = a.point(edge,side)
            let p = b.point(-edge,side), q = b.point(edge,side)
            let bevel = east*side*0.003
            m.quad(l-bottom+bevel,r-bottom-bevel,q-bottom-bevel,p-bottom+bevel,graphite,-up)
            for k in -7..<7 {
                let t = Float(k)*edge/7, u = Float(k+1)*edge/7
                let toe = a.z < -69 && (a.z < -86 || abs(k) >= 5)
                let heel = a.z >= 129 || (a.z >= 88 && abs(k) >= 5)
                let tint = heel || toe ? guardColor : leather
                let hint = V3(side*sin(t),cos(t),0)
                m.quad(a.point(t,side),b.point(t,side),b.point(u,side),a.point(u,side),tint,hint)
            }
        }
        // Seal the ends of the toe box and heel counter.
        for section in [last[0],last[last.count-1]] {
            let hint = section.z < 0 ? -south : south
            let l = section.point(-edge,side), r = section.point(edge,side)
            let bottom = up*0.010, bevel = east*side*0.003
            m.quad(l,r,r-bottom-bevel,l-bottom+bevel,ink,hint)
            for k in -7..<7 {
                let t = Float(k)*edge/7, u = Float(k+1)*edge/7
                m.face((l+r)*0.5,section.point(t,side),section.point(u,side),guardColor,hint)
            }
        }
        // Low cuff, heel counter and pull loop.
        for sign: Float in [-1,1] {
            var previous: V3?
            for j in 0...10 {
                let t = Float(j) * .pi / 10
                let x = sign*0.035*sin(t)
                let y = 0.097 - 0.021*sin(t) + 0.005*cos(t)
                let p = V3(x,y,0.097-0.048*cos(t))
                if let previous {
                    let overlap = normalize(p-previous)*0.0014
                    m.tube(previous-overlap,p+overlap,0.0045,ink)
                }
                previous = p
            }
        }
        m.solid(V3(0,0.031,0.163),V3(0,0.097,0.147),graphite,[
            V3(0,0.012,0.004),V3(0.65,0.009,0.009),V3(1,0.007,0.005)
        ])
        m.tube(V3(0,0.045,0.165),V3(0,0.065,0.162),0.004,jersey)
        for j in 0...2 {
            let z = -60 + 10*Float(j)
            for step in -1...1 {
                let t = Float(step)*0.26+Float(j%2)*0.12
                m.tube(top(z,t,1),top(z+4,t,1),0.0018,eyelet,n:5)
            }
        }
        // Angled bands on the outer heel, clear of the arch and crank.
        for j in 0...1 {
            let z = 64 + Float(j)*15
            let tint = j == 0 ? graphite : jersey
            for k in 0..<4 {
                let t = 0.87+Float(k)*0.161, u = t+0.161
                let a = z + Float(k)*7, b = a+7
                m.quad(top(a,t,1.3),top(a+10,t,1.3),top(b+10,u,1.3),top(b,u,1.3),tint,east*side)
            }
        }
        func cable(_ start: Float, _ end: Float, from: Float, to: Float, tint: UInt32) {
            var p = top(start,from,1.9)
            for k in 1...6 {
                let f = Float(k)/6
                let q = top(start+(end-start)*f,from+(to-from)*f,1.9)
                m.tube(p,q,0.002,tint,n:5)
                p = q
            }
        }
        switch kit.designValue("shoeStyle") {
        case "Straps":
            for j in 0...2 {
                let z = Float(j)*27-30
                for k in -6..<6 {
                    let t = Float(k)*0.18, u = t+0.18
                    m.quad(top(z,t,2),top(z+18,t,2),top(z+18,u,2),top(z,u,2),
                           j == 0 ? jersey : graphite,up)
                }
            }
        case "Laces":
            for j in 0...3 {
                let z = Float(j)*16-29
                for sign: Float in [-1,1] {
                    let t = sign*0.51
                    cable(z,z+16,from:t,to:-t,tint:ink)
                    m.ball(top(z,t,2),V3(repeating:0.004),eyelet,n:6,rings:3)
                }
            }
        default:
            for z: Float in [-12,25] {
                let dial = top(z,0.91,1)
                let axis = normalize(V3(side,0.42,-0.23))
                for delta: Float in [-14,14] {
                    cable(z,z+delta,from:0.91,to:-0.74,tint:eyelet)
                    m.ball(top(z+delta,-0.74,2),V3(repeating:0.004),graphite,n:6,rings:3)
                }
                m.tube(dial-axis*0.003,dial+axis*0.006,0.012,ink,n:12,caps:true)
                m.tube(dial+axis*0.006,dial+axis*0.008,0.008,jersey,n:10,caps:true)
                m.tube(dial+axis*0.008,dial+axis*0.009,0.004,graphite,n:7,caps:true)
            }
        }
    }

    /// Build a continuous curved digit along a set of knuckle positions.
    /// Radius tapers through the last phalanx. Half gloves transition to
    /// exposed fingers midway along the curve without a gap or end cap.
    private func digit(_ mesh: inout WorldMesh, _ centers: [V3], radius: Float,
                       base: UInt32, tip: UInt32, axis: V3) {
        var previous = [V3]()
        for (i,p) in centers.enumerated() {
            let along = normalize(centers[min(i+1,centers.count-1)] - centers[max(0,i-1)])
            let normal = normalize(cross(along,axis))
            let across = cross(normal,along)
            // End at a single point so the fingertip stays closed even
            // when the rider is seen from underneath the bar.
            let r = radius * [1.12,1.04,1.01,0.91,0.76,0][i]
            var ring = [V3]()
            for j in 0..<8 {
                let angle = Float(j) * .pi/4
                ring.append(p + (across*cos(angle) + normal*sin(angle))*r)
            }
            if i > 0 {
                for j in ring.indices {
                    let k = (j+1)%ring.count
                    mesh.quad(previous[j],previous[k],ring[k],ring[j],i < 3 ? base : tip,ring[j]-p)
                }
            }
            previous = ring
        }
    }

    func hand(_ m: inout WorldMesh, _ i: Int8) {
        m.joint = 18+3*i
        let side: Float = i == 0 ? 1 : -1
        let style = kit.designValue("gloveStyle")
        let bare = style == "Bare", flat = kit.designerFlatBar
        let glove = bare ? skin : kit.designRGB("gloveColor") ?? ink
        let grip = bare ? skin : mix(glove,pearl,0.10)
        let tips = style == "Full" ? glove : skin
        func p(_ x: Float, _ y: Float, _ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
        let wrist = Cyclist.wrist(side)
        let end = flat ? p(0,19,-28) : p(19,22,-26)
        m.solid(wrist+p(0,5,11),end,glove,[
            V3(0,0.025,0.021), V3(0.18,0.030,0.024), V3(0.47,0.035,0.023),
            V3(0.72,0.040,0.022), V3(0.90,0.038,0.018), V3(1,0.026,0.012),
            V3(1.05,0,0)
        ],n:14)
        if !bare {
            // Padded back and a reflective tab above the wrist fastening.
            m.solid(p(10,61,57),p(19,49,4),grip,[
                V3(0,0,0), V3(0.24,0.019,0.006), V3(0.74,0.024,0.007), V3(1,0,0)
            ],n:10)
            m.tube(p(30,58,39),p(36,52,17),0.004,jersey)
        }

        if flat {
            digit(&m,[p(-14,31,43),p(-28,17,28),p(-36,2,21),p(-39,-12,16),
                      p(-37,-24,5),p(-35,-25,-2)],radius:0.011,base:grip,tip:tips,axis:east)
            for j in 0...3 {
                let x = Float(j)*19-28, y = abs(Float(j)-1)*2
                let reach: Float = [0,5,2,-9][j]
                digit(&m,[p(x,29-y,-9),p(x,17,-23),p(x,1,-29),p(x,-18,-21),
                          p(x,-25,-7+reach*0.6),p(x,-26,1+reach)],
                      radius:j == 3 ? 0.0088 : 0.0098,base:grip,tip:tips,axis:east)
            }
        } else {
            digit(&m,[p(-10,33,41),p(-20,25,26),p(-26,12,13),p(-29,4,-3),
                      p(-26,2,-17),p(-21,3,-23)],radius:0.012,base:grip,tip:tips,axis:east)
            // The index lies by the brake lever. The other fingers curl
            // under the hood and progressively closer to the bar tape.
            digit(&m,[p(30,34,-8),p(36,22,-28),p(34,9,-44),p(23,-5,-54),
                      p(10,-16,-55),p(5,-21,-54)],radius:0.010,base:grip,tip:tips,axis:east)
            for j in 0...2 {
                let z = Float(j)*19-13
                let delta = Float(j)*3
                let tip: Float = [5,9,20][j]
                digit(&m,[p(36,29,z+4),p(43-delta,15,z),p(39-delta,-4,z-1),
                          p(31-delta,-19,z-2),p(tip+8,-27,z-4),p(tip,-26,z-4)],
                      radius:j == 2 ? 0.009 : 0.010,base:grip,tip:tips,axis:south)
            }
        }
    }
}

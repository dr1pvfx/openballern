import Foundation
import simd

/// A single continuous surface from chin to crown. Stations and feature
/// distances are in millimetres around the head joint, facing negative Z.
private struct FaceProfile {
    private struct Row {
        let y, width, front, back, bridge: Float
        init(_ y: Float,_ width: Float,_ front: Float,_ back: Float,_ bridge: Float = 0) {
            (self.y,self.width,self.front,self.back,self.bridge) = (y,width,front,back,bridge)
        }
    }

    private let rows: [Row]
    private let span: Float
    private let brow: Float

    init(_ kit: RiderKit, body: RiderBody) {
        let shape = kit.designValue("faceShape"), nose = kit.designValue("nose")
        let volume = body.mass*0.45 + body.softness*0.55
        let jawStyle: Float = shape == "Round" ? 1.02 : shape == "Angular" ? 1.065 : shape == "Oval" ? 0.86 : 0.94
        let jaw = jawStyle + volume*0.085
        let chin: Float = shape == "Angular" ? 1.09 : shape == "Oval" ? 0.83 : 0.92
        let cheekStyle: Float = shape == "Round" ? 1.06 : shape == "Oval" ? 0.95 : 1
        let cheek = min(1.075,cheekStyle + volume*0.051)
        let tip: Float = nose == "Aquiline" ? 4 : nose == "Petite" ? -5 : 0
        span = nose == "Petite" ? 0.78 : nose == "Broad" ? 1.27 : 1
        brow = kit.designValue("expression") == "Focused" ? 2 : 0
        rows = [
            Row(-110,4,62,-57), Row(-107,22*chin,80,-24), Row(-99,37*chin,90,5),
            Row(-87,52*jaw,93,34), Row(-77,60*jaw,93,47), Row(-69,65*jaw,96,55),
            Row(-61,68*jaw,98,63), Row(-52,70*cheek,97,73), Row(-47,71*cheek,96,77,5),
            Row(-43,72*cheek,96,80,16+tip), Row(-37,74*cheek,96,86,24+tip),
            Row(-29,76*cheek,96,91,21+tip), Row(-21,78*cheek,96,95,16+tip),
            Row(-13,78,95,98,12+tip*0.68), Row(-4,78,94,100,8+tip*0.44),
            Row(4,77.5,95,102,5), Row(13,77,98,104,1), Row(23,78,98,105),
            Row(41,79,94,102), Row(68,73,81,91), Row(92,53,56,70), Row(106,4,1,7)
        ]
    }

    private func profile(_ y: Float) -> Row {
        let i = rows.firstIndex { $0.y >= y } ?? rows.count-1
        let a = rows[max(0,i-1)], b = rows[i]
        let t = min(1,max(0,(y-a.y)/max(b.y-a.y,1)))
        return Row(y,a.width+(b.width-a.width)*t,a.front+(b.front-a.front)*t,
                   a.back+(b.back-a.back)*t,a.bridge+(b.bridge-a.bridge)*t)
    }

    /// Compact quadratic falloffs make the sockets, cheekbones, alae and
    /// muzzle part of the skin surface, including in strict profile views.
    private func contour(_ row: Row,_ x: Float,_ c: Float) -> Float {
        let d = (row.front+row.back)*0.5
        let z = d-row.front-d*c
        guard c > 0 else { return z }
        func bulge(_ u: Float) -> Float {
            let f = max(0,1-u*u)
            return f*f
        }
        let y = row.y
        let flat = d*c*(1-c)*0.34
        let orbit = bulge((x-33)/28)
        let socket = orbit*(4.4*bulge((y+4)/19)-(2+brow)*bulge((y-12)/14))
        let cheek = 3.8*bulge((x-44)/29)*bulge((y+28)/24)
        let radius = span*(16+5*bulge((y+40)/10))
        let bridge = row.bridge*bulge(x/radius)
        let wing = 6.7*bulge((x/span-13)/9.6)*bulge((y+40)/10)
        let muzzle = 2.4*bulge(x/27)*bulge((y+64)/18)
        return z-flat+socket-cheek-bridge-wing-muzzle
    }

    func point(_ x: Float,_ y: Float,_ lift: Float = 1.4) -> V3 {
        let row = profile(y)
        let c = sqrt(max(0,1-x*x/(row.width*row.width)))
        return V3(x,y,contour(row,abs(x),c)-lift)*0.001
    }

    func jaw(_ u: Float,_ y: Float,_ lift: Float) -> V3 {
        let r = profile(y)
        let s = sin(u), c = cos(u), x = r.width*s
        return V3(x+lift*s,y,contour(r,abs(x),c)-lift*c)*0.001
    }

    func draw(_ m: inout WorldMesh,skin: UInt32,blush: UInt32) {
        // More samples around the nose and eyes than the back of the skull.
        let side: [Float] = [0.074,0.144,0.21,0.29,0.405,0.52,0.65,0.78,0.96,1.15,1.37,1.60,1.92,2.25,2.58,2.88]
        let angles = side.reversed().map { -$0 } + [0] + side + [Float.pi]
        var prior = [WorldVertex]()
        for (i,row) in rows.enumerated() {
            let below = rows[max(0,i-1)], above = rows[min(rows.count-1,i+1)]
            var ring = [WorldVertex]()
            for j in angles.indices {
                let t = angles[j]
                func surface(_ r: Row,_ a: Float) -> V3 {
                    let x = r.width*sin(a)
                    return V3(x,r.y,contour(r,abs(x),cos(a)))*0.001
                }
                let p = surface(row,t)
                let tangent = surface(row,t+0.04)-surface(row,t-0.04)
                let axis = surface(above,t)-surface(below,t)
                let warm = (0.36...0.9).contains(abs(t)) && (-37 ... -21).contains(row.y)
                ring.append(WorldVertex(p,warm ? blush : skin,normalize(cross(axis,tangent)),m.joint))
            }
            if i > 0 {
                for j in angles.indices {
                    let k = (j+1)%angles.count
                    m.vertices += [prior[j],ring[j],ring[k],prior[j],ring[k],prior[k]]
                }
            }
            if i == 0 || i == rows.count-1 {
                let center = V3(0,row.y,(row.back-row.front)*0.5)*0.001
                for j in angles.indices {
                    m.face(center,jaw(angles[j],row.y,0),jaw(angles[(j+1)%angles.count],row.y,0),skin,i == 0 ? -up : up)
                }
            }
            prior = ring
        }
    }
}

extension RiderMesh {
    func head(_ m: inout WorldMesh) {
        m.joint = 15
        let face = FaceProfile(kit, body:body)
        let lip = kit.designRGB("lipColor") ?? mix(skin,0x621c28,0.54)
        let hair = kit.designRGB("hairColor") ?? 0x352331
        face.draw(&m,skin:skin,blush:mix(skin,0xc45c48,0.11) | (skin & 0x40000000))
        mouth(&m,face,lip)
        hairstyle(&m,hair)
        if let style = kit.designValue("beard") { beard(&m,face,style,kit.designRGB("beardColor") ?? hair) }
        for side: Float in [-1,1] {
            ear(&m,side)
            strap(&m,side,face)
            let nose = kit.designValue("nose")
            let scale: Float = nose == "Petite" ? 0.78 : nose == "Broad" ? 1.27 : 1
            let shadow = mix(lip,0x351523,0.64)
            for i in 0..<4 {
                let f = Float(i)/4, g = Float(i+1)/4
                func nostril(_ t: Float,_ h: Float) -> V3 {
                    let y = -44 + sin(t * .pi)*(1.6+h)
                    return face.point(side*(5+8*t)*scale,y,2.2)
                }
                m.quad(nostril(f,0),nostril(g,0),nostril(g,1.65),nostril(f,1.65),shadow,-south)
            }
            if let freckles = kit.designValue("freckles") {
                let fleck = mix(skin,lip,0.8)
                var random = LandscapeRandom(side < 0 ? 20 : 92)
                for _ in 0..<(freckles == "Dense" ? 22 : 9) {
                    let x = random.between(20,57), y = random.between(-39,-21)
                    let radius = random.between(0.6,1.3)
                    for i in 0..<5 {
                        func rim(_ j: Int) -> V3 {
                            let t = Float(j) * 2 * .pi / 5
                            return face.point(side*x+radius*sin(t),y+radius*cos(t),1)
                        }
                        m.face(face.point(side*x,y,1),rim(i),rim(i+1),fleck,-south)
                    }
                }
            }
            if ["None","Round"].contains(kit.designValue("glasses") ?? "") {
                eye(&m,face,side,hair)
            }
        }
        glasses(&m)
        helmet(&m)
    }

    /// The lip seam, cupid's bow and lower lip taper together at the corners.
    private func mouth(_ m: inout WorldMesh,_ face: FaceProfile,_ tint: UInt32) {
        let expression = kit.designValue("expression")
        let grin = expression == "Grin", smile = expression == "Smile"
        let arch: Float = grin ? 6.8 : smile ? 5.9 : expression == "Focused" ? -1.8 : 1.8
        let width: Float = grin ? 29 : smile ? 26.5 : 23.8
        let seam = mix(tint,0x240e1a,0.71)
        let lower = mix(tint,skin,0.44)
        func edge(_ ratio: Float) -> [V3] {
            let f = abs(ratio)
            let full = 1-pow(f,2.1)
            let bow = 1.7*max(0,1-abs(f-0.28)*3.1)
            let center = -64.5 + arch*f*f - 0.39*bow
            let gap = grin ? 7.4*full : 0
            let lip = center-gap*0.57
            let high = center+gap*0.43
            let x = ratio*width
            return [
                face.point(x,lip-6.1*full,0.6),
                face.point(x,lip-3.1*full,1+3.8*full),
                face.point(x,lip-1.1,1+3*full),
                face.point(x,lip+0.5,1+2*full),
                face.point(x,high+0.5,1+2.5*full),
                face.point(x,high+1.6,1+4*full),
                face.point(x,high+4*full+bow,0.75)
            ]
        }
        var a = edge(-1)
        let colors = [mix(lower,skin,0.46),lower,seam,pearl,seam,tint]
        for j in -8..<8 {
            let b = edge(Float(j+1)/8)
            for i in colors.indices where i != 3 || grin {
                m.quad(a[i],a[i+1],b[i+1],b[i],colors[i],-south)
            }
            a = b
        }
    }

    private func eye(_ m: inout WorldMesh,_ face: FaceProfile,_ side: Float,_ hair: UInt32) {
        let style = kit.designValue("eyeStyle"), focused = kit.designValue("expression") == "Focused"
        let height: Float = style == "Open" ? 7.25 : style == "Narrow" ? 4.4 : focused ? 4.8 : 5.65
        let slope: Float = style == "Upturned" ? 3.2 : 0.9
        let brow = kit.designValue("browStyle")
        let arch: Float = brow == "Arched" ? 7 : 4.2
        let thickness: Float = brow == "Thick" ? 8.4 : brow == "Slim" ? 3.8 : 6
        let crease = mix(skin,0x56202a,0.36)
        let iris = kit.designRGB("eyeColor") ?? 0x47716a
        let lash = mix(ink,hair,0.27)
        func lid(_ t: Float,_ top: Bool) -> Float {
            let arc = 1-t*t
            return -4.7+slope*t+(top ? 1 : -0.78)*height*arc*(1+0.1*t)
        }
        func point(_ t: Float,_ y: Float,_ lift: Float) -> V3 {
            face.point(side*(32+15.7*t),y,1.4+(1-t*t)*1.6+lift)
        }
        func row(_ t: Float) -> [V3] {
            let low = lid(t,false), high = lid(t,true)
            let delta = 1-t*t
            let browY: Float = 9.3+(focused ? 4.1 : 0.75)*t + arch*delta
            let w = thickness*(0.78+0.27*delta-0.4*t)*min(1,(1-t)*2.8)
            let x = side*(33+21*t)
            return [
                point(t,low-1.4*delta,0.15),point(t,low,0),
                point(t,high-1.6*delta,0),point(t,high,0),
                point(t,high+1.8+0.55*t,0.2),point(t,high+1.8+3*delta,0.1),
                point(t,high+1.8+4*delta,0.05),
                face.point(x,browY-0.5*w,1.5),face.point(x,browY+0.5*w,2)
            ]
        }
        // The upper lid sweeps over the cornea. Its normal is always -Z,
        // so store the displacement to the closed pose in the unused XY
        // normal channels, in units of 16 mm. The eyebrows stay fixed.
        func eyelid(_ points: [V3], _ index: Int, _ tint: UInt32) -> WorldVertex {
            let open = points[index] - south*0.0018
            let closed = points[1] - points[3] + V3(0,-0.0007,-0.0004)
            let move = index == 5 ? V3.zero : closed / 0.016
            let n = V3(min(1,max(-1,move.y)),min(1,max(-1,move.z)),-1)
            return WorldVertex(open,tint | 0x0c000000,n,15)
        }
        var prev = row(-1)
        let shades = [crease,UInt32(0xece1cf),UInt32(0xb8a99d),lash,mix(skin,pearl,0.055) | 0x40000000,crease]
        for i in -7..<7 {
            let next = row(Float(i+1)/7)
            for j in shades.indices {
                if j == 3 || j == 4 {
                    let a = eyelid(prev,j,shades[j]), b = eyelid(next,j,shades[j])
                    let c = eyelid(next,j+1,shades[j]), d = eyelid(prev,j+1,shades[j])
                    m.vertices += [a,b,c,a,c,d]
                } else {
                    m.quad(prev[j],next[j],next[j+1],prev[j+1],shades[j],-south)
                }
            }
            m.quad(prev[7],next[7],next[8],prev[8],hair,-south)
            prev = next
        }
        // Clip the iris and pupil to the almond-shaped opening. Their depth
        // follows the corneal surface instead of protruding in side views.
        func disc(_ x: Float,_ y: Float,_ radius: Float,_ color: UInt32,_ layer: Float) {
            func sample(_ dx: Float,_ dy: Float) -> V3 {
                let t = (x+dx*radius)/15.7
                let low = lid(t,false), high = lid(t,true)
                let v = min(1,max(0,(y+dy*radius-low)/(high-low)))
                let a = point(t,low,0), b = point(t,high,0)
                return a+(b-a)*v-south*(layer*0.001)
            }
            let center = sample(0,0)
            for k in 0..<14 {
                func edge(_ i: Int) -> V3 {
                    let t = Float(i) * .pi / 7
                    return sample(cos(t),sin(t))
                }
                m.face(center,edge(k),edge(k+1),color,-south)
            }
        }
        disc(-0.85,-3.4,6.75,ink,0.42)
        disc(-0.85,-3.4,5.85,iris,0.76)
        disc(-0.85,-3.4,3.55,0x100f19,1.09)
        disc(-0.85+side*2.2,-1.8,1.3,pearl,1.43)
    }

    private func ear(_ m: inout WorldMesh,_ side: Float) {
        let shade = mix(skin,0x721e22,0.44)
        func p(_ x: Float,_ y: Float,_ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
        let stations: [(Float,Float,UInt32)] = [
            (0,81,shade),(0.37,84,shade),(0.51,88,skin),(0.72,86,shade),
            (0.87,90,skin),(1,84,skin),(0.8,73,skin),(0,69,skin)
        ]
        for j in 0..<14 {
            func surface(_ n: Int,_ station: Int) -> V3 {
                let t = Float(n)*Float.pi/7
                let (r,x,_) = stations[station]
                let y = sin(t)*r
                let z = cos(t)*r*(16+3*y)
                return p(x+2*y+0.1*z,-18+27*y,4+z+3*y)
            }
            for k in 1..<stations.count {
                m.quad(surface(j,k-1),surface(j+1,k-1),surface(j+1,k),surface(j,k),stations[k].2,east*side)
            }
        }
        m.ball(p(86,-23,-4),V3(0.0045,0.009,0.006),skin,n:7,rings:4)
    }

    private func strap(_ m: inout WorldMesh,_ side: Float,_ face: FaceProfile) {
        let color = kit.designRGB("strapColor") ?? ink
        func p(_ x: Float,_ y: Float,_ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
        let buckle = face.jaw(side*1.6,-66,4)
        func web(_ a: V3,_ b: V3,_ offset: V3) {
            m.quad(a-offset,a+offset,b+offset,b-offset,color,east*side)
        }
        let front = V3(side*0.0029,0,0.0055)
        web(p(85,26,-43),p(82,-24,-31),front)
        web(p(82,-24,-31),buckle,front)
        web(p(84,14,56),p(84,-28,28),south*0.0064)
        web(p(84,-28,28),buckle,south*0.0064)
        let bend = face.jaw(side*1.52,-84,6)
        let edge = face.jaw(side*1.59,-98,6)
        web(buckle,bend,south*0.0065)
        web(bend,edge,south*0.0065)
        web(edge,p(25,-107,-46),south*0.0065)
        web(p(25,-107,-46),p(0,-111,-52),south*0.0065)
        m.box(buckle,V3(0.009,0.016,0.016),graphite)
        m.box(buckle+east*side*0.0048,V3(0.002,0.007,0.01),color)
    }

    private func beard(_ m: inout WorldMesh,_ face: FaceProfile,_ style: String,_ hair: UInt32) {
        let stubble = style == "Stubble", long = style == "Long", narrow = style == "Goatee"
        let tint = stubble ? mix(skin,hair,0.44) : hair
        let shadows = mix(tint,ink,0.24), lights = mix(tint,pearl,0.10)
        let lifted = ["Grin","Smile"].contains(kit.designValue("expression") ?? "")
        for side: Float in [-1,1] {
            var last = [V3]()
            for i in 0...8 {
                let t = Float(i)/8
                let x = side*30*t
                let y: Float = -54.7-(lifted ? 2.8 : 8)*t*t
                let h: Float = (stubble ? 2.9 : 4.1)*(1-t*t)
                let layer: Float = stubble ? 1.5 : 4+2*(1-t*t)
                let next = [face.point(x,y+h,0.5),face.point(x,y+0.36*h,layer),
                            face.point(x,y-h,layer+0.6),face.point(x,y-h,0.75)]
                if i > 0 {
                    for j in 0..<3 {
                        let color = j==0 ? lights : j==2 ? shadows : tint
                        m.quad(last[j],last[j+1],next[j+1],next[j],color,-south)
                    }
                }
                last = next
            }
        }
        if style == "Moustache" { return }
        // Keep the sideburns attached to the jaw. Below the chin each
        // longitudinal section curves inward to close the underside.
        func strand(_ i: Int) -> [V3] {
            let t = Float(i)/13
            let u = t*(narrow ? 0.58 : 1.43)
            let v = abs(t), x = sin(u)
            let high: Float = -80 + (narrow ? -2 : 40)*pow(v,1.65)
            let low: Float = -101 + (narrow ? 0 : 23)*v*v
            let lift: Float = stubble ? 1.5 : 5
            var column = [face.jaw(u,high,1.4),face.jaw(u,high+(low-high)*0.33,lift),
                          face.jaw(u,high+(low-high)*0.68,lift+0.7),face.jaw(u,low,lift+1.1)]
            if stubble {
                column.append(face.jaw(u,low-6,1.2))
            } else {
                let z = cos(u)
                let point: Float = long ? -0.159 : narrow ? -0.124 : -0.118
                let tip = point+v*v*(long ? 0.026 : narrow ? 0.008 : 0.014)
                let shade: Float = i.isMultiple(of:2) ? 0 : 0.001
                column += [
                    V3(x*0.045,-0.106+v*v*0.017,-0.019-z*0.080),
                    V3(x*0.037,tip+(long ? 0.034 : 0.006),-0.027-z*0.064-shade),
                    V3(x*0.023,tip+shade,-0.040-z*0.030),
                    V3(x*0.034,tip+(long ? 0.032 : 0.008),narrow ? -0.060 : -0.023-z*0.013),
                    face.jaw(u,low,0)*V3(0.94,1,narrow ? 0.79 : 0.32)
                ]
            }
            return column
        }
        var previous = strand(-13)
        for i in -12...13 {
            let next = strand(i)
            let u = Float(i)/13
            for j in 1..<next.count {
                let color = j >= 7 ? shadows : i.isMultiple(of:4) && j > 3 ? lights : tint
                m.quad(previous[j-1],previous[j],next[j],next[j-1],color,V3(u,-0.18,j>=7 ? 1 : -1))
            }
            previous = next
        }
        if !stubble {
            for side in [-1,1] {
                let profile = strand(side*13)
                let anchor = profile[8]
                for j in 1..<8 {
                    m.face(anchor,profile[j-1],profile[j],shadows,east*Float(side))
                }
            }
        }
    }
}

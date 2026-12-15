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
    let span: Float
    private let brow, smile: Float

    init(_ kit: RiderKit, body: RiderBody) {
        let shape = kit.designValue("faceShape"), nose = kit.designValue("nose")
        let volume = body.mass*0.45 + body.softness*0.55
        let jawStyle: Float = shape == "Round" ? 1.01 : shape == "Angular" ? 1.065 : shape == "Oval" ? 0.875 : 0.94
        let jaw = jawStyle + volume*0.085
        let chin: Float = shape == "Angular" ? 1.09 : shape == "Oval" ? 0.83 : 0.94
        let cheekStyle: Float = shape == "Round" ? 1.055 : shape == "Oval" ? 0.95 : 1
        let cheek = min(1.075,cheekStyle + volume*0.051)
        let tip: Float = nose == "Aquiline" ? 4 : nose == "Petite" ? -5 : 0
        span = nose == "Petite" ? 0.78 : nose == "Broad" ? 1.27 : 1
        let expression = kit.designValue("expression")
        brow = expression == "Focused" ? 2 : 0
        smile = expression == "Grin" ? 1 : expression == "Smile" ? 0.65 : 0
        rows = [
            // The mental crease sets the lower lip off from the chin.
            // Behind the corners of the mouth the jaw recedes to the ear.
            Row(-112,5,66,-61), Row(-109,19*chin,84,-32), Row(-101,35*chin,93,0),
            Row(-91,48*jaw,96,26), Row(-84,54*jaw,94,40), Row(-78,58*jaw,92,47),
            Row(-71,60*jaw,95,54), Row(-64,62*jaw,97,61), Row(-56,65*jaw,97,68),
            Row(-49,68*cheek,95,74,1), Row(-45,69*cheek,95,78,9),
            Row(-41,70*cheek,95,81,20+tip), Row(-36,71*cheek,95,85,25+tip),
            Row(-29,73*cheek,95,91,21+tip), Row(-21,75*cheek,95,95,16+tip),
            Row(-13,76,94,98,12+tip*0.68), Row(-4,76,93,100,8+tip*0.44),
            Row(4,76,96,102,5), Row(13,77,98,104,1), Row(23,78,98,105),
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

    private func falloff(_ x: Float) -> Float {
        let f = max(0,1-x*x)
        return f*f
    }

    /// Compact quadratic falloffs make the sockets, cheekbones, alae and
    /// muzzle part of the skin surface, including in strict profile views.
    private func contour(_ row: Row,_ x: Float,_ c: Float) -> Float {
        let d = (row.front+row.back)*0.5
        let z = d-row.front-d*c
        guard c > 0 else { return z }
        let y = row.y
        let flat = d*c*(1-c)*0.34
        let orbit = falloff((x-32)/26)
        let socket = orbit*(5.2*falloff((y+5)/18)-(3+brow)*falloff((y-10)/14))
        let cheek = (5.2+1.6*smile)*falloff((x-43)/28)*falloff((y+26-4*smile)/25)
        // The soft tissue above the corner of the mouth gathers as the
        // cheeks rise. The short fold stays on the outside of the lips.
        let fold = smile*falloff((x-25+0.60*(y+50))/7)*falloff((y+51)/16)
        let hollow = 3.2*falloff((x-49)/22)*falloff((y+53)/26)
        let radius = span*(14+5*falloff((y+39)/9))
        let bridge = row.bridge*falloff(x/radius)
        let wing = 9.5*falloff((x/span-13)/8.6)*falloff((y+40)/10)
        let muzzle = 3.2*falloff(x/30)*falloff((y+62)/17)
        let philtrum = 1.3*falloff((x-5)/5)*falloff((y+54)/8)
        return z-flat+socket-cheek+hollow+1.9*fold-bridge-wing-muzzle-philtrum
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

    func draw(_ m: inout WorldMesh, rider: RiderMesh, roots: UInt32?) {
        let skin = rider.skin
        let shade = rider.mix(skin,0x4c1c25,0.38)
        let warm = rider.mix(skin,0xb73827,0.18)
        // Paint soft transitions on the skin itself. A separate layer for
        // short stubble cuts through the mesh as the jaw changes shape.
        func complexion(_ x: Float,_ y: Float,_ angle: Float) -> UInt32 {
            guard angle < 1.75 else { return skin }
            let cheek = falloff((x-45)/28)*falloff((y+31)/18)
            let tip = falloff(x/(20*span))*falloff((y+39)/10)
            let socket = falloff((x-32)/28)*falloff((y+5)/18)
            let nose = falloff(x/(19*span))*falloff((y+45)/5)
            let chin = falloff(x/20)*falloff((y+77)/6)
            let temple = falloff((angle-1.11)/0.42)*falloff((y-4)/31)
            var tone = rider.mix(skin,warm,max(cheek,tip))
            tone = rider.mix(tone,shade,max(socket*0.69,nose,chin*0.7,temple*0.56))
            if let roots {
                let edge = -76 + 42*pow(angle/1.45,1.9)
                let jaw = min(1,max(0,(edge-y+6)/16))*min(1,max(0,(1.64-angle)*5))
                let moustache = falloff((y+55+x*x*0.011)/7)*falloff(x/35)
                tone = rider.mix(tone,roots,0.48*max(jaw,moustache*0.86))
            }
            return tone | 0x40000000
        }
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
                let rgb = complexion(abs(row.width*sin(t)),row.y,abs(t))
                ring.append(WorldVertex(p,rgb,normalize(cross(axis,tangent)),m.joint))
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
        let lip = kit.designRGB("lipColor") ?? mix(skin,0x751f2b,0.45)
        let hair = kit.designRGB("hairColor") ?? 0x352331
        let style = kit.designValue("beard")
        let beardColor = kit.designRGB("beardColor") ?? hair
        let roots = style == "Stubble" || style == "Full" || style == "Long"
        // A locally prepared MetaHuman head can replace the face behind the
        // visor. Retain the Garage helmet, straps, glasses and hair either way.
        let swappable = m.closeUp && !["None","Round"].contains(kit.designValue("glasses") ?? "")
        func markFace(_ start: Int, in mesh: inout WorldMesh) {
            if swappable {
                for i in start..<mesh.vertices.count { mesh.vertices[i].rgb |= 0x02000000 }
            }
        }
        let start = m.vertices.count
        face.draw(&m,rider:self,roots:roots ? beardColor : nil)
        mouth(&m,face,lip)
        markFace(start, in: &m)
        if let style = kit.cigaretteStyle { RiderCigarette.cigarette(&m, style: style) }
        hairstyle(&m,hair)
        if let style, style != "Stubble" { beard(&m,face,style,beardColor) }
        for side: Float in [-1,1] {
            let earStart = m.vertices.count
            ear(&m,side)
            markFace(earStart, in: &m)
            strap(&m,side,face)
            let detailStart = m.vertices.count
            let shadow = mix(lip,0x351523,0.70)
            for i in 0..<5 {
                let f = Float(i)/5, g = Float(i+1)/5
                func nostril(_ t: Float,_ h: Float) -> V3 {
                    let y = -44.8 + 1.9*t + sin(t * .pi)*(h-0.8)
                    return face.point(side*(4.7+10.2*t)*face.span,y,2.1)
                }
                m.quad(nostril(f,0),nostril(g,0),nostril(g,3.2),nostril(f,3.2),shadow,-south)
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
            markFace(detailStart, in: &m)
        }
        glasses(&m)
        helmet(&m)
    }

    /// The lip seam, cupid's bow and lower lip taper together at the corners.
    private func mouth(_ m: inout WorldMesh,_ face: FaceProfile,_ tint: UInt32) {
        let expression = kit.designValue("expression")
        let grin = expression == "Grin", smile = expression == "Smile"
        let arch: Float = grin ? 7.3 : smile ? 5.1 : expression == "Focused" ? -1.1 : 0.9
        let width: Float = grin ? 29 : smile ? 26.5 : 23.8
        let seam = mix(tint,0x240e1a,0.64)
        let lower = mix(tint,skin,0.31)
        func edge(_ ratio: Float) -> [V3] {
            let f = abs(ratio)
            let full = 1-f*f
            let bow = 1.9*max(0,1-abs(f-0.27)*3.1)
            let center = -64.5 + arch*f*f - 0.32*bow
            let gap = grin ? 7.4*full : 0
            let lip = center-gap*0.57
            let high = center+gap*0.43
            let x = ratio*width
            let seamWidth = 0.36+0.57*full
            return [
                face.point(x,lip-6.6*full,1.25),
                face.point(x,lip-3.6*full,1+3.0*full),
                face.point(x,lip-seamWidth,1+2.7*full),
                face.point(x,lip,1+1.6*full),
                face.point(x,high,1+1.6*full),
                face.point(x,high+seamWidth,1+3.1*full),
                face.point(x,high+4.4*full+bow,1.1)
            ]
        }
        var a = edge(-1)
        let colors = [mix(lower,skin,0.35),lower,seam,pearl,seam,tint]
        for j in -8..<8 {
            let b = edge(Float(j+1)/8)
            for i in colors.indices where i != 3 || grin {
                let rgb = i == 3 && abs(Float(j)+0.5) > 5 ? mix(pearl,seam,0.48) : colors[i]
                m.quad(a[i],a[i+1],b[i+1],b[i],rgb,-south)
            }
            a = b
        }
    }

    private func eye(_ m: inout WorldMesh,_ face: FaceProfile,_ side: Float,_ hair: UInt32) {
        let style = kit.designValue("eyeStyle"), expression = kit.designValue("expression")
        let focused = expression == "Focused"
        let smiling = expression == "Smile" || expression == "Grin"
        let height: Float = style == "Open" ? 7.1 : style == "Narrow" ? 4.3 : focused ? 4.9 : 5.85
        let halfWidth: Float = 14.8
        let slope: Float = style == "Upturned" ? 3.2 : 0.9
        let brow = kit.designValue("browStyle")
        let arch: Float = brow == "Arched" ? 7 : 4.2
        let thickness: Float = brow == "Thick" ? 8.4 : brow == "Slim" ? 3.8 : 6
        let crease = mix(skin,0x56202a,0.32)
        let iris = kit.designRGB("eyeColor") ?? 0x47716a
        let lash = mix(ink,hair,0.27)
        func lid(_ t: Float,_ top: Bool) -> Float {
            let arc = 1-t*t
            // The high point of the upper lid is nasal. The lower lid
            // peaks toward the temple and rises when the cheeks lift.
            let curve: Float = top ? 1.02-0.24*t : -(smiling ? 0.56 : 0.76)-0.25*t
            return -4.7+slope*t+curve*height*arc
        }
        func point(_ t: Float,_ y: Float,_ lift: Float) -> V3 {
            let cornea = (1-t*t)*(3.1+2.1*t)
            return face.point(side*(31.5+halfWidth*t),y,1.1+cornea+lift)
        }
        func row(_ t: Float) -> [V3] {
            let low = lid(t,false), high = lid(t,true)
            let delta = 1-t*t
            let browY: Float = 8.6+(focused ? 4.8 : 1.3)*t + arch*delta*(1+0.63*t)
            let taper = min(1,(1-t)*2.1,0.18+(t+1)*3.6)
            let w = thickness*(0.66+0.4*delta-0.26*t)*taper
            let x = side*(33+21.5*t)
            let lashWidth: Float = (1.55+0.74*t)*min(1,(t+1)*2.1)
            return [
                point(t,low-1.6*delta,0.3),point(t,low,0),
                point(t,high-1.65*delta,0),point(t,high,0),
                point(t,high+lashWidth,0.2),point(t,high+lashWidth+3.2*delta,-0.15),
                point(t,high+lashWidth+4.25*delta,-0.5),
                face.point(x,browY-0.5*w,1.5),face.point(x,browY+0.5*w,1.8)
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
        let shades = [crease,UInt32(0xe9e1d7),UInt32(0xb6a9a4),lash,mix(skin,crease,0.48) | 0x40000000,crease]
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
            let browTint = mix(hair,skin,abs(i) > 5 ? 0.29 : 0.085)
            m.quad(prev[7],next[7],next[8],prev[8],browTint,-south)
            prev = next
        }
        // Clip the iris and pupil to the almond-shaped opening. Their depth
        // follows the corneal surface instead of protruding in side views.
        func disc(_ x: Float,_ y: Float,_ radius: Float,_ color: UInt32,_ layer: Float, lower: UInt32? = nil) {
            func sample(_ dx: Float,_ dy: Float) -> V3 {
                let t = (x+dx*radius)/halfWidth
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
                let tint = k > 7 ? lower ?? color : color
                m.face(center,edge(k),edge(k+1),tint,-south)
            }
        }
        disc(-0.48,-3.25,6.4,ink,0.42)
        disc(-0.48,-3.25,5.6,iris,0.76,lower:mix(iris,pearl,0.22))
        disc(-0.48,-3.25,3.35,0x100f19,1.09)
        disc(-0.48+side*2.15,-1.7,1.4,pearl,1.43)
    }

    private func ear(_ m: inout WorldMesh,_ side: Float) {
        let shade = mix(skin,0x721e22,0.39) | 0x40000000
        let fold = mix(skin,0x401623,0.55) | 0x40000000
        func p(_ x: Float,_ y: Float,_ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
        let stations: [(Float,Float,UInt32)] = [
            (0,80,fold),(0.34,83,fold),(0.49,87,skin),(0.72,85,shade),
            (0.87,88,skin),(1,84,skin),(0.8,73,skin),(0,69,skin)
        ]
        for j in 0..<14 {
            func surface(_ n: Int,_ station: Int) -> V3 {
                let t = Float(n)*Float.pi/7
                let (r,x,_) = stations[station]
                let y = sin(t)*r
                let z = cos(t)*r*(15.5+4*y)
                let lobe = max(0,-y-0.25)
                let concha = max(0,1-r*1.35)
                return p(x+2*y+0.11*z-4*lobe,-18+28*y-concha*4,4+z+4*y-concha*4)
            }
            for k in 1..<stations.count {
                m.quad(surface(j,k-1),surface(j+1,k-1),surface(j+1,k),surface(j,k),stations[k].2,east*side)
            }
        }
        // The inner ridge forks toward the top of the ear. Offset the
        // tragus toward the face, leaving a small opening behind it.
        let fork = p(87,-13,5)
        for (a,b) in [(p(85,-29,6),p(87,-22,9)),(p(87,-22,9),fork),
                      (fork,p(89,-5,9)),(fork,p(86,-11,-4))] {
            m.tube(a,b,0.0019,skin,n:5)
        }
        m.ball(p(84.5,-23,-6),V3(0.0038,0.007,0.0045),skin,n:7,rings:4)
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
        let long = style == "Long", narrow = style == "Goatee"
        let shadows = mix(hair,ink,0.24), lights = mix(hair,pearl,0.10)
        let lifted = ["Grin","Smile"].contains(kit.designValue("expression") ?? "")
        for side: Float in [-1,1] {
            var last = [V3]()
            for i in 0...8 {
                let t = Float(i)/8
                let x = side*30*t
                let y: Float = -54.7-(lifted ? 2.8 : 8)*t*t
                let h: Float = 4.1*(1-t*t)
                let layer: Float = 4+2*(1-t*t)
                let next = [face.point(x,y+h,0.5),face.point(x,y+0.36*h,layer),
                            face.point(x,y-h,layer+0.6),face.point(x,y-h,0.75)]
                if i > 0 {
                    for j in 0..<3 {
                        let color = j==0 ? lights : j==2 ? shadows : hair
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
            let high: Float = -79 + (narrow ? -2 : 41)*pow(v,1.65)
            let turn = narrow ? 0 : v*v
            let low: Float = -95 + 22*turn
            let z = cos(u)
            let point: Float = long ? -0.159 : narrow ? -0.124 : -0.119
            let tip = point+turn*(long ? 0.035 : 0.016)
            let shade: Float = i.isMultiple(of:2) ? 0 : 0.001
            // Follow each rider's jaw past the corner before returning
            // under the chin. Fixed-width rings can disappear into a wide
            // jaw and expose a crescent of skin between beard and strap.
            let corner = face.jaw(u,-102+18*turn,9)
            let turnUnder = face.jaw(u,-107+14*turn,10)
            let back = face.jaw(u,-101+21*turn,6)
            return [
                face.jaw(u,high,1.4),face.jaw(u,high+(low-high)*0.33,5),
                face.jaw(u,high+(low-high)*0.68,6.2),face.jaw(u,low,7),
                corner-up*0.002,
                V3(turnUnder.x,tip+(long ? 0.034 : 0.006),turnUnder.z-shade),
                V3(x*(0.034+0.009*turn),tip+shade,-0.030-z*0.040),
                V3(back.x*(0.81+0.12*turn),tip+(long ? 0.032 : 0.008),narrow ? -0.060 : -0.013-z*0.017),
                V3(back.x,back.y,narrow ? -0.067 : -0.004-z*0.022)
            ]
        }
        var previous = strand(-13)
        for i in -12...13 {
            let next = strand(i)
            let u = Float(i)/13
            for j in 1..<next.count {
                let color = j >= 7 ? shadows : i.isMultiple(of:4) && j > 3 ? lights : hair
                m.quad(previous[j-1],previous[j],next[j],next[j-1],color,V3(u,-0.18,j>=7 ? 1 : -1))
            }
            previous = next
        }
        for side in [-1,1] {
            let profile = strand(side*13)
            // Fan around the bend, so the cap clears the corner of the
            // jaw even where the helmet strap runs below the ear.
            let anchor = (profile[4]+profile[7])*0.5 + east*Float(side)*0.004
            for j in profile.indices {
                m.face(anchor,profile[j],profile[(j+1)%profile.count],shadows,east*Float(side))
            }
        }
    }
}

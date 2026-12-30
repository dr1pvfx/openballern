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
        let jawStyle: Float = shape == "Round" ? 1.01 : shape == "Angular" ? 1.07 : shape == "Oval" ? 0.86 : 0.935
        let jaw = jawStyle + volume*0.08
        let chin: Float = shape == "Angular" ? 1.10 : shape == "Oval" ? 0.81 : shape == "Round" ? 0.98 : 0.90
        let cheekStyle: Float = shape == "Round" ? 1.055 : shape == "Oval" ? 0.955 : 1
        let cheek = min(1.075,cheekStyle + volume*0.047)
        let tip: Float = nose == "Aquiline" ? 3.8 : nose == "Petite" ? -4 : 0
        span = nose == "Petite" ? 0.81 : nose == "Broad" ? 1.21 : 1
        let expression = kit.designValue("expression")
        brow = expression == "Focused" ? 2 : 0
        smile = expression == "Grin" ? 1 : expression == "Smile" ? 0.65 : 0
        // Blend the chin, jaw and cheek widths over several rings so no
        // face shape develops a step at the corner of the mouth or temple.
        func width(_ base: Float, _ weight: Float) -> Float {
            base * (jaw + (cheek-jaw)*weight)
        }
        rows = [
            Row(-108,6,66,-54), Row(-105,21*chin,82,-27), Row(-99,35*chin,90,1),
            Row(-91,46*jaw,94,27), Row(-84,52*jaw,92.5,40), Row(-78,56*jaw,90.5,47),
            Row(-71,width(59,0.08),94,55), Row(-64,width(62,0.22),96,61),
            Row(-56,width(65,0.42),96,68), Row(-49,width(67,0.62),95,74,2),
            Row(-45,width(68,0.74),95,78,9), Row(-42,width(69,0.83),95,81,16+tip*0.66),
            Row(-38,width(70,0.92),95,84,21+tip), Row(-34,71*cheek,95,87,22+tip),
            Row(-28,73*cheek,95,92,19+tip), Row(-21,74*(0.8*cheek+0.2),95,95,15+tip),
            Row(-13,75*(0.45*cheek+0.55),94,98,10+tip*0.75),
            Row(-5,76*(0.2*cheek+0.8),94,100,6+tip*0.40),
            Row(3,76,96,102,4), Row(12,77,98,104,1), Row(23,78,98,105),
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
        let flat = d*c*(1-c)*0.41
        let orbit = falloff((x-32)/28)
        let socket = orbit*(5.6*falloff((y+5)/19)-(3.4+brow)*falloff((y-11)/14))
        let cheek = (5.8+2.6*smile)*falloff((x-42)/31)*falloff((y+28-5*smile)/26)
        let fold = smile*falloff((x-26+0.56*(y+50))/9)*falloff((y+51)/18)
        let hollow = 2.4*falloff((x-50)/24)*falloff((y+54)/27)
        // The narrow root widens into a round tip. The alae grow out of
        // the sides of the tip below the bridge.
        let radius = 15+5*falloff((y+37)/12)+3*falloff((y-4)/21)
        let bridge = row.bridge*falloff(x/(radius*span))
        let wing = 7.8*falloff((x/span-13.5)/9)*falloff((y+40)/10)
        let muzzle = 3.8*falloff(x/33)*falloff((y+62)/18)
        let philtrum = 1.1*falloff((x-5)/5)*falloff((y+54)/8)
        return z-flat+socket-cheek+hollow+2.3*fold-bridge-wing-muzzle-philtrum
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
        let shade = rider.mix(skin,0x331325,0.42)
        let warm = rider.mix(skin,0xc63834,0.21)
        let light = rider.mix(skin,0xffddb5,0.16)
        // Put blush, reflected light and the soft shadow of the brim on
        // the skin so the landmarks read even when the sun is behind us.
        func complexion(_ x: Float,_ y: Float,_ angle: Float) -> UInt32 {
            guard angle < 1.75 else { return skin }
            let cheek = falloff((x-44)/30)*falloff((y+33-4*smile)/22)
            let tip = falloff(x/(20*span))*falloff((y+38)/10)
            let socket = falloff((x-32)/29)*falloff((y-1)/21)
            let nose = falloff(x/(22*span))*falloff((y+45)/6)
            let chin = falloff(x/23)*falloff((y+77)/7)
            let temple = falloff((angle-1.11)/0.42)*falloff((y-4)/35)
            let brim = falloff((y-39)/32)
            let ridge = falloff(x/(8*span))*falloff((y+24)/22)
            let bone = falloff((x-43)/22)*falloff((y+20)/12)
            let corner = falloff((x-28)/10)*falloff((y+62-6*smile)/9)
            var tone = rider.mix(skin,warm,max(cheek*(0.73+0.27*smile),tip*0.72))
            tone = rider.mix(tone,light,max(ridge,bone*0.85))
            tone = rider.mix(tone,shade,max(socket*0.85,nose,chin*0.72,temple*0.55,brim*0.75,corner*0.52))
            if let roots {
                let edge = -76 + 42*pow(angle/1.45,1.9)
                let jaw = min(1,max(0,(edge-y+6)/16))*min(1,max(0,(1.64-angle)*5))
                let moustache = falloff((y+55+x*x*0.011)/7)*falloff(x/35)
                tone = rider.mix(tone,roots,0.48*max(jaw,moustache*0.86))
            }
            return tone | 0x40000000
        }
        // More samples around the nose and eyes than the back of the skull.
        let side: [Float] = [0.061,0.12,0.177,0.239,0.315,0.413,0.52,0.64,0.78,0.95,1.13,1.35,1.59,1.92,2.31,2.72]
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
                    // Mirror the diagonal too. The nasal wings would
                    // otherwise catch the light differently on each side.
                    if angles[j] < 0 {
                        m.vertices += [prior[j],ring[j],prior[k],prior[k],ring[j],ring[k]]
                    } else {
                        m.vertices += [prior[j],ring[j],ring[k],prior[j],ring[k],prior[k]]
                    }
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
        let lip = kit.designRGB("lipColor") ?? mix(skin,0x852632,0.42)
        let hair = kit.designRGB("hairColor") ?? 0x352331
        let style = kit.designValue("beard")
        let beardColor = kit.designRGB("beardColor") ?? hair
        let roots = style == "Stubble" || style == "Full" || style == "Long"
        // The optional portrait mesh replaces only bare facial geometry.
        // Leave the straps, hair, helmet and mirrored shield on joint 15.
        func markFace(from first: Int, in mesh: inout WorldMesh) {
            guard mesh.closeUp else { return }
            for index in first..<mesh.vertices.count { mesh.vertices[index].rgb |= 0x02000000 }
        }
        let first = m.vertices.count
        face.draw(&m,rider:self,roots:roots ? beardColor : nil)
        mouth(&m,face,lip)
        markFace(from: first, in: &m)
        if let style = kit.cigaretteStyle { RiderCigarette.cigarette(&m, style: style) }
        hairstyle(&m,hair)
        if let style, style != "Stubble" { beard(&m,face,style,beardColor) }
        for side: Float in [-1,1] {
            let earStart = m.vertices.count
            ear(&m,side)
            markFace(from: earStart, in: &m)
            strap(&m,side,face)
            let details = m.vertices.count
            // A recessed, tapered opening under each wing. Follow the
            // bridge for every nose width, including the petite shape.
            let shadow = mix(skin,0x240e18,0.80) | 0x40000000
            func nostril(_ t: Float,_ edge: Float) -> V3 {
                let arc = 1-t*t
                let y = -44.0 + 0.9*t + arc*(0.46+edge*1.82)
                return face.point(side*(10.3+4.9*t)*face.span,y,1.15)
            }
            for i in -3..<3 {
                let a = Float(i)/3, b = Float(i+1)/3
                m.quad(nostril(a,-1),nostril(b,-1),nostril(b,1),nostril(a,1),shadow,-south)
            }
            if let freckles = kit.designValue("freckles") {
                let fleck = mix(skin,0x511b17,0.34) | 0x40000000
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
            markFace(from: details, in: &m)
        }
        glasses(&m)
        helmet(&m)
    }

    /// Smooth lip rolls with a continuous seam. The upper lip lifts away
    /// from the lower one on a grin, exposing a shaded band of enamel.
    private func mouth(_ m: inout WorldMesh,_ face: FaceProfile,_ tint: UInt32) {
        let expression = kit.designValue("expression")
        let grin = expression == "Grin", smile = expression == "Smile"
        let arch: Float = grin ? 8.6 : smile ? 6.6 : expression == "Focused" ? -1.35 : 1.65
        let width: Float = grin ? 30.5 : smile ? 28 : 25
        let seam = mix(tint,0x210c1a,0.71)
        let lower = mix(tint,skin,0.23)
        let shine = mix(lower,0xffd5bf,0.22)
        let upper = mix(tint,seam,0.26)
        func edge(_ ratio: Float) -> [WorldVertex] {
            let f = abs(ratio)
            let full = 1-f*f
            let bow = 1.8*max(0,1-abs(f-0.28)*3.2)
            let center = -64.0 + arch*f*f - 0.41*bow
            let gap = grin ? 8.2*full : 0
            let lip = center-gap*0.56
            let high = center+gap*0.44
            let seamWidth = min(1.13*full+0.20*f,4.0*full)
            let x = ratio*width
            func vertex(_ y: Float,_ lift: Float,_ angle: Float,_ color: UInt32) -> WorldVertex {
                let p = face.point(x,y,0.8+lift*full)
                let n = normalize(V3(0.56*ratio,angle,-1))
                return WorldVertex(p,color | 0x40000000,n,m.joint)
            }
            // Darken the corners progressively instead of drawing a flat,
            // white strip all the way to the ends of the smile.
            let enamel = mix(pearl,seam,0.04+0.95*f*f*f)
            return [
                vertex(lip-7.9*full,0.1,-0.65,mix(lower,skin,0.55)),
                vertex(lip-5.3*full,2.7,-0.35,lower),
                vertex(lip-3.1*full,3.8,0.21,mix(lower,shine,full)),
                vertex(lip-seamWidth,2.8,0.46,lower),
                vertex(lip-seamWidth,2.8,0,seam),
                vertex(lip,1.9,0,seam),
                vertex(lip,1.9,0,enamel),
                vertex(high,1.9,0,mix(enamel,seam,0.29)),
                vertex(high,1.9,0,seam),
                vertex(high+seamWidth,3.1,0,seam),
                vertex(high+seamWidth,3.1,-0.46,upper),
                vertex(high+3.1*full+bow*0.5,3.4,0,tint),
                vertex(high+5.25*full+bow,0.23,0.35,mix(tint,skin,0.30))
            ]
        }
        var a = edge(-1)
        for j in -10..<10 {
            let b = edge(Float(j+1)/10)
            for i in [0,1,2,4,6,8,10,11] where i != 6 || grin {
                if j > -10 { m.vertices += [a[i],a[i+1],b[i+1]] }
                if j < 9 { m.vertices += [a[i],b[i+1],b[i]] }
            }
            a = b
        }
    }

    private func eye(_ m: inout WorldMesh,_ face: FaceProfile,_ side: Float,_ hair: UInt32) {
        let style = kit.designValue("eyeStyle"), expression = kit.designValue("expression")
        let focused = expression == "Focused"
        let smiling = expression == "Smile" || expression == "Grin"
        let height: Float = style == "Open" ? 7.5 : style == "Narrow" ? 4.65 : focused ? 5.1 : 6.05
        let halfWidth: Float = 16.0
        let slope: Float = style == "Upturned" ? 2.8 : 0.4
        let crease = mix(skin,0x54202a,0.43)
        let iris = kit.designRGB("eyeColor") ?? 0x357d78
        let lash = mix(0x190f1c,hair,0.24)
        let brow = kit.designValue("browStyle")
        let arch: Float = brow == "Arched" ? 7 : 4.1
        let thickness: Float = brow == "Thick" ? 8.7 : brow == "Slim" ? 3.9 : 6.5

        func lid(_ t: Float,_ top: Bool) -> Float {
            let curve: Float = top ? 1-0.23*t : -(smiling ? 0.56 : 0.75)-0.21*t
            return -4.7+slope*t+curve*height*(1-t*t)
        }
        // Span the socket with a shallow cornea. Interpolating between
        // the corners keeps the iris round as the socket curves away.
        let inner = face.point(side*(31.5-halfWidth),lid(-1,true)).z
        let outer = face.point(side*(31.5+halfWidth),lid(1,true)).z
        func cornea(_ t: Float,_ y: Float,_ lift: Float = 0) -> V3 {
            let z = inner+(outer-inner)*(t+1)*0.5
            return V3(side*(31.5+halfWidth*t)*0.001,y*0.001,z-0.0036*(1-t*t)-lift*0.001)
        }
        func row(_ t: Float) -> [V3] {
            let low = lid(t,false), high = lid(t,true)
            let arc = 1-t*t
            let x = side*(31.5+halfWidth*t)
            let lashWidth = (1.85+0.78*t)*min(1,(t+1)*2.1,(1-t)*4.5)
            let ridge = high+lashWidth+3.9*arc
            let slope: Float = focused ? 5.8 : smiling ? -2.0 : -0.8
            let browY: Float = (smiling ? 10.4 : 9.4)+slope*t+arch*arc*(1+0.52*t)
            let taper = min(1,(1-t)*1.8,0.22+(t+1)*3.6)
            let w = thickness*(0.66+0.4*arc-0.26*t)*taper
            let bx = side*(33+21.5*t)
            return [
                face.point(x,low-4.3*arc,0.9),cornea(t,low-1.25*arc,0.36),
                cornea(t,low),cornea(t,high-2.0*arc),cornea(t,high),
                cornea(t,high+lashWidth,0.1),face.point(x,ridge,0.6),
                face.point(x,ridge+1.25*arc,1),
                face.point(bx,browY-0.5*w,1.3),face.point(bx,browY,2.4),face.point(bx,browY+0.5*w,1.3)
            ]
        }
        // Store the upper lid's blink displacement (in 16 mm units) in
        // the normal's XY channels. Leave its crease and the brow fixed.
        func eyelid(_ points: [V3], _ index: Int, _ tint: UInt32) -> WorldVertex {
            let closed = points[2] - points[4] + V3(0,-0.0007,-0.0004)
            let move = index == 6 ? V3.zero : closed / 0.016
            let n = V3(min(1,max(-1,move.y)),min(1,max(-1,move.z)),-1)
            return WorldVertex(points[index]-south*0.0018,tint | 0x0c000000,n,15)
        }
        var prev = row(-1)
        for i in -8..<8 {
            let next = row(Float(i+1)/8)
            let t = (Float(i)+0.5)/8
            let corner = t*t
            let sclera = mix(0xfaf4e9,0xac7970,corner*0.72)
            let waterline = mix(crease,lash,0.10+0.45*max(0,t))
            let browTint = mix(hair,skin,0.035+0.27*corner)
            let shades = [mix(skin,crease,0.31) | 0x40000000,waterline,
                          sclera,mix(sclera,0x613d48,0.40),lash,
                          mix(skin,crease,0.53) | 0x40000000,crease]
            for j in shades.indices {
                let rgb = shades[j]
                if j == 4 || j == 5 {
                    let a = eyelid(prev,j,rgb), b = eyelid(next,j,rgb)
                    let c = eyelid(next,j+1,rgb), d = eyelid(prev,j+1,rgb)
                    m.vertices += [a,b,c,a,c,d]
                } else {
                    m.quad(prev[j],next[j],next[j+1],prev[j+1],rgb,-south)
                }
            }
            m.quad(prev[8],next[8],next[9],prev[9],mix(browTint,lash,0.31),-south)
            m.quad(prev[9],next[9],next[10],prev[10],browTint,-south)
            prev = next
        }

        // Clip the limbal ring, iris, pupil and catchlights to both lids.
        // Keep every layer behind the moving lash even in a full blink.
        func disc(_ x: Float,_ y: Float,_ radius: Float,_ color: UInt32,_ layer: Float,
                  lower: UInt32? = nil, steps: Int = 16) {
            func sample(_ dx: Float,_ dy: Float) -> V3 {
                let t = (x+dx*radius)/halfWidth
                return cornea(t,min(lid(t,true),max(lid(t,false),y+dy*radius)),layer)
            }
            // The lid shades the top of the iris. Blend toward the
            // reflected light along its lower edge, with no horizontal seam.
            func vertex(_ x: Float,_ y: Float) -> WorldVertex {
                let tint = lower.map { mix(color,$0,max(0,-y)) } ?? color
                let normal = normalize(V3(side*0.35,0,-1))
                return WorldVertex(sample(x,y),tint,normal,m.joint)
            }
            let center = vertex(0,0)
            var last = vertex(1,0)
            for i in 1...steps {
                let a = Float(i)*2 * .pi / Float(steps)
                let next = vertex(cos(a),sin(a))
                m.vertices += [center,last,next]
                last = next
            }
        }
        let gaze: Float = -1.15
        disc(gaze,-3.45,7.15,mix(iris,ink,0.82),0.44)
        disc(gaze,-3.45,6.15,iris,0.76,lower:mix(iris,pearl,0.42))
        disc(gaze,-3.45,3.7,0x110e1a,1.04)
        disc(gaze+side*2.3,-1.65,1.48,pearl,1.37,steps:10)
        disc(gaze-side*2.9,-5.65,0.8,0xbddeee,1.37,steps:7)
    }

    private func ear(_ m: inout WorldMesh,_ side: Float) {
        let warm = mix(skin,0xa93427,0.22) | 0x40000000
        let shade = mix(skin,0x721e22,0.39) | 0x40000000
        let fold = mix(skin,0x401623,0.55) | 0x40000000
        func p(_ x: Float,_ y: Float,_ z: Float) -> V3 { V3(side*x,y,z)*0.001 }
        // Round the helix into the lobe with a continuous rim normal.
        // Each station gives its radius, height off the scalp and tint.
        let stations: [(Float,Float,UInt32)] = [
            (0,80,fold),(0.34,83,fold),(0.49,87,warm),(0.72,85,shade),
            (0.87,88,skin),(1,84,warm),(0.8,73,warm),(0,69,skin)
        ]
        func surface(_ n: Int,_ station: Int) -> V3 {
            let t = Float(n)*Float.pi/7
            let (r,x,_) = stations[station]
            let y = sin(t)*r
            let z = cos(t)*r*(15.5+4*y)
            let lobe = max(0,-y-0.25)
            let concha = max(0,1-r*1.35)
            return p(x+2*y+0.11*z-4*lobe,-18+28*y-concha*4,4+z+4*y-concha*4)
        }
        func section(_ j: Int) -> [WorldVertex] {
            stations.indices.map { k in
                let normal: V3
                if k == 0 { normal = east*side }
                else if k == stations.count-1 { normal = -east*side }
                else {
                    let radial = surface(j,k+1)-surface(j,k-1)
                    let tangent = surface(j+1,k)-surface(j-1,k)
                    normal = normalize(cross(tangent,radial))*side
                }
                return WorldVertex(surface(j,k),stations[k].2,normal,m.joint)
            }
        }
        var previous = section(0)
        for j in 1...14 {
            let next = section(j%14)
            for k in 1..<stations.count {
                if k > 1 { m.vertices += [previous[k-1],next[k-1],next[k]] }
                if k < stations.count-1 { m.vertices += [previous[k-1],next[k],previous[k]] }
            }
            previous = next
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
        let expression = kit.designValue("expression")
        let drop: Float = expression == "Grin" ? 1.8 : expression == "Smile" ? 4.2 : 10.5
        for side: Float in [-1,1] {
            var last = [WorldVertex]()
            for i in 0...10 {
                // Part the moustache at the philtrum, then sweep the tips
                // out along the upper lip as the smile lifts the corners.
                let t = Float(i)/10
                let x = side*31*t
                let y: Float = -54.4-drop*t*t
                let h = (2.4+2.6*sin(.pi*t))*(1-t*t*t)
                let layer = 1.2+5.5*(1-t*t)
                func vertex(_ dy: Float,_ lift: Float,_ tilt: Float,_ color: UInt32) -> WorldVertex {
                    let n = normalize(V3(side*t*0.52,tilt,-1))
                    return WorldVertex(face.point(x,y+dy*h,lift),color,n,m.joint)
                }
                let next = [vertex(1,0.5,0.74,shadows),vertex(0.52,layer,0.28,lights),
                            vertex(-0.74,layer,-0.22,hair),vertex(-1,0.75,-0.72,shadows)]
                if i > 0 {
                    for j in 0..<3 {
                        m.vertices += [last[j],last[j+1],next[j+1],last[j],next[j+1],next[j]]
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
            let tip = point + (narrow ? 0.011*v*v : turn*(long ? 0.035 : 0.016))
            let shade: Float = i.isMultiple(of:2) ? 0 : 0.001
            // Follow each rider's jaw past the corner before returning
            // under the chin. Fixed-width rings can disappear into a wide
            // jaw and expose a crescent of skin between beard and strap.
            let corner = face.jaw(u,-102+18*turn,9)
            let turnUnder = face.jaw(u,-104+12*turn,10)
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
        // Smooth across the chin while keeping narrow streaks in the
        // direction of growth. The silhouette still follows the jaw.
        let strands = (-13...13).map(strand)
        func section(_ i: Int) -> [WorldVertex] {
            let path = strands[i]
            let left = strands[max(0,i-1)], right = strands[min(i+1,strands.count-1)]
            let streak = i.isMultiple(of:4) ? mix(hair,lights,0.65) : hair
            return path.indices.map { j in
                let along = path[max(0,j-1)] - path[min(j+1,path.count-1)]
                let normal = normalize(cross(along,right[j]-left[j]))
                let color = j >= 6 ? shadows : j < 2 ? hair : streak
                return WorldVertex(path[j],color,normal,m.joint)
            }
        }
        var previous = section(0)
        for i in 1..<strands.count {
            let next = section(i)
            for j in 1..<next.count {
                m.vertices += [previous[j-1],previous[j],next[j],previous[j-1],next[j],next[j-1]]
            }
            previous = next
        }
        for side in [-1,1] {
            let profile = strands[side < 0 ? 0 : strands.count-1]
            // Fan around the bend, so the cap clears the corner of the
            // jaw even where the helmet strap runs below the ear.
            let anchor = (profile[4]+profile[7])*0.5 + east*Float(side)*0.004
            for j in profile.indices {
                m.face(anchor,profile[j],profile[(j+1)%profile.count],shadows,east*Float(side))
            }
        }
    }
}

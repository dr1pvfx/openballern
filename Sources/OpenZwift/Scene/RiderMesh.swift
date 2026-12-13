import Foundation
import simd

/// All tailoring dimensions are in millimetres. Cloth, print and anatomy
/// use the same cross sections, including on a custom-sized rider.
struct RiderMesh {
    let kit: RiderKit
    let body: RiderBody
    let size: Cyclist.Proportions
    let shape: RiderAnatomy

    init(kit: RiderKit, body: RiderBody = .standard) {
        self.kit = kit
        self.body = body
        size = Cyclist.Proportions(body)
        shape = RiderAnatomy(body, kit: kit)
    }

    let ink: UInt32 = 0x101729, graphite: UInt32 = 0x293449, pearl: UInt32 = 0xfffcf1
    // Flags for the sprint jersey and the skin material in the Metal shader.
    var jersey: UInt32 { kit.jerseyRGB | 0x01000000 }
    var trim: UInt32 {
        kit.designRGB("graphicColor") ?? (kit.designRGB("jerseyColor") == nil ? kit.jersey.marking : contrast(jersey))
    }
    var accent: UInt32 { kit.designRGB("accentColor") ?? 0x4eedcf }
    var shorts: UInt32 { kit.designRGB("shortsColor") ?? kit.shorts.rgb }
    var skin: UInt32 { (kit.designRGB("skinColor") ?? kit.skin.rgb) | 0x40000000 }

    struct Ring {
        var y, w, d, z, tilt, x, front, back: Float
        var fabric: UInt32?
        init(_ y: Float, _ w: Float, _ d: Float, _ z: Float = 0, _ fabric: UInt32? = nil,
             tilt: Float = 0, x: Float = 0, front: Float = 0, back: Float = 0) {
            (self.y,self.w,self.d,self.z,self.fabric) = (y,w,d,z,fabric)
            (self.tilt,self.x,self.front,self.back) = (tilt,x,front,back)
        }

        // Separate the scapulae, calf heads etc. with broad lobes on either
        // side of the centre line. The slope is continuous at the sides.
        func surface(_ u: Float, _ f: Float) -> V3 {
            let contour = (f < 0 ? front : back) * u*u*f*f
            let depth = d*f + (f < 0 ? -contour : contour)
            return V3(x+u*w,y+tilt*f,z+depth)*0.001
        }

        func normalTangent(_ u: Float, _ f: Float) -> V3 {
            let derivative = 2*u*f*(u*u-f*f)
            let slope = derivative * (f < 0 ? -front : back)
            return V3(-w*f,tilt*u,d*u+slope)
        }

        func scaled(_ factor: Float) -> Ring {
            var row = self
            row.y *= factor
            row.tilt *= factor
            return row
        }

        func towards(_ other: Ring, at height: Float, fabric: UInt32? = nil) -> Ring {
            let f = (height-y) / max(0.001, other.y-y)
            func lerp(_ a: Float, _ b: Float) -> Float { a + (b-a)*f }
            return Ring(height,lerp(w,other.w),lerp(d,other.d),lerp(z,other.z),fabric,
                        tilt:lerp(tilt,other.tilt),x:lerp(x,other.x),
                        front:lerp(front,other.front),back:lerp(back,other.back))
        }
    }

    /// The two ends of a hinge share the same vertices, with one joint
    /// transform for the entire circumference at the bend. The shorts-to-
    /// torso transition uses the same principle but bridges two joint spaces.
    func sweep(_ mesh: inout WorldMesh, _ color: UInt32, _ rows: [Ring],
               n: Int = 16, start: Int8? = nil, end: Int8? = nil, pelvis: [Ring] = []) {
        let sections = pelvis + rows
        var previous = [(V3,V3,Int8)]()
        var tint = color
        for (index,r) in sections.enumerated() {
            let below = index == 0 || index == pelvis.count ? r : sections[index-1]
            let above = index+1 == sections.count || index+1 == pelvis.count ? r : sections[index+1]
            let seam = index == 0 ? start : (index == sections.count-1 ? end : nil)
            let joint: Int8 = index < pelvis.count ? 26 : mesh.joint
            var current = [(V3,V3,Int8)]()
            current.reserveCapacity(n)
            for j in 0..<n {
                let t = Float(j) * (2 * .pi / Float(n))
                let x = cos(t), z = sin(t)
                var p = r.surface(x,z)
                let tangent = r.normalTangent(x,z)
                let axis = above.surface(x,z)-below.surface(x,z)
                let normal: V3
                if seam != nil {
                    p.y = 0
                    normal = V3(x,0,z)
                } else {
                    normal = normalize(cross(axis,tangent))
                }
                current.append((p,normal,seam ?? joint))
            }
            if seam == nil && (index == 0 || index == sections.count-1) {
                let center = r.surface(0,0)
                let savedJoint = mesh.joint
                mesh.joint = joint
                for j in 0..<n {
                    mesh.face(center,current[j].0,current[(j+1)%n].0,tint,index == 0 ? -up : up)
                }
                mesh.joint = savedJoint
            }
            if index > 0 {
                for j in 0..<n {
                    let k = (j+1) % n
                    let a = previous[j], b = current[j], c = current[k], d = previous[k]
                    let v0 = WorldVertex(a.0,tint,a.1,a.2)
                    let v2 = WorldVertex(c.0,tint,c.1,c.2)
                    mesh.vertices.append(v0)
                    mesh.vertices.append(.init(b.0,tint,b.1,b.2))
                    mesh.vertices.append(v2)
                    mesh.vertices.append(v0)
                    mesh.vertices.append(v2)
                    mesh.vertices.append(.init(d.0,tint,d.1,d.2))
                }
            }
            previous = current
            tint = r.fabric ?? tint
        }
    }

    /// Cuffs and sock tops subdivide the original limb profile.
    func fabric(_ rows: [Ring], changes: [(Float, UInt32)]) -> [Ring] {
        var result = rows
        for (height, color) in changes {
            guard let index = result.firstIndex(where: { $0.y >= height }), index > 0 else { continue }
            let a = result[index - 1], b = result[index]
            if abs(b.y-height) < 0.01 { result[index].fabric = color }
            else if abs(a.y-height) < 0.01 { result[index-1].fabric = color }
            else { result.insert(a.towards(b,at:height,fabric:color), at:index) }
        }
        return result
    }

    func append(to m: inout WorldMesh) {
        torso(&m)
        head(&m)
        for i: Int8 in 0...1 {
            leg(&m,i)
            shoe(&m,i)
            arm(&m,i)
            hand(&m,i)
        }
    }

    private func torso(_ m: inout WorldMesh) {
        // Upper shorts follow the back when the rider tucks, lower shorts
        // stay planted on the saddle. The shared strip eliminates the old
        // intersection between a rotating torso cap and a spherical pelvis.
        m.joint = 5
        let p = shape.pelvis
        let rear = shape.seat
        let pelvis = [
            Ring(-105,42*p,53,24),
            Ring(-101,84*p,76*rear,23,tilt:1,back:13),
            Ring(-94,114*p,95*rear,21,tilt:5,back:19),
            Ring(-81,132*p,111*rear,19,tilt:12,back:24),
            Ring(-67,149*p,123*rear,17,tilt:22,back:29),
            Ring(-51,158*p,129*rear,15,tilt:36,back:32),
            Ring(-34,164*p,130*rear,11,tilt:50,back:33),
            Ring(-15,166*p,119*rear,8,tilt:65,back:31),
            Ring(3,167*p,102*rear,3,tilt:75,back:26)
        ]
        let w = shape.waist, a = shape.abdomen
        let c = shape.chest, d = shape.depth, neck = shape.neck
        let collar = kit.designRGB("collarColor") ?? trim
        let style = kit.designValue("collarStyle")
        let mid = 0.57*p + 0.43*w
        let ribs = 0.5*(w+c)
        let inward = (a > 1 ? 51 : 18) * (a - 1)
        let scapula = 24 * shape.definition
        var rows = [
            Ring(35,166*p,117*rear,11,tilt:-18,back:18),
            Ring(55,164*p,113*rear,14,tilt:-6,back:14),
            Ring(79,161*p,111*rear,14,kit.designRGB("hemColor") ?? ink,tilt:1,back:10),
            Ring(93,158*p,110*rear,14-inward*0.19,jersey,tilt:3,back:8),
            Ring(120,151*mid,108*(a+rear)*0.5,16-inward*0.5,tilt:4,back:6),
            Ring(153,144*(mid+w)*0.5,109*a,16-inward,back:6),
            Ring(186,139*w,111*a,18-inward,back:8),
            Ring(226,136*w,111*a,24-inward,back:10),
            Ring(275,140*w,113*a,30-inward,back:11),
            Ring(325,150*ribs,112*(a+d)*0.5,43-inward*0.5,back:13),
            Ring(376,161*c,115*d,49,front:9,back:16),
            Ring(414,171*c,118*d,48,front:18,back:scapula),
            Ring(453,177*c,120*d,40,front:22,back:scapula),
            Ring(490,184*c,117*d,28,front:22,back:scapula),
            Ring(521,189*c,110*d,17,front:15,back:scapula),
            Ring(548,186*c,99*d,9,front:8,back:18),
            Ring(568,172*c,88*d,2,back:14),
            Ring(583,152*c,77*d,-1,style == "Crew" ? collar : nil,back:8),
            Ring(597,115*c,68*neck,-2), Ring(611,82*neck,63*neck,3),
            Ring(616,76*neck,61*neck,5,collar), Ring(629,73*neck,60*neck,8)
        ]
        if style == "High" { rows += [Ring(644,70*neck,61*neck,14), Ring(655,69*neck,60*neck,17)] }
        sweep(&m,shorts,rows.map { $0.scaled(size.torso) },n:32,pelvis:pelvis)
        let base = 610*size.torso
        sweep(&m,skin,[
            Ring(base-12,71*neck,60*neck), Ring(base+16,66*neck,56*neck,8),
            Ring(base+43,60*neck,54*neck,17), Ring(base+85,60*neck,55*neck,23),
            Ring(base+118,59*neck,59*neck,30), Ring(base+136,28,32,34)
        ],n:18)
        jerseyArt(&m,rows)
    }
}

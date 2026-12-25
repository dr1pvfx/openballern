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
    // Flags for the sprint jersey, bib shorts and skin in the Metal shader.
    var jersey: UInt32 { kit.jerseyRGB | 0x01000000 }
    var trim: UInt32 {
        kit.designRGB("graphicColor") ?? (kit.designRGB("jerseyColor") == nil ? kit.jersey.marking : contrast(jersey))
    }
    var accent: UInt32 { kit.designRGB("accentColor") ?? 0x4eedcf }
    var shorts: UInt32 { (kit.designRGB("shortsColor") ?? kit.shorts.rgb) | 0x02000000 }
    var skin: UInt32 { (kit.designRGB("skinColor") ?? kit.skin.rgb) | 0x40000000 }

    struct Ring {
        var y, w, d, z, tilt, x, front, back, roll: Float
        var fabric: UInt32?
        init(_ y: Float, _ w: Float, _ d: Float, _ z: Float = 0, _ fabric: UInt32? = nil,
            tilt: Float = 0, x: Float = 0, front: Float = 0, back: Float = 0, roll: Float = 0) {
            (self.y,self.w,self.d,self.z,self.fabric) = (y,w,d,z,fabric)
            (self.tilt,self.x,self.front,self.back) = (tilt,x,front,back)
            self.roll = roll
        }

        // Separate the scapulae, calf heads etc. with broad lobes on either
        // side of the centre line. The slope is continuous at the sides.
        func surface(_ u: Float, _ f: Float) -> V3 {
            let contour = (f < 0 ? front : back) * u*u*f*f
            let depth = d*f + (f < 0 ? -contour : contour)
            return V3(x+u*w,y+tilt*f+roll*u,z+depth)*0.001
        }

        func normalTangent(_ u: Float, _ f: Float) -> V3 {
            let derivative = 2*u*f*(u*u-f*f)
            let slope = derivative * (f < 0 ? -front : back)
            return V3(-w*f,tilt*u-roll*f,d*u+slope)
        }

        func scaled(_ factor: Float) -> Ring {
            var row = self
            row.y *= factor
            row.tilt *= factor
            row.roll *= factor
            return row
        }

        func towards(_ other: Ring, at height: Float, fabric: UInt32? = nil) -> Ring {
            let f = (height-y) / max(0.001, other.y-y)
            func lerp(_ a: Float, _ b: Float) -> Float { a + (b-a)*f }
            return Ring(height,lerp(w,other.w),lerp(d,other.d),lerp(z,other.z),fabric,
                        tilt:lerp(tilt,other.tilt),x:lerp(x,other.x),
                        front:lerp(front,other.front),back:lerp(back,other.back),roll:lerp(roll,other.roll))
        }
    }

    /// The two ends of a hinge share the same vertices, with one joint
    /// transform for the entire circumference at the bend. The shorts-to-
    /// torso transition uses the same principle but bridges two joint spaces.
    func sweep(_ mesh: inout WorldMesh, _ color: UInt32, _ rows: [Ring],
               n: Int = 16, start: Int8? = nil, end: Int8? = nil, pelvis: [Ring] = [],
               limb: Limb? = nil) {
        // The central ring is shared. Each half adds a rim on the same
        // bisector to round off the kneecap or the tip of the elbow.
        var sections = pelvis + rows
        if start != nil { sections.insert(rows[0],at:0) }
        if end != nil { sections.append(rows[rows.count-1]) }
        let directions = (0..<n).map { j -> SIMD2<Float> in
            let t = Float(j) * (2 * .pi / Float(n))
            return SIMD2(cos(t),sin(t))
        }
        // Sample the shaped surface once, including rows inserted at
        // clothing seams. Their normals come from the same surface.
        let grid = limb.map { limb in
            sections.map { row in directions.map { limb.sample(row,$0.x,$0.y) } }
        }
        var previous = [(V3,V3,Int8)]()
        var tint = color
        for (index,r) in sections.enumerated() {
            let below = index == 0 || index == pelvis.count ? r : sections[index-1]
            let above = index+1 == sections.count || index+1 == pelvis.count ? r : sections[index+1]
            let seam = index < 2 ? start : (index >= sections.count-2 ? end : nil)
            let joint: Int8 = index < pelvis.count ? 26 : mesh.joint
            var current = [(V3,V3,Int8)]()
            current.reserveCapacity(n)
            for j in 0..<n {
                let x = directions[j].x, z = directions[j].y
                var p = grid?[index][j].point ?? r.surface(x,z)
                let normal: V3
                if let seam {
                    let knee = seam == 22 || seam == 23
                    let outside: Float = knee ? 1 : -1
                    let curve = max(0,z*outside)
                    let rim: Float = index == 1 ? 1 : index == sections.count-2 ? -1 : 0
                    // Leave the inner crease narrow even in deep flexion.
                    p.y = rim*(0.0006 + (knee ? 0.016 : 0.009)*curve)
                    p.z += outside*(knee ? 0.0032 : 0.0018)*curve*curve*(1-abs(rim))
                    normal = normalize(V3(x,0.36*rim*curve,z))
                } else if let grid {
                    let ring = grid[index]
                    let tangent = ring[(j+1)%n].point-ring[(j+n-1)%n].point
                    let axis = grid[min(index+1,grid.count-1)][j].point-grid[max(0,index-1)][j].point
                    // The shaders normalize after posing. Use packed normal
                    // length for the contraction weight without another
                    // attribute or any change to jersey and skin colours.
                    normal = normalize(cross(axis,tangent)) * (1-0.4*ring[j].flex)
                } else {
                    let axis = above.surface(x,z)-below.surface(x,z)
                    normal = normalize(cross(axis,r.normalTangent(x,z)))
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
        let glutes = 42 + 53*shape.definition
        let pelvis = [
            Ring(-105,42*p,53,24),
            Ring(-101,84*p,76*rear,23,tilt:1,back:13),
            Ring(-94,114*p,95*rear,21,tilt:5,back:glutes*0.23),
            Ring(-81,132*p,111*rear,19,tilt:12,back:glutes*0.42),
            Ring(-67,149*p,122*rear,15,tilt:22,back:glutes*0.71),
            Ring(-51,158*p,126*rear,11,tilt:36,back:glutes*0.94),
            Ring(-34,163*p,126*rear,8,tilt:50,back:glutes),
            Ring(-15,166*p,117*rear,5,tilt:65,back:glutes*0.89),
            Ring(3,167*p,105*rear,2,tilt:75,back:glutes*0.63)
        ]
        let w = shape.waist, a = shape.abdomen
        let c = shape.chest, d = shape.depth, neck = shape.neck
        let collar = kit.designRGB("collarColor") ?? trim
        let style = kit.designValue("collarStyle")
        let mid = 0.57*p + 0.43*w
        let ribs = 0.5*(w+c)
        let inward = (a > 1 ? 51 : 18) * (a - 1)
        // A broad curve from the rear pockets into the rib cage, then
        // two shoulder blades rolling forward on either side of the spine.
        let scapula = 30 + 43*shape.definition
        let pecs = 19 + 34*shape.definition
        var rows = [
            Ring(35,166*p,119*rear,13,tilt:-18,back:glutes*0.41),
            Ring(55,164*p,116*rear,16,tilt:-6,back:20),
            Ring(79,161*p,113*rear,20,kit.designRGB("hemColor") ?? ink,tilt:1,back:14),
            Ring(93,158*p,112*rear,22-inward*0.19,jersey,tilt:3,back:11),
            Ring(120,151*mid,111*(a+rear)*0.5,26-inward*0.5,tilt:4,back:8),
            Ring(153,144*(mid+w)*0.5,111*a,30-inward,back:7),
            Ring(186,139*w,111*a,35-inward,back:8),
            Ring(226,136*w,111*a,41-inward,back:13),
            Ring(275,140*w,113*a,46-inward,back:18),
            Ring(325,153*ribs,114*(a+d)*0.5,49-inward*0.5,back:24),
            Ring(376,164*c,116*d,49,front:pecs*0.22,back:scapula*0.49),
            Ring(414,174*c,118*d,46,front:pecs*0.70,back:scapula*0.76),
            Ring(453,179*c,120*d,39,front:pecs,back:scapula*0.94),
            Ring(490,183*c,118*d,31,front:pecs*0.91,back:scapula),
            Ring(521,187*c,113*d,23,front:pecs*0.66,back:scapula*0.93),
            Ring(548,183*c,104*d,17,tilt:2,front:pecs*0.43,back:scapula*0.74),
            Ring(568,174*c,95*d,11,tilt:5,front:pecs*0.21,back:scapula*0.55),
            Ring(583,158*c,85*d,7,style == "Crew" ? collar : nil,tilt:7,back:26),
            Ring(597,130*c,73*neck,6,tilt:9,back:17),
            Ring(611,92*neck,65*neck,7,tilt:9,back:8),
            Ring(616,76*neck,62*neck,8,collar,tilt:9),
            Ring(629,73*neck,60*neck,9,tilt:8)
        ]
        if style == "High" {
            rows += [Ring(644,70*neck,61*neck,14,tilt:6), Ring(655,69*neck,60*neck,17,tilt:4)]
        }
        sweep(&m,shorts,rows.map { $0.scaled(size.torso) },n:32,pelvis:pelvis)
        let base = 610*size.torso
        sweep(&m,skin,[
            Ring(base-12,71*neck,60*neck,6), Ring(base+16,67*neck,56*neck,10,front:8),
            Ring(base+43,59*neck,53*neck,17,front:13), Ring(base+85,58*neck,54*neck,23,front:7),
            Ring(base+118,59*neck,59*neck,30), Ring(base+136,28,32,34)
        ],n:18)
        jerseyArt(&m,rows)
    }
}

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
        var drop: Float
        init(_ y: Float, _ w: Float, _ d: Float, _ z: Float = 0, _ fabric: UInt32? = nil,
            tilt: Float = 0, x: Float = 0, front: Float = 0, back: Float = 0, roll: Float = 0, drop: Float = 0) {
            (self.y,self.w,self.d,self.z,self.fabric) = (y,w,d,z,fabric)
            (self.tilt,self.x,self.front,self.back) = (tilt,x,front,back)
            self.roll = roll
            self.drop = drop
        }

        // Separate the scapulae, calf heads etc. with broad lobes on either
        // side of the centre line. The slope is continuous at the sides.
        func surface(_ u: Float, _ f: Float) -> V3 {
            let contour = (f < 0 ? front : back) * u*u*f*f
            let depth = d*f + (f < 0 ? -contour : contour)
            return V3(x+u*w,y+tilt*f+roll*u-drop*f*f,z+depth)*0.001
        }

        func normalTangent(_ u: Float, _ f: Float) -> V3 {
            let derivative = 2*u*f*(u*u-f*f)
            let slope = derivative * (f < 0 ? -front : back)
            return V3(-w*f,(tilt-2*drop*f)*u-roll*f,d*u+slope)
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

    // The two legs and the seat share one boundary in pelvis space.
    // Sixteen edges follow each hip. The four remaining edges of each
    // opening meet under the saddle, avoiding separate thigh caps.
    typealias Vertex = (V3,V3,Int8)

    func bibEdge(_ step: Int,_ side: Float) -> Vertex {
        let j = step > 10 ? step-20 : step
        let p = shape.pelvis, d = shape.seat
        let point, normal: V3
        if abs(j) <= 8 {
            let angle = Float(j) * .pi / 16
            let x = abs(j) == 8 ? 0 : cos(angle)*side
            let z = -sin(angle)
            let back = max(0,z), front = max(0,-z)
            let depth = z*(front > 0 ? 83 : 53) + 77*back*x*x
            point = V3(162*p*x,-29-62*z*z-11*back,depth*d)
            normal = V3(0.82*x,-0.83*back-0.18*front,0.40*back-0.95*front)
        } else {
            let z: Float = j == 9 ? -49 : j == 10 ? -11 : 21
            point = V3(0,-104,z*d)
            normal = V3(0,-1,z*0.006)
        }
        return (point*0.001,normalize(normal),26)
    }

    /// The two ends of a hinge share the same vertices, with one joint
    /// transform for the entire circumference at the bend. The shorts-to-
    /// torso transition uses the same principle but bridges two joint spaces.
    @discardableResult
    func sweep(_ mesh: inout WorldMesh, _ color: UInt32, _ rows: [Ring],
               n: Int = 16, start: Int8? = nil, end: Int8? = nil, pelvis: [Ring] = [],
               limb: Limb? = nil, root: [Vertex] = [], armholes: ClosedRange<Int>? = nil,
               shoulderBind: simd_float4x4? = nil) -> [[Vertex]] {
        // The central ring is shared. Each half adds a rim on the same
        // bisector to round off the kneecap or the tip of the elbow.
        // Only subdivide the jersey below the armholes. The shoulders, knees
        // and pelvis use fixed ring counts to share edges across joints.
        let detailed = mesh.closeUp && armholes != nil
        var sections = pelvis
        for (i, row) in rows.enumerated() {
            if detailed, i > 0, row.y > 93, row.y < 380 {
                let previous = rows[i-1]
                let count = max(1, Int(ceil((row.y - previous.y) / 4)))
                for j in 1..<count {
                    let y = previous.y + Float(j) * (row.y - previous.y) / Float(count)
                    sections.append(previous.towards(row, at: y))
                }
            }
            sections.append(row)
        }
        let extraRows = sections.count - pelvis.count - rows.count
        if start != nil { sections.insert(rows[0],at:0) }
        if end != nil { sections.append(rows[rows.count-1]) }
        let directions = (0..<n).map { j -> SIMD2<Float> in
            let t = Float(j) * (2 * .pi / Float(n))
            return SIMD2(cos(t),sin(t))
        }
        // Sample the shaped surface once, including rows inserted at
        // clothing seams. Their normals come from the same surface.
        let grid = limb.map { limb in
            var points = sections.map { row in directions.map { limb.sample(row,$0.x,$0.y) } }
            if let shoulderBind {
                // In the neutral riding pose, round the shoulder out from
                // the chest to meet the tangent of the sleeve. The inner
                // edge stays short so it clears the armpit as the arm bends.
                let cap = (1...3).map { step in
                    let t = Float(step)/4, s = 1-t
                    return directions.indices.map { j in
                        let a = shoulderBind.point(root[j].0)
                        let b = points[0][j].point
                        let tangent = normalize(points[1][j].point-b)
                        let lift = 0.21 + 0.31*max(0,directions[j].x*limb.side)
                        let control = b - tangent*(distance(a,b)*lift)
                        return (point: a*(s*s) + control*(2*s*t) + b*(t*t), flex: Float(0))
                    }
                }
                points.insert(contentsOf:cap,at:0)
                sections.insert(contentsOf: Array(repeating:rows[0],count:cap.count),at:0)
            }
            return points
        }
        var shoulders = [[Vertex]]()
        var previous = root
        var tint = color
        for (index,r) in sections.enumerated() {
            let below = index == 0 || index == pelvis.count ? r : sections[index-1]
            let above = index+1 == sections.count || index+1 == pelvis.count ? r : sections[index+1]
            let seam = index < 2 ? start : (index >= sections.count-2 ? end : nil)
            let joint: Int8 = index < pelvis.count ? 26 : mesh.joint
            var current = [Vertex]()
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
                } else if detailed && r.y > 93 && r.y < 350 {
                    // Tension ripples at the waist fade before the shoulders.
                    // Keep the relief within the 2 mm clearance of the print.
                    func cloth(_ row: Ring, _ x: Float, _ z: Float) -> V3 {
                        let y = row.y / size.jerseyScale
                        let weight = max(0, 1 - abs(y - 204) / 104) * (0.32 + 0.68*x*x)
                        let t = y * 0.19 + 4.5*x + 7*z*z + 1.2*sin(0.048*y + z)
                        let fold = 0.00094 * sin(t) + 0.00053 * sin(1.76*t + x)
                        return row.surface(x,z) + V3(x,0,z) * (weight * fold)
                    }
                    p = cloth(r, x, z)
                    let axis = cloth(above, x, z) - cloth(below, x, z)
                    let around = cloth(r, x-0.01*z, z+0.01*x) - cloth(r, x+0.01*z, z-0.01*x)
                    normal = normalize(cross(axis, around))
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
            if seam == nil && ((index == 0 && root.isEmpty) || index == sections.count-1) {
                let center = r.surface(0,0)
                let savedJoint = mesh.joint
                mesh.joint = joint
                for j in 0..<n {
                    mesh.face(center,current[j].0,current[(j+1)%n].0,tint,index == 0 ? -up : up)
                }
                mesh.joint = savedJoint
            }
            // Save the actual jersey vertices at the armholes. Each
            // opening cuts five columns by four strips from the chest.
            let inShoulder = armholes?.contains(index-pelvis.count-extraRows) == true
            if inShoulder { shoulders.append(current) }
            if !previous.isEmpty {
                for j in 0..<n {
                    if inShoulder && shoulders.count > 1 &&
                        (j < 2 || j >= 29 || (14..<19).contains(j)) { continue }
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
        return shoulders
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
        let shoulders = torso(&m)
        head(&m)
        let bind = Cyclist.skeleton(matrix_identity_float4x4,phase:0,roll:0,activity:0,model:kit.model,
                                    crankLength:kit.crankLength,body:body)
        for i: Int8 in 0...1 {
            leg(&m,i)
            shoe(&m,i)
            let shoulderBind = bind[12+3*Int(i)].inverse * bind[1]
            arm(&m,i,root:shoulders[Int(i)],bind:shoulderBind)
            hand(&m,i)
        }
    }

    private func torso(_ m: inout WorldMesh) -> [[Vertex]] {
        // Upper shorts follow the back when the rider tucks, lower shorts
        // stay planted on the saddle. The shared strip eliminates the old
        // intersection between a rotating torso cap and a spherical pelvis.
        m.joint = 5
        let p = shape.pelvis
        let rear = shape.seat
        let glutes = 36 + 34*shape.definition
        let opening = (0..<32).map { j in
            j <= 8 ? bibEdge(-j,1) : j <= 24 ? bibEdge(j-16,-1) : bibEdge(32-j,1)
        }
        let pelvis = [
            Ring(-24,163*p,85*rear,-3,tilt:-5,back:glutes*0.51,drop:61),
            Ring(-21,163*p,93*rear,1,tilt:1,back:glutes*0.63,drop:58),
            Ring(-13,164*p,102*rear,6,tilt:13,back:glutes*0.80,drop:52),
            Ring(-5,164*p,108*rear,8,tilt:28,back:glutes,drop:41),
            Ring(3,164*p,109*rear,8,tilt:41,back:glutes*0.96,drop:32),
            Ring(11,162*p,107*rear,4,tilt:53,back:glutes*0.81,drop:23),
            Ring(16,161*p,100*rear,-1,tilt:61,back:glutes*0.61,drop:12),
            Ring(19,160*p,95*rear,-7,tilt:69,back:glutes*0.51,drop:7)
        ]
        let w = shape.waist, a = shape.abdomen
        let c = shape.chest, d = shape.depth, neck = shape.neck
        let collar = kit.designRGB("collarColor") ?? trim
        let style = kit.designValue("collarStyle")
        let mid = 0.57*p + 0.43*w
        let ribs = 0.5*(w+c)
        let inward = (a > 1 ? 51 : 18) * (a - 1)
        // Fit the pattern to the MakeHuman torso, allowing for cloth
        // over the waist and bringing the shoulders forward to the bars.
        let scapula = 43 + 37*shape.definition
        let pecs = 26 + 32*shape.definition
        var rows = [
            Ring(35,159*p,107*rear,9,tilt:-18,back:glutes*0.41),
            Ring(55,157*p,106*rear,11,tilt:-6,back:20),
            Ring(79,154*p,105*rear,14,kit.designRGB("hemColor") ?? ink,tilt:1,back:14),
            Ring(93,151*p,103*rear,17-inward*0.19,jersey,tilt:3,back:11),
            Ring(120,148*mid,101*(a+rear)*0.5,21-inward*0.5,tilt:4,front:16,back:25),
            Ring(153,143*(mid+w)*0.5,98*a,24-inward,front:20,back:32),
            Ring(186,138*w,97*a,29-inward,front:24,back:36),
            Ring(226,135*w,99*a,35-inward,front:29,back:43),
            Ring(275,141*w,104*a,39-inward,front:28,back:53),
            Ring(325,153*ribs,107*(a+d)*0.5,41-inward*0.5,front:24,back:57),
            Ring(376,168*c,108*d,40,front:pecs*0.70,back:scapula*0.86),
            Ring(414,175*c,108*d,37,front:pecs,back:scapula)
        ]
        let shoulder = rows.count+1
        rows += [
            Ring(453,175*c,107*d,33,front:pecs*0.93,back:scapula),
            Ring(490,174*c,103*d,27,front:pecs*0.72,back:scapula*0.95),
            Ring(521,171*c,98*d,22,front:pecs*0.48,back:scapula*0.82),
            Ring(548,165*c,92*d,16,tilt:2,front:pecs*0.34,back:scapula*0.68),
            Ring(568,153*c,90*d,11,tilt:5,front:pecs*0.21,back:scapula*0.55),
            Ring(583,139*c,83*d,7,style == "Crew" ? collar : nil,tilt:7,back:26),
            Ring(597,119*c,73*neck,6,tilt:9,back:17),
            Ring(611,92*neck,65*neck,7,tilt:9,back:8),
            Ring(616,76*neck,62*neck,8,collar,tilt:9),
            Ring(629,73*neck,60*neck,9,tilt:8)
        ]
        if style == "High" {
            rows += [Ring(644,70*neck,61*neck,14,tilt:6), Ring(655,69*neck,60*neck,17,tilt:4)]
        }
        let panel = sweep(&m,shorts,rows.map { $0.scaled(size.jerseyScale) },n:32,
                          pelvis:pelvis,root:opening,armholes:shoulder...shoulder+4)
        let base = 610*size.jerseyScale
        sweep(&m,skin,[
            Ring(base-12,71*neck,60*neck,6), Ring(base+16,67*neck,56*neck,10,front:8),
            Ring(base+43,59*neck,53*neck,17,front:13), Ring(base+85,58*neck,54*neck,23,front:7),
            Ring(base+118,59*neck,59*neck,30), Ring(base+136,28,32,34)
        ],n:18)
        jerseyArt(&m,rows)

        // Start on the outside of each deltoid and walk towards the
        // chest. The opposite side reverses winding and starts half a
        // turn later, following the two upper arm coordinate systems.
        let rim = [(3,0),(4,0),(4,1),(4,2),(4,3),(4,4),(4,5),(3,5),(2,5),
                   (1,5),(0,5),(0,4),(0,3),(0,2),(0,1),(0,0),(1,0),(2,0)]
        let right = rim.map { row,col in panel[row][(34-col)%32] }
        let left = rim.indices.map { j in
            let (row,col) = rim[(27-j)%18]
            return panel[row][14+col]
        }
        return [right,left]
    }
}

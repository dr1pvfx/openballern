import Foundation
import simd

/// Shape controls are independent of bone length. Composition changes the
/// abdomen, shoulders and limb bellies more than joints, wrists or ankles.
/// The garage build and profile shape both the mesh and estimated air drag.
struct RiderAnatomy {
    let pelvis, seat, waist, abdomen, chest, depth, neck: Float
    let thigh, calf, arm, forearm, joint, definition: Float

    init(_ body: RiderBody, kit: RiderKit) {
        let build: Float
        let physique = kit.designValue("physique")
        switch physique {
        case "Slim": build = -0.13
        case "Athletic": build = 0.04
        case "Stocky": build = 0.09
        case "Strong": build = 0.17
        default: build = kit.build.width - 1
        }
        let frame = (body.stature-1)*0.46
        let mass = body.mass
        let fat = body.softness
        let lean = body.muscle
        let belt: Float = physique == "Stocky" ? 0.18 : physique == "Athletic" ? -0.08 : build*0.68
        // Preserve tissue volume when a heavier rider also has a shorter
        // skeleton. Most of the extra depth sits forward of the waist seam.
        let volume = max(0,0.65*mass + 0.35*fat)
        waist = max(0.78,1 + frame + belt + 0.167*mass + 0.113*fat + 0.119*volume)
        abdomen = max(0.79,1 + frame + 0.82*belt + 0.193*mass + 0.169*fat + 0.157*volume)
        pelvis = 1 + frame + 0.44*build + 0.098*mass + 0.046*fat + 0.099*volume
        seat = 1 + 0.46*frame + 0.26*build + 0.077*mass + 0.038*fat + 0.080*volume
        chest = 1 + frame + build*0.78 + 0.072*mass + 0.044*lean + 0.042*volume
        depth = 1 + frame + build*0.61 + 0.113*mass + 0.046*lean + 0.071*volume
        neck = 1 + 0.52*frame + 0.27*build + 0.052*mass + 0.040*volume
        thigh = max(0.79,1 + frame + 0.56*build + 0.115*mass + 0.068*lean + 0.100*volume)
        calf = max(0.78,1 + frame + 0.45*build + 0.074*mass + 0.075*lean + 0.058*volume)
        arm = max(0.75,1 + frame + 0.68*build + 0.094*mass + 0.118*lean + 0.091*volume)
        forearm = max(0.79,1 + frame + 0.48*build + 0.062*mass + 0.093*lean + 0.079*volume)
        joint = 1 + 0.68*frame + 0.24*build + 0.041*mass
        definition = 1 + 0.31*lean - 0.43*fat
    }
}

extension RiderMesh {
    /// Local +Y runs down a bone, +Z faces the knee or elbow crease.
    /// Measure across each limb from the inside to the outside so that
    /// individual muscle heads mirror without changing their insertions.
    struct Limb {
        enum Segment { case thigh, shin, upperArm, forearm }
        let segment: Segment
        let side, length, definition, scale: Float

        init(_ segment: Segment, side: Float, length: Float, definition: Float, scale: Float = 1) {
            self.segment = segment
            self.side = side
            self.length = length
            self.definition = definition
            self.scale = scale
        }

        func sample(_ row: Ring,_ u: Float,_ z: Float) -> (point: V3, flex: Float) {
            // Evaluate the actual height of this vertex. On a slanted
            // ring its front may be much nearer the joint than its back.
            let surface = row.surface(u,z)
            let t = surface.y*1000/length, x = side*u
            // A band has zero slope at both ends. The angular lobe is
            // centred on a direction in the local cross-section.
            func band(_ center: Float,_ radius: Float) -> Float {
                let v = (t-center)/radius
                let h = max(0,1-v*v)
                return h*h
            }
            func lobe(_ lateral: Float,_ anterior: Float) -> Float {
                let d = max(0,lateral*x+anterior*z)
                let d2 = d*d
                return d2*d2*d2
            }
            // Follow the resampled human surface between the clothing
            // openings, fading into the rig's fitted caps at each end.
            let base: RiderBase
            let relief, flex, fit: Float
            func fade(_ a: Float,_ b: Float) -> Float {
                let v = min(1,max(0,(t-a)/(b-a)))
                return v*v*(3-2*v)
            }
            switch segment {
            case .thigh:
                base = .thigh
                fit = fade(0.175,0.33)*fade(0.90,0.73)
                // The broad outer quad peaks higher than the inner
                // teardrop. Two hamstring bellies frame the knee hollow.
                let outer = band(0.47,0.39)*lobe(0.87,0.50)
                let rectus = band(0.43,0.36)*lobe(0.08,1)
                let inner = band(0.72,0.17)*lobe(-0.74,0.67)
                let ham = band(0.51,0.34)*(lobe(0.62,-0.78)+0.76*lobe(-0.65,-0.76))
                let channel = band(0.66,0.21)*lobe(0,-1)
                relief = 9*outer + 6*rectus + 10*inner + 6*ham - 4*channel
                flex = max(outer,rectus,inner,ham)
            case .shin:
                base = .shin
                fit = fade(0.15,0.32)*fade(0.91,0.71)
                // Stagger the calf heads and keep a central Achilles
                // tendon below them, opposite the narrow tibial ridge.
                let outer = band(0.326,0.205)*lobe(0.60,-0.80)
                let inner = band(0.39,0.245)*lobe(-0.56,-0.83)
                let soleus = band(0.50,0.26)*lobe(0.93,-0.37)
                let tendon = band(0.755,0.22)*lobe(0,-1)
                let tibia = band(0.51,0.36)*lobe(-0.17,0.985)
                let groove = band(0.42,0.21)*lobe(0,-1)
                relief = 7.5*outer + 9*inner + 4*soleus + 4*tendon + 4.8*tibia - 3.5*groove
                flex = max(outer,inner,soleus*0.68)
            case .upperArm:
                base = .upperArm
                fit = fade(0.12,0.32)*fade(0.89,0.73)
                let cap = band(0.105,0.32)*lobe(1,0)
                let biceps = band(0.55,0.30)*lobe(-0.18,0.98)
                let triceps = band(0.46,0.35)*lobe(0.52,-0.85)
                let groove = band(0.49,0.26)*lobe(0.96,0.28)
                let elbow = band(0.695,0.18)*lobe(0.96,0.28)
                relief = 7*cap + 8*biceps + 8*triceps + 4*elbow - 3*groove
                flex = max(biceps,triceps,elbow*0.65)
            case .forearm:
                base = .forearm
                fit = fade(0.08,0.22)*fade(0.96,0.79)
                // The brachioradialis sweeps across the outside toward
                // the thumb. Taper the flexors well before the wrist.
                let radial = band(0.34,0.25)*lobe(0.86,0.51)
                let flexors = band(0.37,0.25)*lobe(-0.61,0.79)
                let extensors = band(0.35,0.28)*lobe(0.32,-0.95)
                let ulna = band(0.61,0.29)*lobe(-0.89,-0.46)
                relief = 5.5*radial + 4*flexors + 4*extensors + 3*ulna
                flex = max(radial,flexors,extensors)
            }
            // The sloped edges of the knee are fitted to the moving
            // hinge. Keep both surfaces fixed there, including the back
            // edge where a high knee compresses the most tissue.
            let clearance: Float
            switch segment {
            case .thigh: clearance = length-row.y
            case .shin: clearance = row.y
            default: clearance = length
            }
            let blend = min(1,max(0,(clearance-45)/55))
            let radial = V3(u,0,z)
            let center = V3(row.x*0.001,surface.y,row.z*0.001)
            let radius = scale*base.radius(t,lateral:x,anterior:z)
            let fitted = center + radial*(0.001*radius)
            let offset = (fitted-surface)*fit + radial*(0.001*relief*(definition-0.74))
            return (surface + offset*blend,min(1,flex*definition)*blend)
        }
    }

    func leg(_ m: inout WorldMesh, _ i: Int8) {
        let span = Cyclist.legLengths(kit.model.fit, body: body)
        let a = span.thigh*1000, b = span.shin*1000
        let side: Float = i == 0 ? 1 : -1
        let k = shape.joint, q = 0.965 + (shape.thigh-1)*0.70, c = 0.94 + (shape.calf-1)*0.74
        let opening = (0..<20).map { bibEdge(i == 0 ? $0 : (30-$0)%20,side) }
        let tendon = (q+k)*0.5
        let mark = kit.designRGB("shortsColor") == nil ? kit.shorts.marking : contrast(shorts)
        m.joint = 9+3*i
        // Offset the quadriceps toward the outside of the thigh, sweeping
        // inward above the kneecap. Sloped rings leave more room for flexion
        // behind the knee and round the patella through the pedal stroke.
        sweep(&m,shorts,[
            Ring(0.177*a,74*q,78*q,-5,tilt:-0.034*a,x:-2*side),
            Ring(0.22*a,77*q,88*q,-3,tilt:-0.023*a,x:-side),
            Ring(0.271*a,79*q,94*q,2,tilt:-0.009*a,x:side),
            Ring(0.313*a,80*q,96*q,6,x:3*side),
            Ring(0.36*a,77*q,94*q,9,x:5*side),
            Ring(0.47*a,73*q,88*q,11,x:6*side), Ring(0.56*a,69*q,83*q,11,jersey,x:5*side),
            Ring(0.585*a,68*q,81*q,11,shorts,x:4*side),
            Ring(0.61*a,67*q,79*q,10,mark,x:3*side),
            Ring(0.619*a,67*q,78*q,10,shorts,x:3*side),
            Ring(0.65*a,65*q,75*q,10,skin,x:2*side),
            Ring(0.682*a,65*q,73*q,9), Ring(0.715*a,63*q,70*q,10,x:-2*side),
            Ring(0.746*a,60*tendon,65*tendon,10,tilt:3,x:-4*side),
            Ring(0.773*a,56*tendon,60*tendon,9,tilt:9,x:-6*side),
            // Leave room on the inside of a fully flexed knee. The last
            // section stops 77 mm short behind the joint, 13 mm in front.
            Ring(a-73,51*k,54*k,8,tilt:17,x:-4*side),
            Ring(a-57,48*k,49*k,7,tilt:25,x:-2*side),
            Ring(a-45,46*k,47*k,7,tilt:32), Ring(a,46*k,47*k,7)
        ],n:20,end:22+i,limb:Limb(.thigh,side:side,length:a,definition:shape.definition,scale:q),root:opening)

        m.joint += 1
        let sock = kit.designRGB("socksColor") ?? kit.socks.rgb
        let trim = kit.designRGB("socksColor") == nil ? kit.socks.marking : contrast(sock)
        let aero = kit.wears(.aeroSocks)
        let top: Float
        switch aero ? "Tall" : kit.designValue("sockHeight") {
        case "Ankle": top = b-63
        case "Mid": top = b-149
        case "Tall": top = b*0.32
        default: top = b*0.53
        }
        let calf = 8*shape.definition
        let shin = [
            Ring(0,46*k,47*k,7), Ring(45,46*k,47*k,7,tilt:-32),
            Ring(57,45*k,46*k,4,tilt:-25), Ring(73,44*k,47*k,0,tilt:-17),
            Ring(0.232*b,46*c,51*c,-7,tilt:-10,x:2*side,front:calf*0.56),
            Ring(0.297*b,49*c,55*c,-13,tilt:-4,x:2*side,front:calf,roll:-5*side),
            Ring(0.356*b,51*c,57*c,-16,x:-side,front:calf,roll:-7*side),
            Ring(0.409*b,50*c,56*c,-16,x:-5*side,front:calf*0.75,roll:-4*side),
            Ring(0.46*b,46*c,53*c,-16,x:-5*side,front:calf*0.46),
            Ring(0.54*b,40*c,46*c,-13,x:-2*side),
            Ring(0.62*b,36*c,40*c,-10), Ring(0.72*b,31*k,35*k,-7),
            Ring(0.81*b,28*k,32*k,-6), Ring(b-40,26*k,30*k,-4),
            Ring(b-14,28*k,31*k,-1), Ring(b,31*k,33*k,0),
            Ring(b+19,30,34), Ring(b+38,22,25)
        ]
        let stripes = aero
            ? [(top, trim), (top+4, sock)]
            : [(top,sock), (top+12,trim), (top+19,sock), (top+27,jersey), (top+39,sock)]
        sweep(&m,skin,fabric(shin, changes:stripes),n:20,start:22+i,
              limb:Limb(.shin,side:side,length:b,definition:shape.definition,scale:c))
    }

    func arm(_ m: inout WorldMesh, _ i: Int8, root: [Vertex] = [], bind: simd_float4x4? = nil) {
        // Sleeve artwork and cuff heights are cut on the same pattern.
        let a: Float = 307, b = Cyclist.forearm*1000
        let sleeveScale = size.arm*Cyclist.upperArm*1000/a
        let f = 0.94 + (shape.arm-1)*0.57, g = 0.97 + (shape.forearm-1)*0.62, k = shape.joint
        let side: Float = i == 0 ? 1 : -1
        let shoulder = (f+shape.chest)*0.5
        m.joint = 16+3*i
        let sleeves = kit.designRGB("sleeveColor").map { $0 | 0x01000000 } ?? jersey
        let cuff = kit.designRGB("cuffColor") ?? trim
        let length = kit.designValue("sleeveLength")
        let long = length == "Long"
        let end: Float
        switch length {
        case "Cap": end = 102
        case "Race": end = 211
        case "Elbow": end = 259
        case "Long": end = b-19
        default: end = 186
        }
        let bands: [(Float,UInt32)]
        switch kit.designValue("cuffStyle") {
        case "Plain": bands = [(end-17,cuff),(end,skin)]
        case "Twin": bands = [(end-31,cuff),(end-23,sleeves),(end-13,cuff),(end,skin)]
        case "Tricolor": bands = [(end-36,cuff),(end-24,accent),(end-12,trim),(end,skin)]
        default: bands = [(end-33,cuff),(end-23,sleeves),(end-9,ink),(end,skin)]
        }
        // Oblique rings roll over the shoulder and drop farther under
        // the arm. The proximal boundary belongs to the jersey.
        let upper = [
            Ring(11,60*shoulder,64*shoulder,-2,x:-2*side,roll:-34*side),
            Ring(33,62*f,65*f,1,x:side,roll:-20*side),
            Ring(62,58*f,61*f,0,x:2*side,roll:-4*side), Ring(92,54*f,60*f,-2,x:2*side),
            Ring(123,49*f,55*f,-2), Ring(153,48*f,55*f,-1),
            Ring(181,48*f,54*f,1,x:-side), Ring(207,46*f,51*f,2,x:-2*side),
            Ring(227,43*f,47*f,1,x:-2*side),
            Ring(248,40*(f+k)*0.5,42*(f+k)*0.5,-1),
            Ring(a-46,38*k,38*k,-3,tilt:-6), Ring(a-34,36*k,36*k,-4,tilt:-11),
            Ring(a-25,37*k,36*k,-5,tilt:-14), Ring(a,37*k,36*k,-5)
        ]
        let upperArm = Limb(.upperArm,side:side,length:a*sleeveScale,definition:shape.definition,scale:f)
        let upperSleeve = long ? upper : fabric(upper, changes:bands)
        sweep(&m,sleeves,upperSleeve.map { $0.scaled(sleeveScale) },n:18,end:24+i,
              limb:upperArm,root:root,shoulderBind:bind)
        if kit.pattern == .cycling1991 {
            let hem = min(end, 230) - 3
            Cycling1991.flame(&m, silver: accent, normal: east*side) { x,y in
                let h = hem * (0.18 + y*0.0082)
                let index = upper.firstIndex { $0.y >= h } ?? upper.count-1
                let row = upper[index-1].towards(upper[index], at:h).scaled(sleeveScale)
                let angle = x*0.033
                let normal = V3(side*cos(angle),0,sin(angle))
                // The flat print must clear the triceps at full contraction.
                let sample = upperArm.sample(row,normal.x,normal.z)
                return sample.point + normal*(0.002 + 0.0036*sample.flex)
            }
        }
        if let value = kit.designValue("sleeveLogo") {
            let color = kit.designRGB("printColor") ?? contrast(sleeves)
            KitDecal.logo(value).draw(&m,color:color,maxWidth:0.079,maxHeight:0.057,normal:east*side) { x,y in
                let h = 40 - y*1000
                let index = upper.firstIndex { $0.y >= h } ?? upper.count-1
                let r = upper[max(0,index-1)].towards(upper[index],at:h)
                let t = x/0.068
                return upperArm.sample(r.scaled(sleeveScale),side*cos(t),side*sin(t)).point + east*side*0.002
            }
        }
        m.joint += 1
        let glove = kit.designValue("gloveStyle") == "Bare" ? skin : kit.designRGB("gloveColor") ?? ink
        let lower = [
            Ring(0,37*k,36*k,-5), Ring(25,37*k,35*k,-4,tilt:14),
            Ring(36,38*k,36*k,-1,tilt:10), Ring(49,40*g,40*g,2,tilt:5,x:2*side),
            Ring(70,41*g,41*g,4,x:4*side), Ring(95,40*g,42*g,5,x:4*side),
            Ring(123,37*g,40*g,5,x:3*side), Ring(155,34*g,37*g,6,x:2*side),
            Ring(186,30*g,32*g,4,x:side), Ring(219,27*k,27*k,2),
            Ring(240,26*k,24*k), Ring(b-16,27*k,23*k,0,glove),
            Ring(b,29*k,24*k), Ring(b+14,26,21)
        ]
        let forearm = long ? fabric(lower, changes:bands) : lower
        sweep(&m,long ? sleeves : skin,forearm.map { $0.scaled(size.arm) },n:18,start:24+i,
              limb:Limb(.forearm,side:side,length:b*size.arm,definition:shape.definition,scale:g))
    }
}

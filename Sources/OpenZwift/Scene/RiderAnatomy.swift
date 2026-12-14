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
    func leg(_ m: inout WorldMesh, _ i: Int8) {
        let span = Cyclist.legLengths(kit.model.fit, body: body)
        let a = span.thigh*1000, b = span.shin*1000
        let side: Float = i == 0 ? 1 : -1
        let k = shape.joint, q = shape.thigh, c = shape.calf
        let base = (q+shape.pelvis)*0.5
        let tendon = (q+k)*0.5
        let mark = kit.designRGB("shortsColor") == nil ? kit.shorts.marking : contrast(shorts)
        m.joint = 9+3*i
        // Offset the quadriceps toward the outside of the thigh, sweeping
        // inward above the kneecap. Sloped rings leave more room for flexion
        // behind the knee and round the patella through the pedal stroke.
        sweep(&m,shorts,[
            Ring(-47,39*base,51*base), Ring(-29,66*base,81*base),
            Ring(3,81*base,98*base,1), Ring(0.12*a,85*q,103*q,2,x:2*side),
            Ring(0.24*a,82*q,99*q,6,x:4*side), Ring(0.36*a,77*q,94*q,9,x:5*side),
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
        ],n:18,end:22+i)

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
        let calf = 21*shape.definition
        let shin = [
            Ring(0,46*k,47*k,7), Ring(45,46*k,47*k,7,tilt:-32),
            Ring(57,45*k,46*k,4,tilt:-25), Ring(73,44*k,47*k,0,tilt:-17),
            Ring(0.232*b,46*c,51*c,-6,tilt:-10,x:2*side,front:calf*0.56),
            Ring(0.297*b,51*c,57*c,-13,tilt:-4,x:2*side,front:calf,roll:-5*side),
            Ring(0.356*b,52*c,60*c,-18,x:-side,front:calf,roll:-7*side),
            Ring(0.409*b,50*c,57*c,-17,x:-5*side,front:calf*0.75,roll:-4*side),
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
        sweep(&m,skin,fabric(shin, changes:stripes),n:18,start:22+i)
    }

    func arm(_ m: inout WorldMesh, _ i: Int8) {
        let a = Cyclist.upperArm*1000, b = Cyclist.forearm*1000
        let f = shape.arm, g = shape.forearm, k = shape.joint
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
        // Bias the sleeve cap toward the neck. The inner edge rises into
        // the trapezius while the outside falls over the deltoid. The
        // same oblique rings place the graphics on the moving sleeve.
        let upper = [
            Ring(-74,10*shoulder,14*shoulder,-6,x:-64*side,roll:2*side),
            Ring(-65,40*shoulder,42*shoulder,-6,x:-48*side,roll:9*side),
            Ring(-53,61*shoulder,56*shoulder,-5,x:-31*side,roll:15*side),
            Ring(-37,70*shoulder,65*shoulder,-4,x:-19*side,roll:14*side),
            Ring(-16,70*shoulder,71*shoulder,-2,x:-9*side,roll:10*side),
            Ring(7,66*shoulder,72*shoulder,x:-side,roll:6*side),
            Ring(33,64*f,70*f,1,x:2*side,roll:4*side),
            Ring(62,60*f,65*f,0,x:3*side,roll:2*side), Ring(92,54*f,60*f,-2,x:2*side),
            Ring(123,50*f,57*f,-2), Ring(153,50*f,58*f,-1),
            Ring(181,49*f,57*f,1,x:-side), Ring(207,47*f,54*f,2,x:-2*side),
            Ring(227,44*f,48*f,1,x:-2*side),
            Ring(248,40*(f+k)*0.5,42*(f+k)*0.5,-1),
            Ring(a-46,38*k,38*k,-3,tilt:-6), Ring(a-34,36*k,36*k,-4,tilt:-11),
            Ring(a-25,37*k,36*k,-5,tilt:-14), Ring(a,37*k,36*k,-5)
        ]
        let upperSleeve = long ? upper : fabric(upper, changes:bands)
        sweep(&m,sleeves,upperSleeve.map { $0.scaled(size.arm) },n:16,end:24+i)
        if kit.pattern == .cycling1991 {
            let hem = min(end, 230) - 3
            Cycling1991.flame(&m, silver: accent, normal: east*side) { x,y in
                let h = hem * (0.18 + y*0.0082)
                let index = upper.firstIndex { $0.y >= h } ?? upper.count-1
                let row = upper[index-1].towards(upper[index], at:h).scaled(size.arm)
                let angle = x*0.033
                let normal = V3(side*cos(angle),0,sin(angle))
                return row.surface(normal.x,normal.z) + normal*0.002
            }
        }
        if let value = kit.designValue("sleeveLogo") {
            let color = kit.designRGB("printColor") ?? contrast(sleeves)
            KitDecal.logo(value).draw(&m,color:color,maxWidth:0.079,maxHeight:0.057,normal:east*side) { x,y in
                let h = 40 - y*1000
                let index = upper.firstIndex { $0.y >= h } ?? upper.count-1
                let r = upper[max(0,index-1)].towards(upper[index],at:h)
                let t = x/0.068
                return r.scaled(size.arm).surface(side*cos(t),side*sin(t)) + east*side*0.002
            }
        }
        m.joint += 1
        let glove = kit.designValue("gloveStyle") == "Bare" ? skin : kit.designRGB("gloveColor") ?? ink
        let lower = [
            Ring(0,37*k,36*k,-5), Ring(25,37*k,35*k,-4,tilt:14),
            Ring(36,38*k,36*k,-1,tilt:10), Ring(49,40*g,40*g,2,tilt:5,x:2*side),
            Ring(70,43*g,44*g,5,x:5*side), Ring(95,42*g,44*g,6,x:4*side),
            Ring(123,38*g,41*g,6,x:3*side), Ring(155,34*g,37*g,6,x:2*side),
            Ring(186,30*g,32*g,4,x:side), Ring(219,27*k,27*k,2),
            Ring(240,26*k,24*k), Ring(b-16,27*k,23*k,0,glove),
            Ring(b,29*k,24*k), Ring(b+14,26,21)
        ]
        let forearm = long ? fabric(lower, changes:bands) : lower
        sweep(&m,long ? sleeves : skin,forearm.map { $0.scaled(size.arm) },n:16,start:24+i)
    }
}

import Foundation
import simd

/// All dimensions in metres. Wheel and crank joints rotate around their local
/// X axes. The chain path, derailleur and calipers stay in bicycle coordinates.
enum BikeRunningGear {
    private static let rubber: UInt32 = 0x151a25
    private static let carbon: UInt32 = 0x202838
    private static let graphite: UInt32 = 0x384353
    private static let steel: UInt32 = 0x108496a6
    private static let nickel: UInt32 = 0x10c3ced0
    private static let ivory: UInt32 = 0xfff9e9
    private static let tau = 2 * Float.pi
    private static let sides: [Float] = [-1, 1]

    static func toothCount(_ model: ClubBike) -> Int {
        model == .kubikes ? 28 : (model.tyre > 0.035 || model.singleSpeed ? 42 : 50)
    }

    static func append(to m: inout WorldMesh, kit: RiderKit) {
        let saved = m.joint
        defer { m.joint = saved }
        let model = kit.model, fit = model.fit
        let cosmetics = BikeCosmetics(kit: kit)
        for rear in [true, false] {
            m.joint = rear ? 6 : 7
            wheel(&m, kit: kit, rear: rear, noBrakes: cosmetics.noBrakes)
        }
        let teeth = toothCount(model)
        let chainring = Float(teeth) * 0.0127 / tau
        m.joint = 8
        crankset(&m, kit: kit, radius: chainring, teeth: teeth, singleSpeedLook: cosmetics.singleSpeed)
        m.joint = 4
        if model != .kubikes && model != .zwiftRide {
            drivetrain(&m, kit:kit, cosmetics:cosmetics)
        }
        for side in sides {
            m.joint = side > 0 ? 11 : 14
            pedal(&m,kit:kit,side:side)

            m.joint = 4
            for (p, width): (V3, Float) in [(fit.rear, 0.071), (fit.front, 0.057)] {
                let cap = p + east * (width * side)
                m.tube(cap, cap + east * (0.004 * side), 0.009, steel, n: 10, caps: true)
                m.tube(cap, cap + east * (0.005 * side), 0.004, carbon, n: 6, caps: true)
            }
        }
    }

    private static func utility(_ model: ClubBike) -> Bool {
        [.retro, .stahlmaschine, .muellrad, .kubikes, .intec].contains(model)
    }

    private static func radial(_ a: Float) -> V3 { V3(0, cos(a), sin(a)) }

    // One closed profile from the centre of the tread down both sidewalls,
    // across the brake track, then under the hollow rim to the spoke seats.
    private static func wheel(_ m: inout WorldMesh, kit: RiderKit, rear: Bool, noBrakes: Bool) {
        let model = kit.model, fit = model.fit
        let indoor = model == .zwiftRide
        let design = kit.designerRim(rear:rear)
        let tyre = kit.designerTyre
        let disc = rear && (design?.disc ?? (kit.customWheels == .disc || (indoor && kit.customWheels == nil)))
        let tri = kit.customWheels == .tri || (!rear && kit.customWheels == .disc)
        let blades = design?.blades ?? (tri ? 3 : 0)
        let alloy = utility(model) && kit.customWheels == nil && design == nil
        let depth: Float
        if let design {
            depth = rear ? design.rear : design.front
        } else {
            switch kit.customWheels {
            case .light: depth = 0.023
            case .deep: depth = 0.061
            case .tri, .disc: depth = 0.052
            case nil: depth = model.rimDepth
            }
        }
        let r = fit.wheelRadius
        let h = (tyre?.width ?? model.tyre) * 0.5
        let w = design?.width ?? min(0.018, max(0.011, 0.9 * h))
        let bead = r - 1.80 * h
        let seat = bead - depth
        let tan = model.tanWall
        let customWall = kit.designRGB("sidewallColor") ?? tyre?.wall
        let wall: UInt32 = customWall ?? (tan ? 0xce9559 : 0x232b36)
        let shoulder: UInt32 = customWall.map { BikeMesh.mix($0,ivory,0.12) } ?? (tan ? 0xe9b774 : 0x333943)
        let brakes = kit.designValue("brakes")
        let discBrakes = brakes?.hasPrefix("Disc") ?? model.discBrakes
        let track: UInt32 = discBrakes ? carbon : (alloy ? nickel : 0x707988)
        let finish = kit.designRGB("rimColor") ?? design?.tint
        let rim: UInt32 = finish ?? (alloy ? 0x97a4ad : 0x2a3241)
        let inner = finish.map { BikeMesh.mix($0,rubber,0.24) } ?? (alloy ? steel : carbon)
        let lip = alloy ? nickel : BikeMesh.mix(rim,ivory,0.21)
        let scallop = design?.scallop ?? 0
        let profile: [(x: Float, y: Float, color: UInt32)] = [
            (0, r, rubber),
            (0.51*h, r - 0.12*h, 0x1d2430),
            (0.89*h, r - 0.53*h, shoulder),
            (h, r - 1.06*h, wall),
            (w*0.94, bead, lip),
            (w, bead - 0.002, noBrakes ? rim : track),
            (w, bead - depth * 0.15, rim),
            (w, bead - depth * 0.79, inner),
            (w*0.68, seat + depth * 0.04, alloy ? steel : rubber),
            (0, seat, 0)
        ]
        let segments = m.closeUp ? 360 : 72
        let cycles = Float(segments / 6)
        for i in 0..<segments {
            let a = radial(Float(i) * tau / Float(segments)), b = radial(Float(i + 1) * tau / Float(segments))
            let da = scallop*pow(sin(Float(i)*tau/cycles),2)
            let db = scallop*pow(sin(Float(i+1)*tau/cycles),2)
            for side in sides {
                let axis = east * side
                for j in 1..<profile.count {
                    let p = profile[j-1], q = profile[j]
                    let normal = axis * (p.y - q.y) + (a + b) * (0.5 * (q.x - p.x))
                    let fa: Float = j >= profile.count-1 ? 1 : 0
                    let fb: Float = j >= profile.count-2 ? 1 : 0
                    m.quad(axis*p.x + a*(p.y+fa*da), axis*p.x + b*(p.y+fa*db),
                           axis*q.x + b*(q.y+fb*db), axis*q.x + a*(q.y+fb*da), p.color, normal)
                }
                if (tyre?.knobby ?? (h >= 0.019)) && i % 2 == (side < 0 ? 0 : 1) {
                    // Chamfered, staggered shoulder blocks. The raised crest
                    // stays within the rolling radius of the centre tread.
                    let tip = normalize(a + b)
                    let outside = axis * (0.86 * h)
                    let inside = axis * (0.43 * h)
                    let p = inside + a*r, q = inside + tip*r
                    let u = outside + tip*(r-0.39*h), v = outside + b*(r-0.39*h)
                    m.quad(p,q,v,u,0x292f39,axis + tip)
                    let drop = tip*(0.14*h)
                    m.quad(p,u,u-drop,p-drop,0x0e1520,a-b)
                    m.quad(u,v,v-drop,u-drop,0x131923,axis)
                }
            }
        }

        let blade: UInt32 = finish ?? (indoor && disc ? 0xeeeae0 : 0x252f41)
        if disc {
            for side in sides {
                let center = east * (side * 0.023)
                let edge = east * (side * w * 0.5)
                for i in 0..<48 {
                    let a = edge + radial(Float(i) * tau / 48) * (seat + 0.003)
                    let b = edge + radial(Float(i+1) * tau / 48) * (seat + 0.003)
                    let color: UInt32 = i % 16 == 0 ? (indoor ? 0xc9d2d7 : graphite) : blade
                    m.face(center, a, b, color, center)
                }
            }
        } else if blades > 0 {
            for i in 0..<blades {
                let d = radial(Float(i) * tau / Float(blades))
                let t = cross(east, d)
                m.solid(.zero, d * (seat + 0.005), kit.designRGB("spokeColor") ?? finish ?? carbon,
                        [V3(0, 0.022, 0.047), V3(0.43, 0.014, 0.025), V3(0.82, 0.011, 0.035),
                         V3(1, 0.010, 0.064)], n: 10)
                for side in sides {
                    let a = d * (seat*0.29) + east*(side*0.013)
                    let b = d * (seat*0.96) + east*(side*0.008)
                    m.quad(a - t*0.012, a - t*0.021, b - t*0.044, b - t*0.021, kit.paintRGB, east*side)
                }
            }
        }
        let spokes = kit.designValue("spokes")
        let defaultCount = alloy ? 32 : (rear || discBrakes ? 24 : 20)
        let requested: Int
        switch spokes {
        case "Classic 32": requested = 32
        case "Aero": requested = 20
        case "Radial 18": requested = 18
        case "Paired 24": requested = 24
        case "Carbon 16": requested = 16
        default: requested = defaultCount
        }
        let count = disc || blades > 0 ? 0 : requested
        hub(&m,rear:rear,seat:seat,count:count,alloy:alloy,discBrakes:discBrakes,
            kit:kit,scallop:scallop,spokes:spokes)
        if !disc {
            let valve = radial(tau * 0.5 / Float(max(3, count)))
            let tint = kit.designRGB("valveColor")
            m.tube(valve * (seat - 0.018), valve * (seat+scallop), 0.003, tint ?? steel, n: 5)
            m.tube(valve * (seat - 0.022), valve * (seat - 0.013), 0.0035, tint ?? rubber, n: 5, caps: true)
        }
        let rimName = kit.designValue(rear ? "rearRimName" : "frontRimName") ?? kit.designValue("rimName")
        if design != nil || rimName != nil || kit.designRGB("rimDecalColor") != nil || kit.designValue("rimGraphics") != nil {
            rimMarkings(&m,kit:kit,design:design,name:rimName,depth:depth,bead:bead,width:w,rim:rim)
        } else {
            decals(&m, kit:kit, depth:depth, bead:bead, width:w, alloy:alloy)
        }
        if let name = kit.designValue("tyreName") ?? tyre?.word, !name.isEmpty {
            let color = tyre.flatMap { $0.wall == wall ? $0.logo : nil } ?? BikeMesh.contrast(wall)
            wheelText(&m,text:name,marks:2,slant:0.14,radius:r-h*1.04,
                      offset:h+0.0007,size:0.60*h,width:0.156,color:color,rotation:0.73)
        }
        if !noBrakes && ((!indoor && model != .kubikes) || brakes != nil || kit.designRGB("brakeColor") != nil) {
            if discBrakes {
                let size: Float
                switch brakes {
                case "Disc 140": size = 0.070
                case "Disc 160": size = 0.080
                case "Disc 180": size = 0.090
                default: size = rear ? 0.070 : 0.080
                }
                rotor(&m,fit:fit,rear:rear,radius:size,caliper:kit.designRGB("brakeColor") ?? carbon)
            } else {
                rimBrake(&m,model:model,bead:bead,width:max(h,w),rear:rear,alloy:alloy,
                         tint:kit.designRGB("brakeColor"),linear:brakes == "V-brake")
            }
        }
    }

    /// The angular direction changes on the far face so lettering reads
    /// correctly from either side. Each word turns with its wheel joint.
    private static func wheelText(_ m: inout WorldMesh,text: String,marks: Int,slant: Float,
                                  radius: Float,offset: Float,size: Float,width: Float,
                                  color: UInt32,rotation: Float = 0) {
        let label = KitDecal.text(text)
        for side in sides {
            let axis = east*side
            for i in 0..<marks {
                let mid = Float(i)*tau/Float(marks)+rotation
                label.draw(&m,color:color,maxWidth:width,maxHeight:size,normal:axis) { x,y in
                    let angle = mid-side*(x+slant*y)/radius
                    return axis*offset + radial(angle)*(radius+y)
                }
            }
        }
    }

    private static func rimMarkings(_ m: inout WorldMesh,kit: RiderKit,design: BikeRim?,name: String?,
                                    depth: Float,bead: Float,width: Float,rim: UInt32) {
        let style = kit.designValue("rimGraphics")
        guard style != "Blank" else { return }
        let radius = bead-depth*0.47
        let marks = design?.marks ?? 3
        let size = depth*(style == "Twin rings" ? 0.45 : 0.64)
        let tint = kit.designRGB("rimDecalColor") ?? BikeMesh.contrast(rim)
        let color = style == "Stealth" ? BikeMesh.mix(rim,tint,0.27) : tint
        let available = radius*tau/Float(marks)*0.77
        wheelText(&m,text:name ?? design?.word ?? "AZURE",marks:marks,slant:design?.slant ?? 0.14,
                  radius:radius,offset:width+0.0009,size:size,width:available,color:color)
        if style == "Twin rings" {
            for side in sides {
                let axis = east*side
                let base = axis*(width+0.0007)
                for d: Float in [0.19,0.76] {
                    let r = bead-depth*d
                    for i in 0..<72 {
                        let a = radial(Float(i)*tau/72), b = radial(Float(i+1)*tau/72)
                        m.quad(base+a*r,base+b*r,base+b*(r-0.0025),base+a*(r-0.0025),color,axis)
                    }
                }
            }
        }
    }

    private static func hub(_ m: inout WorldMesh, rear: Bool, seat: Float, count: Int,
                            alloy: Bool, discBrakes: Bool, kit: RiderKit, scallop: Float, spokes: String?) {
        let width: Float = rear ? 0.072 : 0.058
        let left: Float = discBrakes ? -0.030 : -0.036
        let right: Float = rear ? 0.019 : 0.036
        let hub = kit.hubModel
        let shellColor: UInt32
        let barrel, shoulder: Float
        switch hub {
        case .chrisKing: (shellColor,barrel,shoulder) = (0xc52c3b,0.018,0.026)
        case .dtSwiss: (shellColor,barrel,shoulder) = (0x252f41,0.013,0.022)
        case .hope: (shellColor,barrel,shoulder) = (0x9940b4,0.017,0.028)
        case .onyx: (shellColor,barrel,shoulder) = (0x2d99ca,0.020,0.025)
        case .philWood: (shellColor,barrel,shoulder) = (nickel,0.015,0.032)
        case .stock: (shellColor,barrel,shoulder) = (alloy ? nickel : carbon,0.014,0.023)
        }
        let shell = kit.designRGB("hubColor") ?? shellColor
        let spoke = kit.designRGB("spokeColor") ?? (alloy ? nickel : 0x475465)
        m.tube(-east*width, east*width, 0.010, steel, n: 10)
        m.solid(east*left, east*right, shell, [
            V3(-0.06,0.011,0.011), V3(0,shoulder,shoulder), V3(0.24,barrel,barrel),
            V3(0.76,barrel,barrel), V3(1,shoulder,shoulder), V3(1.06,0.011,0.011)
        ], n: 12)
        for x in [left,right] {
            let lip = hub == .stock && kit.designRGB("hubColor") == nil ? (alloy ? steel : graphite) : shell
            m.tube(east*(x-0.002),east*(x+0.002),shoulder+0.001,lip,n:16,caps:true)
        }
        let center = (left+right)*0.5
        if let name = kit.designValue("hubName") {
            let decal = KitDecal.text(name)
            for i in 0..<4 {
                let angle = Float(i)*tau/4
                let normal = radial(angle)
                decal.draw(&m,color:BikeMesh.contrast(shell),maxWidth:(right-left)*0.49,
                           maxHeight:0.010,normal:normal) { x,y in
                    east*(center+x)+radial(angle-y/barrel)*(barrel+0.0008)
                }
            }
        } else if hub != .stock {
            m.tube(east*(center-0.006),east*(center+0.006),barrel+0.0007,BikeMesh.contrast(shell),n:12)
        }
        for i in 0..<count {
            let side = i.isMultiple(of: 2) ? left : right
            let offset: Float = spokes == "Paired 24" && i%2 == 1 ? -0.75 : 0
            let angle = (Float(i)+offset)*tau/Float(count)
            // Alternating tangential lacing on each flange. Rim-brake front
            // wheels can use a radial pattern without transmitting rotor torque.
            let laced = (rear || discBrakes) && spokes != "Radial 18"
            let twist: Float = laced ? (i % 4 < 2 ? 1 : -1) * tau*4 / Float(count) : 0
            let d = radial(angle)
            let target = seat + scallop*pow(sin(6*angle),2)
            let flange = east*side + radial(angle + twist)*(shoulder-0.002)
            if spokes == "Aero" || spokes == "Carbon 16" {
                let size: Float = spokes == "Aero" ? 0.0024 : 0.0042
                m.solid(flange,d*target,spoke,[V3(0,0.001,size*0.4),V3(0.2,0.001,size),
                                              V3(0.85,0.001,size),V3(1,0.001,size*0.4)],n:4)
            } else {
                m.tube(flange,d*target,0.00115,spoke,n:3)
            }
            m.tube(d*(target-0.009),d*target,0.0019,alloy ? graphite : steel,n:4)
        }
    }

    /// Hand-drawn slanted AZURE letters follow the curvature of the deep rims.
    /// Mirroring only the angular advance keeps the word legible on either face.
    private static func decals(_ m: inout WorldMesh, kit: RiderKit, depth: Float, bead: Float,
                               width: Float, alloy: Bool) {
        let flash = kit.customWheels == nil && [.ajcpt3, .wechsel].contains(kit.model)
        let lettering = kit.customWheels == .deep || (kit.customWheels == nil && kit.model == .brff)
        let strokes: [(Float, Float, Float, Float)] = [
            (0,0,0.33,1), (0.33,1,0.66,0), (0.14,0.37,0.51,0.37),
            (0.84,0.91,1.56,0.91), (1.51,0.91,0.87,0.09), (0.83,0.09,1.56,0.09),
            (1.83,1,1.83,0.24), (1.83,0.24,1.98,0.09), (1.98,0.09,2.31,0.09),
            (2.31,0.09,2.46,0.24), (2.46,0.24,2.46,1),
            (2.79,0,2.79,1), (2.79,0.91,3.30,0.91), (3.3,1,3.43,0.78),
            (3.43,0.78,3.34,0.52), (3.34,0.52,2.79,0.52), (3.09,0.52,3.43,0.04),
            (3.72,0,3.72,1), (3.72,0.91,4.36,0.91), (3.72,0.51,4.25,0.51),
            (3.72,0.09,4.36,0.09)
        ]
        let radius = bead - depth * 0.48
        let size = min(depth * 0.54, 0.042)
        for side in sides {
            let axis = east * side
            for i in 0..<3 {
                let start = Float(i) * tau / 3 + 0.18
                func point(_ x: Float, _ y: Float) -> V3 {
                    let angle = start - side * (x + 0.20*y) * size / radius
                    return axis*(width + 0.0007) + radial(angle)*(radius + (y-0.5)*size)
                }
                if lettering {
                    for (x,y,u,v) in strokes {
                        let f = 0.098 / hypot(u-x, v-y)
                        let dx = (y-v)*f, dy = (u-x)*f
                        m.quad(point(x+dx,y+dy), point(u+dx,v+dy), point(u-dx,v-dy), point(x-dx,y-dy), ivory, axis)
                    }
                } else if flash {
                    m.quad(point(0,0),point(1.9,0.66),point(2.4,0.66),point(0.8,0),0x637185,axis)
                    m.quad(point(1.2,0.28),point(4.3,1),point(3.2,1),point(0.9,0.28),0x515e71,axis)
                } else {
                    m.quad(point(0,0.1),point(2.1,0.1),point(2.3,0.83),point(0.2,0.83),
                           alloy ? carbon : kit.paintRGB, axis)
                    m.quad(point(2.4,0.1),point(2.75,0.1),point(2.95,0.83),point(2.6,0.83),ivory,axis)
                }
            }
        }
    }

    /// Annular parts have an actual opening, visible inner and outer edges and
    /// solid faces. A positive tooth height gives alternating tips and valleys.
    private static func ring(_ m: inout WorldMesh, at center: V3, inner: Float, outer: Float,
                             half: Float, color: UInt32, n: Int, tooth: Float = 0) {
        let x = east * half
        var a = up, rimA = up*outer
        for i in 1...n {
            let b = radial(Float(i) * tau / Float(n))
            let rimB = b * (i.isMultiple(of: 2) ? outer : outer - tooth)
            let p = center + a*inner, q = center + b*inner, u = center + rimA, v = center + rimB
            m.quad(p+x, q+x, v+x, u+x, color, east)
            m.quad(p-x, q-x, v-x, u-x, color, -east)
            m.quad(p-x, p+x, q+x, q-x, graphite, -a)
            m.quad(u-x, u+x, v+x, v-x, color == nickel ? steel : graphite, a)
            a = b
            rimA = rimB
        }
    }

    /// Two faces of a stamped braking track, with swept cooling slots cut
    /// all the way through. Both the spokes and the road show through them.
    static func brakeTrack(_ m: inout WorldMesh, hub: V3, radius r: Float) {
        let step = tau/24
        let lip = east*0.001
        for i in 0..<24 {
            let t = step*Float(i)
            let a = radial(t), b = radial(t+step)
            let p = a*(r-0.014), q = b*(r-0.014), u = a*r, v = b*r
            let s = radial(t+step*0.10)*(r-0.011)
            let e = radial(t+step*0.49)*(r-0.011)
            let f = radial(t+step*0.87)*(r-0.0035)
            let g = radial(t+step*0.41)*(r-0.0035)
            for side in sides {
                let center = hub + lip*side
                let axis = east*side
                m.quad(center+p,center+q,center+e,center+s,steel,axis)
                m.quad(center+q,center+v,center+f,center+e,nickel,axis)
                m.quad(center+v,center+u,center+g,center+f,nickel,axis)
                m.quad(center+u,center+p,center+s,center+g,nickel,axis)
            }
            let l = hub-lip, h = hub+lip
            m.quad(l+u,l+v,h+v,h+u,steel,a+b)
            m.quad(l+p,h+p,h+q,l+q,graphite,-a-b)
            m.quad(l+s,h+s,h+g,l+g,graphite,b-a)
            m.quad(l+e,h+e,h+f,l+f,graphite,a-b)
        }
    }

    private static func rotor(_ m: inout WorldMesh, fit: BikeFit, rear: Bool,
                              radius r: Float,caliper: UInt32) {
        let x: Float = rear ? -0.049 : -0.043
        let hub = east*x
        brakeTrack(&m,hub:hub,radius:r)
        ring(&m, at: hub, inner: 0.011, outer: 0.022, half: 0.002, color: graphite, n: 12)
        for i in 0..<6 {
            let a = radial(Float(i) * tau / 6), b = radial((Float(i)+0.4) * tau / 6)
            let pin = hub + a*0.016
            m.solid(pin, hub + b*(r-0.010), graphite,
                    [V3(0,0.0017,0.006), V3(0.65,0.0015,0.003), V3(1,0.001,0.009)], n: 4)
            m.tube(pin, pin-east*0.003, 0.0028, nickel, n: 6, caps: true)
        }

        // Caliper and mount follow the fork/chainstay while the rotor spins.
        let saved = m.joint
        m.joint = 4
        let axle = rear ? fit.rear : fit.front
        let axis = radial(rear ? -1.23 : 0.62)
        let tangent = cross(east, axis)
        let c = axle + hub + axis*(r - 0.004)
        m.solid(c-tangent*0.031, c+tangent*0.031, caliper,
                [V3(0,0.007,0.011),V3(0.26,0.015,0.018),V3(0.76,0.014,0.017),V3(1,0.007,0.009)])
        for s in sides {
            let bolt = c + tangent*(s*0.014)
            m.tube(bolt - east*0.019, bolt - east*0.012, 0.005, steel, n: 6, caps: true)
        }
        let mount = axle - east * (rear ? 0.057 : 0.048)
        let direction = normalize((rear ? fit.crank : fit.crown) - axle)
        m.tube(c+axis*0.009, mount + direction*r, 0.008, graphite)
        m.joint = saved
    }

    private static func rimBrake(_ m: inout WorldMesh, model: ClubBike, bead: Float,
                                 width: Float, rear: Bool, alloy: Bool,tint: UInt32?,linear: Bool) {
        let saved = m.joint
        m.joint = 4
        let fit = model.fit
        let axle = rear ? fit.rear : fit.front
        let bridge = fit.seat - normalize(fit.seat - fit.crank)*(model.steel ? 0.012 : 0.079)
        let axis = normalize((rear ? bridge : fit.crown) - axle), tangent = cross(east, axis)
        let c = axle + axis * (bead - 0.003)
        let pivot = c + axis * (2*width + 0.021)
        let color = tint ?? (alloy ? nickel : graphite)
        for side in sides {
            let pad = c + east*(side * (width + 0.004))
            let elbow = pad + axis*(2*width + 0.005) + east*(side*0.012)
            if linear {
                let mount = pad-axis*0.041+east*(side*0.018)
                let end = elbow+axis*0.038
                m.tube(mount,end,0.009,color)
                m.tube(end,end-east*side*(width+0.016),0.002,nickel)
                m.tube(mount,mount-east*(side*0.017),0.009,steel,caps:true)
            }
            m.tube(pad-tangent*0.022, pad+tangent*0.022, 0.005, rubber, n: 6, caps: true)
            m.tube(pad, elbow, 0.006, color)
            if !linear { m.tube(elbow,pivot,0.007,color) }
        }
        m.tube(pivot - tangent*0.008, pivot + tangent*0.008, 0.008, steel, n: 8, caps: true)
        if rear {
            m.tube(pivot - east*0.031, pivot + east*0.031, 0.006, color)
        } else {
            m.tube(pivot, fit.crown, 0.007, color)
        }
        m.joint = saved
    }

    private static let chainline: Float = 0.049

    private static func crankset(_ m: inout WorldMesh, kit: RiderKit, radius: Float, teeth: Int, singleSpeedLook: Bool) {
        let model = kit.model, fit = model.fit
        let silver = model == .retro || model == .stahlmaschine || model == .intec
        let group = kit.drivePart("crankset")
        let arm = kit.designRGB("crankColor") ?? group?.color ?? (silver ? nickel : carbon)
        let spider = group?.spider ?? arm
        let wide = group?.wide ?? (model == .vanyon || model == .huso)
        let hub = east * chainline
        if model == .zwiftRide {
            m.tube(east*0.021, hub + east*0.010, radius*1.18, rubber, n: 40, caps: true)
            ring(&m, at: hub + east*0.011, inner: radius*0.87, outer: radius*0.92,
                 half: 0.001, color: graphite, n: 40)
        } else if model != .kubikes {
            let inner = radius - (wide ? 0.027 : (silver ? 0.013 : 0.019))
            let faceColor = group?.spider ?? (silver ? nickel : graphite)
            let arms = group?.arms ?? (silver || model.singleSpeed ? 5 : 4)
            BikeTransmission.chainring(&m,center:hub,pitch:radius,teeth:teeth,inner:inner,
                                       color:faceColor,arms:arms)
            if !model.singleSpeed && !singleSpeedLook && !(group?.single ?? (model.tyre >= 0.035)) {
                let small = teeth == 42 ? 28 : 34
                let pitch = Float(small)*0.0127/tau
                BikeTransmission.chainring(&m,center:hub-east*0.007,pitch:pitch,teeth:small,
                                           inner:pitch-0.010,color:steel,innerRing:true)
            }
            BikeTransmission.spider(&m,group:group,center:hub,inner:inner,color:spider,
                                    arms:arms,wide:wide,silver:silver)
        }
        m.tube(-east*0.066, east*0.066, 0.023, arm, n: 16, caps: true)
        for side in sides {
            let axis = east * side
            let p = axis * 0.060
            let spindle = up * (kit.crankLength * side)
            let q = spindle + axis*0.070
            let breadth: Float = wide ? 0.024 : 0.018
            m.solid(p, q, arm, [
                V3(0,0.009,0.023), V3(0.19,0.010,breadth), V3(0.48,0.0095,breadth*0.83),
                V3(0.82,0.008,0.012), V3(0.95,0.007,0.014), V3(1,0.007,0.013)
            ], n: 8)
            m.tube(p, p + axis*0.011, 0.013, silver ? steel : graphite, n: 12, caps: true)
            m.tube(p, p + axis*0.012, 0.007, rubber, n: 6, caps: true)
            m.tube(q - axis*0.008, q + axis*0.008, 0.014, arm, n: 10, caps: true)
            m.tube(q + axis*0.007, spindle + axis*(fit.pedalOffset+0.021), 0.0065, steel, n: 8)
            let a = p + (q-p)*0.23 + axis*0.010
            let b = p + (q-p)*0.71 + axis*0.010
            let heel = p + (q-p)*0.1 + axis*0.007
            let toe = q - (q-p)*0.11 + axis*0.006
            let ridge = BikeMesh.mix(arm,ivory,silver ? 0.33 : 0.20)
            m.quad(heel+south*0.013,heel+south*0.018,toe+south*0.011,toe+south*0.009,ridge,axis)
            if let name = kit.designValue("crankName") ?? kit.designValue("groupsetName") ?? group?.word {
                let center = p+(q-p)*0.52+axis*0.0106
                let along = normalize(q-p)*side
                let above = cross(axis,along)
                let decal = KitDecal.text(name)
                decal.draw(&m,color:BikeMesh.contrast(arm),maxWidth:0.108,maxHeight:0.017,normal:axis) { x,y in
                    center+along*(x+0.17*y)+above*y
                }
            } else {
                m.quad(a-south*0.004, a+south*0.003, b+south*0.002, b-south*0.002,
                       silver ? 0xb5babe : 0x526074, axis)
            }
        }
    }

    // Mounted to the moving shoe rather than the crank: the pedal body turns
    // freely about its spindle, keeping the platform in contact with the cleat.
    private static func pedal(_ m: inout WorldMesh,kit: RiderKit,side: Float) {
        let pedal = kit.designValue("pedals")
        let paint = kit.designRGB("pedalColor")
        m.tube(-east*0.024,east*0.024,0.009,graphite,n:8,caps:true)
        if pedal == "Nimvale Round Clip" {
            m.tube(-up*0.009,up*0.008,0.025,paint ?? 0xe9de28,n:14,caps:true)
            m.tube(up*0.008,up*0.010,0.021,nickel,n:12,caps:true)
        } else if pedal == "Baniyes Trail Clip" {
            for sign in sides {
                let center = south*sign*0.019
                m.box(center,V3(0.044,0.018,0.023),paint ?? graphite)
                m.tube(center-east*0.019,center+east*0.019,0.011,nickel,n:8,caps:true)
            }
        } else if pedal == "Ridgeform Flat" {
            let color = paint ?? 0xe6482b
            for sign in sides {
                let a = east*sign*0.041
                m.box(a,V3(0.012,0.014,0.098),color)
                m.box(south*sign*0.044,V3(0.081,0.014,0.013),color)
                m.tube(a-south*0.046,-a+south*0.036,0.006,color)
                for i in -2...2 {
                    let p = a+south*(Float(i)*0.021)
                    m.tube(p-up*0.011,p+up*0.011,0.002,nickel,n:4)
                }
            }
        } else if pedal == nil && utility(kit.model) {
            for s in sides {
                m.box(east*(s*0.034), V3(0.009,0.013,0.082), paint ?? carbon)
                m.box(south*(s*0.037), V3(0.064,0.013,0.009), paint ?? graphite)
                m.box(south*(s*0.042), V3(0.044,0.006,0.002), 0xfaaa25)
            }
        } else {
            let size: Float = pedal == "Baniyes Wide Clip" ? 0.036 : 0.029
            m.solid(-up*0.009, up*0.007, paint ?? (pedal == "Pavero Road Clip" ? 0xdf2937 : rubber),
                    [V3(0,0.019,0.024), V3(0.5,size,0.037), V3(1,size-0.002,0.033)], n: 8)
            m.box(south*0.024, V3(0.035,0.014,0.009), steel)
            m.tube(east*(side*0.022), east*(side*0.028), 0.005, nickel, n: 6, caps: true)
        }
    }

    // The visible sprocket is independent of the trainer's virtual gears.
    static func ratio(_ model: ClubBike) -> Float { model.singleSpeed ? 3 : 2 }

    private static func drivetrain(_ m: inout WorldMesh, kit: RiderKit, cosmetics: BikeCosmetics) {
        let model = kit.model
        let chain = kit.designRGB("chainColor")
        guard let drive = drives[model] else { return }
        defer { m.joint = 4 }
        let straightChain = cosmetics.singleSpeed && !model.singleSpeed
        let rear = drive[1].pulley.at
        let sprocket = drive[1].pulley.radius
        m.joint = 35
        m.tube(rear-east*0.027, rear+east*0.018, 0.014, graphite, n: 12, caps: true)
        if model.singleSpeed || straightChain {
            ring(&m, at: rear, inner: 0.012, outer: sprocket+0.002, half: 0.002,
                 color: nickel, n: 36, tooth: 0.004)
        } else {
            BikeTransmission.cassette(&m,kit,center:rear,radius:sprocket)
            m.joint = 4
            BikeTransmission.rear(&m,kit,axle:rear,guide:drive[2].pulley.at,tension:drive[3].pulley.at)
            if !(kit.drivePart("crankset")?.single ?? (model.tyre >= 0.035)) {
                let front = drive[0].pulley
                BikeTransmission.front(&m,kit,center:front.at,radius:front.radius)
            }
        }
        guard !cosmetics.wirelessChain else { return }
        var link = 0
        // A cosmetic two-sprocket path stays in frame space. The regular
        // chain rig still follows the rider's original drivetrain geometry.
        let visibleDrive = straightChain ? path(model, straightChain: true) : drive
        for (i, section) in visibleDrive.enumerated() {
            let a = section.pulley
            var p = a.at + radial(section.start)*a.radius
            m.joint = straightChain ? 4 : Int8(27 + 2*i)
            for j in 1...section.arcLinks {
                let q = a.at + radial(section.start + section.angle*Float(j))*a.radius
                plate(&m,p,q,index:link,paint:chain)
                p = q
                link += 1
            }
            if !straightChain { m.joint += 1 }
            for _ in 0..<section.runLinks {
                plate(&m,p,p+section.step,index:link,paint:chain)
                p += section.step
                link += 1
            }
        }
    }

    private struct Section {
        let pulley: Pulley
        let start, angle: Float
        let arcLinks, runLinks: Int
        let step: V3
    }

    private struct Pulley {
        let at: V3
        let radius: Float // Opposite sign for the reverse wrap on the guide pulley.
    }

    /// The common tangent between signed pitch circles satisfies
    /// dot(centreDelta, radial(angle)) = radiusA - radiusB. This keeps both
    /// runs tangent to the correct teeth for every wheelbase in the catalogue.
    private static let drives = Dictionary(uniqueKeysWithValues:
        ClubBike.allCases.filter { $0 != .kubikes && $0 != .zwiftRide }.map { ($0, path($0)) }
    )

    private static func path(_ model: ClubBike, straightChain: Bool = false) -> [Section] {
        let rear = model.fit.rear + east*chainline
        let front = model.fit.crank + east*chainline
        let radius = Float(toothCount(model)) * 0.0127 / tau
        var pulleys = [Pulley(at: front, radius: radius), Pulley(at: rear, radius: radius/ratio(model))]
        if !model.singleSpeed && !straightChain {
            let guide = rear + V3(0,-0.087,0.023)
            pulleys.append(Pulley(at: guide, radius: -0.024))
            pulleys.append(Pulley(at: guide + V3(0,-0.092,-0.034), radius: 0.024))
        }
        let count = pulleys.count
        let angles = pulleys.indices.map { i -> Float in
            let a = pulleys[i], b = pulleys[(i+1) % count]
            let d = b.at - a.at
            return atan2(-d.y, d.z) + asin((a.radius-b.radius) / length(d))
        }
        return pulleys.indices.map { i in
            let a = pulleys[i], b = pulleys[(i+1) % count]
            let start = angles[(i+count-1) % count]
            var wrap = angles[i] - start
            if a.radius > 0 && wrap < 0 { wrap += tau }
            if a.radius < 0 && wrap > 0 { wrap -= tau }
            let n = max(1, Int(round(abs(wrap*a.radius) / 0.0127)))
            let p = a.at + radial(angles[i])*a.radius
            let end = b.at + radial(angles[i])*b.radius
            let steps = max(1, Int(round(distance(end,p)/0.0127)))
            return Section(pulley: a, start: start, angle: wrap/Float(n), arcLinks: n,
                           runLinks: steps, step: (end-p)/Float(steps))
        }
    }

    // One joint per wrap and straight run. Plates alternate inside/outside
    // every two pitches, so only a fraction of a turn needs to be drawn.
    // The upper run travels towards the chainring as the crank turns forward.
    static func driveJoints(_ model: ClubBike, phase: Float, bike: simd_float4x4) -> [simd_float4x4] {
        guard let drive = drives[model] else { return [] }
        var joints = Array(repeating: bike, count: 9)
        let travel = -remainder(phase * Float(toothCount(model)) / tau, 2)
        for (i, section) in drive.enumerated() {
            let pivot = section.pulley.at
            // The six-spoke, twelve-tooth jockey wheels turn with their chain wraps.
            // Two links are exactly one spoke interval, including the reverse wrap.
            let pitch = i < 2 ? section.angle : copysign(tau / 12, section.angle)
            joints[i*2] = bike * pose(pivot) * spin(pitch * travel, east) * pose(-pivot)
            joints[i*2+1] = bike * pose(section.step * travel)
        }
        let rear = drive[1].pulley.at
        joints[8] = bike * pose(rear) * spin(-phase * ratio(model), east) * pose(-rear)
        return joints
    }

    private static func plate(_ m: inout WorldMesh, _ a: V3, _ b: V3, index: Int,paint: UInt32?) {
        let outer = index.isMultiple(of: 2)
        let x = east * (outer ? Float(0.0034) : Float(0.003))
        let y = normalize(cross(b-a,east))*0.0034
        let tint = paint.map { outer ? $0 : BikeMesh.mix($0,carbon,0.24) } ?? (outer ? nickel : steel)
        for side in sides {
            let edge = x*side
            if outer {
                let center = (a+b)*0.5 + edge
                let waist = y*0.68
                m.quad(a+edge-y,center-waist,center+waist,a+edge+y,tint,edge)
                m.quad(center-waist,b+edge-y,b+edge+y,center+waist,tint,edge)
            } else {
                m.quad(a+edge-y, b+edge-y, b+edge+y, a+edge+y, tint, edge)
            }
            let top = y*side
            if outer {
                let mid = (a+b)*0.5+top*0.68
                m.quad(a+top-x,mid-x,mid+x,a+top+x,paint ?? steel,top)
                m.quad(mid-x,b+top-x,b+top+x,mid+x,paint ?? steel,top)
            } else {
                m.quad(a+top-x,b+top-x,b+top+x,a+top+x,paint ?? graphite,top)
            }
        }
        let pin = a + east*0.0037
        let u = (b-a)*0.125, v = y*0.42
        m.quad(pin-u,pin-u*0.5-v,pin+u*0.5-v,pin+u,carbon,east)
        m.quad(pin-u,pin+u,pin+u*0.5+v,pin-u*0.5+v,carbon,east)
    }
}

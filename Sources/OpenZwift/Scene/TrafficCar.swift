import Foundation
import simd

/// Original small European cars in metre space, facing -Z. Like the bikes,
/// a body and four local wheel meshes share one vertex buffer and draw call.
struct TrafficCar: Hashable {
    enum Body: Int, CaseIterable { case hatch, wagon, suv, coupe, taxi, van }
    let body: Body
    let paint: UInt32
    let plate: String

    init(body: Body, paint: UInt32, number: Int? = nil) {
        self.body = body
        self.paint = paint
        plate = String(format: "OZ %02d", number ?? (body.rawValue + 1))
    }

    private var suv: Bool { body == .suv }
    private var hatch: Bool { body == .hatch }
    private var coupe: Bool { body == .coupe }
    private var van: Bool { body == .van }
    private var taxi: Bool { body == .taxi }

    // Half-width, half-length and half-wheelbase in metres. The same
    // dimensions drive both the silhouette and the physical contact points.
    private var size: (width: Float, end: Float, axle: Float, belt: Float, roof: Float, radius: Float) {
        switch body {
        case .hatch: return (0.862,1.94,1.24,0.917,1.408,0.306)
        case .wagon: return (0.880,2.15,1.36,0.956,1.484,0.319)
        case .suv:   return (0.899,2.07,1.33,1.095,1.675,0.354)
        case .coupe: return (0.905,2.04,1.28,0.865,1.266,0.308)
        case .taxi:  return (0.872,2.19,1.37,0.933,1.462,0.315)
        case .van:   return (0.908,2.21,1.40,1.055,1.849,0.332)
        }
    }
    private var width: Float { size.width }
    private var end: Float { size.end }
    private var axle: Float { size.axle }
    private var belt: Float { size.belt }
    private var roof: Float { size.roof }
    var radius: Float { size.radius }
    var driverMirror: V3 { V3(-width-0.072,belt+0.105,baseStart+0.249) }
    var halfLength: Float { end + 0.07 }
    private var clearance: Float { suv ? 0.23 : coupe ? 0.108 : 0.157 }
    private var roofStart: Float { van ? -0.99 : coupe ? -0.16 : suv ? -0.5 : -0.39 }
    private var roofEnd: Float {
        switch body {
        case .hatch: return 1.18
        case .coupe: return 0.58
        case .taxi: return 0.82
        case .van: return end-0.17
        case .wagon,.suv: return end-0.42
        }
    }
    private var baseStart: Float { van ? -1.32 : suv ? -1.02 : -1.091 }
    private var baseEnd: Float { taxi ? 1.39 : coupe ? 1.66 : end-0.15 }
    private var glassWidth: Float { width-0.082 }
    private var roofWidth: Float { width-(van ? 0.115 : suv ? 0.19 : 0.226) }
    private let ink: UInt32 = 0x121b2c, rubber: UInt32 = 0x202838, metal: UInt32 = 0xc3d2db
    private let signs: [Float] = [-1,1]
    private var shade: UInt32 { (paint & 0xfefefe) >> 1 }
    private var glint: UInt32 { paint - ((paint & 0xfcfcfc) >> 2) + 0x3f3f3f }

    /// The renderer supplies these translations and the rotation about X.
    /// Slots 5 and 6 are front left and right, 7 and 8 rear left and right.
    var wheelCenters: [V3] {
        let x = width-0.109
        return [V3(-x,radius,-axle),V3(x,radius,-axle),V3(-x,radius,axle),V3(x,radius,axle)]
    }

    func mesh(parked: Bool = false) -> WorldMesh {
        var m = WorldMesh()
        m.vertices.reserveCapacity(20000)
        m.joint = 4
        contact(&m)
        shell(&m)
        cabin(&m, parked:parked)
        fascias(&m)
        for i in 0..<4 {
            m.joint = Int8(5+i)
            wheel(&m,i%2 == 0 ? -1 : 1)
        }
        m.joint = 4
        return m
    }

    private func contact(_ m: inout WorldMesh) {
        let x = width+0.006, z = end-0.019
        let outer = [V3(-x,0.023,-z+0.32),V3(-x+0.24,0.023,-z),V3(x-0.24,0.023,-z),
                     V3(x,0.023,-z+0.32),V3(x,0.023,z-0.32),V3(x-0.24,0.023,z),
                     V3(-x+0.24,0.023,z),V3(-x,0.023,z-0.32)]
        for i in outer.indices {
            let p = outer[i], q = outer[(i+1)%outer.count]
            let a = p*V3(0.89,1,0.95), b = q*V3(0.89,1,0.95)
            m.quad(p,q,b,a,0x414651)
            m.face(a,b,up*0.023,0x202735)
        }
    }

    private func beltHeight(_ z: Float) -> Float {
        let hood = max(0,(baseStart-z)/(end+baseStart))
        return belt+0.024*z-hood*(suv ? 0.07 : 0.122)
    }

    /// The lower edge follows a circular wheel cutout. The return panel
    /// behind it is set far enough inboard to clear the spinning tyre.
    private func shell(_ m: inout WorldMesh) {
        let arch = radius+0.048
        var sections: [(Float,Float)] = [(-end,clearance),(-end+0.095,clearance)]
        for sign in signs {
            let z = axle*sign
            sections.append((z-arch-0.022,clearance))
            for i in 0...12 {
                let a = Float(i-6)*Float.pi/12
                sections.append((z+arch*sin(a),radius+arch*cos(a)))
            }
            sections.append((z+arch+0.022,clearance))
            if sign < 0 { sections.append((0,clearance)) }
        }
        sections += [(end-0.095,clearance),(end,clearance)]
        // A station at the windshield base closes the change of slope
        // between hood and cabin. Its lower edge stays on the arch.
        let dz = baseStart+axle
        sections.append((baseStart,radius+sqrt(arch*arch-dz*dz)))
        sections.sort { $0.0 < $1.0 }
        for side in signs {
            let axis = east*side
            var previous: [V3] = []
            for (z,y) in sections {
                let taper = max(0,abs(z)-end+0.24)
                let w = width-0.45*taper
                let h = beltHeight(z)
                let lip = y+(suv ? 0.068 : 0.036)
                let flare = min(1,max(0,(y-clearance)*2))
                func p(_ x: Float,_ y: Float) -> V3 { V3(side*x,y,z) }
                let row = [p(0,clearance),p(width-0.26,clearance),p(width-0.26,y),
                           p(w-0.028+0.045*flare,y),p(w-0.012+0.046*flare,lip),
                           p(w,lip+(h-lip)*0.45),p(w+0.008,h-0.094),p(w,h-0.058),
                           p(w-0.039,h),p(0,h)]
                if !previous.isEmpty {
                    let trim: UInt32 = suv ? rubber : shade
                    let colors = [ink,ink,ink,trim,paint,paint,shade,glint,paint]
                    for j in 0..<colors.count {
                        let hint = j == 0 || j == 2 ? -up : (j >= 7 ? up+axis : axis)
                        m.quad(previous[j],previous[j+1],row[j+1],row[j],colors[j],hint)
                    }
                }
                if abs(z) == end {
                    let center = V3(0,(h+clearance)*0.5,z)
                    for i in 0..<(row.count-1) {
                        m.face(center,row[i],row[i+1],paint,z*south)
                    }
                }
                previous = row
            }

            // Sills, door shuts, inset handles, and side reflectors.
            let sill = axle-arch-0.038
            m.box(V3(side*(width-0.009),clearance+0.041,0),V3(0.056,0.081,2*sill),suv ? rubber : shade)
            m.box(V3(side*(width+0.022),clearance+0.043,0),V3(0.008,0.022,1.89*sill),suv ? metal : glint)
            let seams: [Float] = hatch || coupe ? [-sill+0.05,0.51] : [-sill+0.042,0.17,sill-0.04]
            for z in seams {
                let top = beltHeight(z)-0.055
                let x = side*(width+0.003)
                m.tube(V3(x,clearance+0.086,z),V3(side*(width+0.009),top,z),0.0065,shade,n:4)
            }
            for z in seams.dropFirst() {
                let c = V3(side*(width+0.012),beltHeight(z)-0.149,z-0.16)
                m.box(c,V3(0.024,0.04,0.165),shade)
                m.box(c+axis*0.016,V3(0.018,0.026,0.141),suv ? metal : glint)
            }
            if suv {
                for direction in signs {
                    let hub = V3(side*(width+0.036),radius,axle*direction)
                    for j in -8..<8 {
                        let a = Float(j)*Float.pi/16, b = Float(j+1)*Float.pi/16
                        let u = V3(0,cos(a),sin(a)), v = V3(0,cos(b),sin(b))
                        let p = hub+u*arch, q = hub+v*arch
                        let c = p+u*0.041, d = q+v*0.041
                        m.quad(p,q,d,c,rubber,axis)
                        m.quad(c,d,d-axis*0.055,c-axis*0.055,ink,u)
                    }
                }
            }
            // Pressed hood creases and asymmetric racing stripes.
            let a = V3(side*0.474,beltHeight(-end)+0.006,-end)
            let b = V3(side*0.616,beltHeight(baseStart)+0.006,baseStart)
            m.quad(a,b,b+axis*0.018,a+axis*0.031,glint)
            if hatch {
                let offset: Float = side < 0 ? 0.175 : 0.332
                let size: Float = side < 0 ? 0.135 : 0.038
                let c = V3(offset,a.y,a.z), d = V3(offset,b.y,b.z)
                m.quad(c,d,d+east*size,c+east*size,rubber)
            }
        }
    }

    private func cabin(_ m: inout WorldMesh, parked: Bool) {
        // A trapezoidal greenhouse. Move each lower corner to the roof
        // independently, leaving the pillars in the same surface as the glass.
        let lowFront = V3(glassWidth,beltHeight(baseStart),baseStart)
        let lowBack = V3(glassWidth,beltHeight(baseEnd),baseEnd)
        let highFront = V3(roofWidth,roof-0.06,roofStart)
        let highBack = V3(roofWidth,roof-0.06,roofEnd)
        for sign in signs {
            let axis = east*sign
            func window(_ x: Float,_ y: Float) -> V3 {
                let low = lowFront+(lowBack-lowFront)*x
                let high = highFront+(highBack-highFront)*x
                return (low+(high-low)*y)*V3(sign,1,1)
            }
            func pane(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ tint: UInt32) {
                m.quad(window(l,b),window(r,b),window(r,t),window(l,t),tint,axis)
            }
            let pillar: Float = van ? 0.36 : coupe ? 0.64 : hatch ? 0.58 : 0.47
            let last: Float = hatch ? 0.82 : suv ? 0.87 : 0.91
            for (l,r) in [(0.046 as Float,pillar-0.027),(pillar+0.027,last)] {
                if van && l > pillar {
                    pane(l,r,0,0.17,paint)
                    pane(l,l+0.03,0.17,0.76,paint)
                    pane(l+0.03,r-0.03,0.17,0.76,glint)
                    pane(r-0.03,r,0.17,0.76,paint)
                    pane(l,r,0.76,1,paint)
                    continue
                }
                pane(l,r,0,0.074,rubber)
                pane(l,r,0.074,0.51,0x223447)
                pane(l,r,0.51,0.895,0x38556e)
                pane(l,r,0.895,0.93,0x6d98aa)
                pane(l,r,0.93,1,rubber)
                // Narrow sky reflections follow the rake of the side glass.
                let a = window(l+0.046,0.17)+axis*0.006, b = window(l+0.118,0.88)+axis*0.006
                let stripe = south*0.049
                m.quad(a,a+stripe,b+stripe,b,0x52748a,axis)
            }
            pane(0,0.046,0,1,paint)
            pane(pillar-0.027,pillar+0.027,0,1,rubber)
            pane(last,1,0,1,paint)
            if suv || body == .wagon {
                m.tube(window(0.75,0.05),window(0.75,0.97),0.027,rubber)
            }
            m.tube(window(0,0),window(last,0),0.017,suv ? rubber : metal)
            // Only the roadside mirror, its glass and its stem can break away.
            if parked && sign < 0 { m.joint = 9 }
            let mirror = driverMirror * V3(-sign,1,1)
            m.tube(window(0.072,0.105),mirror,0.034,ink,n:6)
            m.ball(mirror,V3(0.112,0.062,0.072),paint,n:8,rings:5)
            m.ball(mirror+south*0.042,V3(0.094,0.052,0.039),0x92acbc,n:8,rings:4)

            m.joint = 4
            let rear = sign > 0
            let lo = rear ? lowBack : lowFront
            let hi = rear ? highBack : highFront
            let outward = south*sign+up*0.55
            func glass(_ u: Float,_ v: Float) -> V3 {
                let c = lo+(hi-lo)*v
                return V3(c.x*u,c.y,c.z)
            }
            func strip(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ color: UInt32) {
                m.quad(glass(l,b),glass(r,b),glass(r,t),glass(l,t),color,outward)
            }
            strip(-1,-0.93,0,1,paint)
            strip(0.93,1,0,1,paint)
            strip(-0.93,0.93,0,0.07,rubber)
            strip(-0.93,0.93,0.07,0.43,rear ? 0x1b2b40 : 0x284255)
            strip(-0.93,0.93,0.43,0.91,rear ? 0x344c61 : 0x426883)
            strip(-0.93,0.93,0.91,1,ink)
            for x: Float in [-0.77,-0.61] {
                let a = glass(x,0.19)+outward*0.004
                let b = glass(x+0.36,0.89)+outward*0.004
                m.quad(a,a+east*0.051,b+east*0.049,b,0x65899e,outward)
            }
            if rear && van {
                let a = glass(0,0)+south*0.008, b = glass(0,1)+south*0.008
                let dx = east*0.024
                m.quad(a-dx,a+dx,b+dx,b-dx,paint,south)
            } else if rear && !taxi && !coupe {
                m.tube(glass(-0.12,0.10),glass(0.62,0.23),0.015,ink,n:5)
            } else if !rear {
                for j: Float in [-0.78,0] {
                    m.tube(glass(j,0.157),glass(j+0.68,0.086),0.014,ink,n:5)
                }
            }

            let eave = hi.z
            let a = highFront*V3(sign,1,1), b = highBack*V3(sign,1,1)
            let c = V3(sign*(roofWidth-0.09),roof,roofStart+0.08)
            let d = V3(c.x,roof,roofEnd-0.08)
            m.quad(a,b,d,c,hatch ? rubber : glint,axis+up)
            let y = V3(0,roof-0.06,eave)
            let top = V3(0,roof,eave-sign*0.08)
            let dx = east*(roofWidth-0.09)
            m.quad(y-east*roofWidth,y+east*roofWidth,top+dx,top-dx,hatch ? ink : paint,outward)
            m.quad(c,d,d*V3(0,1,1),c*V3(0,1,1),hatch ? rubber : paint)
            if suv || body == .wagon {
                let p = V3(sign*(roofWidth-0.14),roof,roofStart+0.21)
                let q = V3(p.x,roof,roofEnd-0.18)
                let a = p+V3(0,0.066,0.14), b = q+V3(0,0.066,-0.14)
                m.tube(p,a,0.032,ink)
                m.tube(a,b,0.024,suv ? metal : rubber)
                m.tube(b,q,0.032,ink)
            }
        }
        switch body {
        case .coupe:
            // Raised rear wing over a short deck, with twin end plates.
            let wing = V3(0,beltHeight(end)+0.19,end-0.14)
            m.box(wing,V3(1.64,0.044,0.22),ink)
            for sign in signs {
                let mount = wing + east*sign*0.49
                m.tube(mount,mount-up*0.205,0.024,rubber)
                m.box(wing+east*sign*0.81,V3(0.026,0.119,0.27),paint)
                let skirt = V3(sign*(width+0.021),clearance+0.05,0)
                m.box(skirt,V3(0.061,0.082,1.71),ink)
            }
            return
        case .taxi:
            // Illuminated cab sign and a double row of checks along the doors.
            m.box(V3(0,roof+0.025,0.22),V3(0.66,0.05,0.27),ink)
            m.box(V3(0,roof+0.117,0.22),V3(0.57,0.14,0.21),0xffcf45)
            for sign in signs {
                for j in 0..<18 {
                    let center = V3(sign*(width+0.01),0.61,Float(j)*0.092-0.782)
                    let black = j.isMultiple(of:2)
                    m.box(center,V3(0.014,0.092,0.092),black ? ink : 0xfff8de)
                    m.box(center+up*0.092,V3(0.014,0.092,0.092),black ? 0xfff8de : ink)
                }
                let face = V3(0,roof+0.117,0.22+sign*0.106)
                // TAXI in a three-column stencil, readable from both ends.
                let letters = [[7,2,2,2,2],[2,5,7,5,5],[5,5,2,5,5],[7,2,2,2,7]]
                for (i,rows) in letters.enumerated() {
                    for (j,row) in rows.enumerated() {
                        for col in 0...2 where row & (4 >> col) != 0 {
                            let p = face + V3(sign*Float(4*i+col-7)*0.028,Float(2-j)*0.022,0)
                            let x = east*0.014, y = up*0.011
                            m.quad(p-x-y,p+x-y,p+x+y,p-x+y,ink,south*sign)
                        }
                    }
                }
            }
            return
        case .van:
            // Split cargo doors, vertical lights, hinges and sliding door tracks.
            m.box(V3(0,belt+0.02,end),V3(0.018,0.32,0.015),rubber)
            m.box(V3(0,roof-0.05,roofEnd+0.01),V3(0.46,0.038,0.026),0xff514b)
            for sign in signs {
                m.box(V3(sign*0.803,1.29,baseEnd),V3(0.082,0.465,0.125),0xbd2039)
                m.box(V3(sign*0.803,1.36,baseEnd+0.065),V3(0.046,0.26,0.015),0xff514b)
                m.box(V3(sign*(width+0.013),0.993,0.96),V3(0.033,0.036,1.87),rubber)
                for y: Float in [0.55,0.95] {
                    m.box(V3(sign*0.686,y,end+0.012),V3(0.118,0.06,0.036),ink)
                }
            }
            return
        case .hatch,.wagon,.suv: break
        }
        let spoiler = V3(0,roof-0.038,roofEnd+0.063)
        m.box(spoiler,V3(roofWidth*2.08,0.057,hatch ? 0.266 : 0.176),hatch ? ink : paint)
        m.box(spoiler+south*(hatch ? 0.135 : 0.091),V3(0.51,0.027,0.012),0xff2e36)
        let antenna = V3(0,roof,roofEnd-0.38)
        m.solid(antenna,antenna+V3(0,0.079,0.084),ink,[V3(0,0.03,0.079),V3(1,0.007,0.011)],n:6)
    }

    private func fascias(_ m: inout WorldMesh) {
        let nose = -end, tail = end
        let head = beltHeight(nose)-0.125
        let rear = beltHeight(tail)-0.145
        let w = width-0.123
        // Both light clusters wrap around a chamfer to the rear quarter.
        m.box(V3(0,rear,tail+0.009),V3(2*w,0.158,0.036),suv ? rubber : shade)
        m.box(V3(0,rear+0.029,tail+0.029),V3(1.37,0.026,0.012),0xdc2736)
        for side in signs {
            let outer = east*side
            let light = V3(side*(w-0.162),rear,tail+0.032)
            let lamp = hatch ? V3(0.335,0.14,0.042) : V3(0.413,0.126,0.046)
            m.box(light,lamp,0xb91832)
            let edge = light+south*0.025
            let wide: Float = hatch ? 0.284 : 0.346
            m.box(edge+up*0.027,V3(wide,0.035,0.016),0xff514b)
            m.box(edge+V3(side*0.1,-0.025,0),V3(0.068,0.073,0.017),0xff4a40)
            m.box(edge+V3(-side*0.05,-0.025,0),V3(0.136,0.024,0.016),0xffdfce)
            let r = V3(side*(width-0.109),rear,tail+0.039)
            let corner = V3(side*(width-0.024),rear+0.019,tail-0.095)
            let s = V3(side*(width+0.014),rear+0.037,tail-0.256)
            for (p,q) in [(r,corner),(corner,s)] {
                let top = p+up*0.052, tip = q+up*0.052
                m.quad(p-up*0.049,top,tip,q-up*0.049,0xe82437,outer+south)
                m.quad(top,tip,tip-outer*0.054,top-outer*0.054,0xb91832)
                m.tube(p+up*0.034,q+up*0.034,0.014,0xff5b40,n:5)
            }
            let seam = V3(side*0.461,rear-0.078,tail+0.005)
            let latch = V3(side*0.437,clearance+0.174,tail+0.005)
            m.tube(seam,latch,0.007,shade,n:4)
            m.tube(latch,latch*V3(0,1,1),0.007,shade,n:4)
            if suv {
                m.box(light+V3(side*0.131,-0.089,0),V3(0.079,0.219,0.051),0xf72133)
            }

            // Split LED running lights and amber corner markers.
            let p = V3(side*(w-0.14),head,nose-0.019)
            m.box(p,V3(0.321,0.139,0.049),ink)
            m.box(p+V3(0,0.021,-0.025),V3(0.277,0.057,0.019),0xe5faff)
            m.box(p+V3(side*0.080,-0.026,-0.025),V3(0.114,0.035,0.017),0xa4ebff)
            m.box(p+V3(side*0.152,0,-0.017),V3(0.032,0.099,0.024),0xff9242)
            let a = p+outer*0.153, b = V3(side*(width+0.004),head+0.051,nose+0.191)
            let mid = V3(side*(width-0.028),head+0.026,nose+0.095)
            m.quad(a-up*0.063,a+up*0.068,mid+up*0.053,mid-up*0.042,0xe3f6ff,outer-south)
            m.quad(mid-up*0.042,mid+up*0.053,b+up*0.042,b-up*0.016,0xe3f6ff,outer-south)
            let fog = V3(side*0.619,clearance+0.148,nose-0.031)
            m.box(fog,V3(0.197,0.105,0.054),rubber)
            m.box(fog-south*0.029,V3(0.112,0.029,0.007),0xfffcd3)
            let ref = V3(side*0.614,clearance+0.139,tail+0.035)
            m.box(ref,V3(0.142,0.033,0.028),0xff4132)
        }

        let grilleY = (head+clearance+0.069)*0.5
        let grilleH = head-clearance-0.012
        m.box(V3(0,grilleY,nose-0.011),V3(0.854,grilleH,0.043),ink)
        if suv {
            for i in -3...3 {
                m.box(V3(Float(i)*0.114,grilleY,nose-0.032),V3(0.027,grilleH*0.86,0.021),metal)
            }
        } else {
            for i in -2...2 {
                let p = V3(0,grilleY+Float(i)*0.068,nose-0.036)
                m.box(p,V3(0.784,0.016,0.018),i == 2 ? metal : 0x434a53)
            }
        }
        let bumperH: Float = suv ? 0.151 : 0.094
        for sign in signs {
            let bumper = V3(0,clearance+bumperH*0.37,end*sign)
            m.box(bumper,V3(2*w+0.075,bumperH,0.128),rubber)
            if suv { m.box(bumper+south*sign*0.067,V3(0.966,0.069,0.011),metal) }
            let badge = V3(0,sign > 0 ? rear : head,end*sign)
            let c = badge+south*sign*0.051
            m.tube(c-south*0.016,c+south*0.016,0.071,ink,n:8,caps:true)
            for x: Float in [-1,1] {
                let a = c+V3(x*0.045,0.019,sign*0.018)
                let b = c+V3(0,-0.023,sign*0.018)
                m.tube(a,b,0.012,metal,n:4)
            }
            let y = sign > 0 ? rear-0.235 : grilleY-0.037
            license(&m,V3(0,y,(end+0.051)*sign),sign)
        }
        for side in signs where coupe || side < 0 {
            let exhaust = V3(side*0.49,clearance+0.012,end+0.067)
            m.tube(exhaust-south*0.145,exhaust,0.045,metal,n:10,caps:true)
            m.tube(exhaust,exhaust+south*0.004,0.034,ink,n:10,caps:true)
        }
    }

    private func license(_ m: inout WorldMesh,_ center: V3,_ sign: Float) {
        let out = south*sign
        m.box(center-out*0.022,V3(0.489,0.145,0.063),ink)
        m.box(center+out*0.013,V3(0.453,0.122,0.014),0xfff5dc)
        m.box(center+V3(-sign*0.198,0,sign*0.021),V3(0.054,0.126,0.008),0x2264d7)
        // Four characters in an original three-column stencil alphabet.
        let digits: [Character:[Int]] = [
            "O":[7,5,5,5,7], "Z":[7,1,2,4,7], "0":[7,5,5,5,7],
            "1":[2,6,2,2,7], "2":[7,1,7,4,7], "3":[7,1,7,1,7],
            "4":[5,5,7,1,1], "5":[7,4,7,1,7], "6":[7,4,7,5,7],
            "7":[7,1,2,2,2], "8":[7,5,7,5,7], "9":[7,5,7,1,7]
        ]
        for (i,c) in plate.enumerated() {
            guard let glyph = digits[c] else { continue }
            for (j,row) in glyph.enumerated() {
                for col in 0...2 where row & (4 >> col) != 0 {
                    let x = 0.029+Float(i-2)*0.075+Float(col-1)*0.017
                    let p = center+V3(sign*x,Float(2-j)*0.018,sign*0.022)
                    let w = east*0.009, h = up*0.009
                    m.quad(p-w-h,p+w-h,p+w+h,p-w+h,ink,out)
                }
            }
        }
    }

    private func wheel(_ m: inout WorldMesh,_ side: Float) {
        let r = radius, rim = r*(suv ? 0.625 : 0.728)
        let axis = east*side
        let inner = axis*(-0.097), outer = axis*0.097
        m.solid(inner,outer,0x151b26,[
            V3(0,0,0),V3(0,r-0.029,r-0.029),V3(0.083,r-0.008,r-0.008),V3(0.21,r,r),
            V3(0.79,r,r),V3(0.917,r-0.008,r-0.008),V3(1,r-0.029,r-0.029),
            V3(1,rim,rim),V3(1,0,0)
        ],n:24)
        m.tube(outer,axis*0.103,rim,metal,n:24,caps:true)
        m.tube(axis*0.103,axis*0.104,rim-0.016,ink,n:24,caps:true)
        m.tube(axis*0.104,axis*0.105,rim*0.62,0x465366,n:16,caps:true)
        m.tube(axis*0.105,axis*0.114,0.054,metal,n:12,caps:true)
        m.tube(axis*0.114,axis*0.117,0.030,ink,n:10,caps:true)
        let count = hatch ? 5 : suv ? 6 : coupe ? 10 : 8
        for j in 0..<count {
            let t = Float(j)*2*Float.pi/Float(count)
            let d = V3(0,cos(t),sin(t))
            let e = cross(axis,d)
            let offset = axis*0.109
            let start = offset+d*0.034
            let finish = offset+d*(rim-0.009)
            let blade: Float = hatch ? 0.04 : suv ? 0.036 : 0.019
            m.quad(start-e*0.009,start+e*0.021,finish+e*blade,finish-e*0.006,metal,axis)
            m.quad(start-e*0.014,start-e*0.009,finish-e*0.006,finish-e*blade,0x738091,axis)
        }
    }
}

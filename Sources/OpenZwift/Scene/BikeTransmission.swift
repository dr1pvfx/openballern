import Foundation
import simd

/// Visual hardware follows the game's pitch circles even on mixed custom
/// builds. The axle, chain and pedal transforms are shared by all finishes.
enum BikeTransmission {
    private static let black: UInt32 = 0x141923
    private static let slate: UInt32 = 0x354153
    private static let alloy: UInt32 = 0x108795a7
    private static let nickel = BikeMesh.silver
    private static let turn = Float.pi * 2

    private static func radial(_ a: Float) -> V3 { V3(0,cos(a),sin(a)) }

    struct Stack {
        let count, low, high: Int

        init(_ kit: RiderKit) {
            switch kit.designValue("cassette") {
            case "11s · 11–30": (count,low,high) = (11,30,11)
            case "12s · 11–34": (count,low,high) = (12,34,11)
            case "12s · 10–44": (count,low,high) = (12,44,10)
            case "13s · 10–46": (count,low,high) = (13,46,10)
            default:
                let group = kit.designerGroupset
                count = group?.cogs ?? 10
                low = (group?.single ?? (kit.model.tyre > 0.035)) ? 44 : 34
                high = group?.name.hasPrefix("SRAM") == true ? 10 : 11
            }
        }

        func engagedIndex(active: Int) -> Int { min(count-5,low-active) }

        // Keep the selected sprocket centred over the running chain. Between
        // the three known tooth counts, round each step to a whole tooth.
        func teeth(_ index: Int, active: Int) -> Int {
            let at = engagedIndex(active:active)
            let part = index < at ? Float(index)/Float(at) : Float(index-at)/Float(count-1-at)
            let first = index < at ? low : active
            let last = index < at ? active : high
            return first + Int((Float(last-first)*part).rounded())
        }
    }

    /// The spline carrier, separate toothed plates and lockring all spin on
    /// the freehub joint. A stamped plate shares one face across both sides.
    static func cassette(_ m: inout WorldMesh, _ kit: RiderKit, center: V3, radius: Float) {
        let stack = Stack(kit)
        let active = Int((radius*turn/0.0127).rounded())
        let paint = kit.designRGB("cassetteColor")
        let broad = stack.low > 40
        let n = stack.engagedIndex(active:active)
        let carrier: UInt32 = kit.designerGroupset?.name.hasPrefix("SRAM") == true ? black : slate
        for i in 0..<stack.count {
            let pitchX: Float = i < n ? 0.024/Float(n) : 0.0124/Float(stack.count-1-n)
            let x = Float(i-n)*pitchX
            let hub = center + east*x
            let teeth = stack.teeth(i,active:active)
            let r = i == n ? radius : Float(teeth)*0.0127/turn
            let pitch = turn/Float(teeth)
            let root = r-0.0025
            let inner = max(0.012,r-(i == 0 ? 0.013 : 0.010))
            let metal = paint ?? (i == 0 && broad ? slate : i.isMultiple(of:2) ? alloy : nickel)
            let edge: UInt32 = paint.map { BikeMesh.mix($0,black,0.44) } ?? carrier
            for j in 0..<teeth {
                let angle = (Float(j) + Float(i)*0.21)*pitch
                let a = radial(angle), b = radial(angle+pitch)
                let l = hub + a*root, h = hub + b*root
                let rise = hub + radial(angle+pitch*0.26)*(r+0.0022)
                let fall = hub + radial(angle+pitch*0.69)*(r+0.0022)
                m.quad(hub+a*inner,l,h,hub+b*inner,metal,east)
                m.quad(l,rise,fall,h,j.isMultiple(of:5) ? edge : metal,east)
                let lip = east*0.0019
                m.quad(l,h,h-lip,l-lip,edge,a+b)
            }
            // Larger sprockets cut away material between the spider arms.
            let spokes = i < 3 ? 6 : 4
            for j in 0..<spokes {
                let angle = turn*Float(j)/Float(spokes)+Float(i)*0.26
                let outer = inner+0.0007
                let a = hub + radial(angle)*0.012
                let b = hub + radial(angle+0.61)*0.012
                let c = hub + radial(angle+0.48)*outer
                let d = hub + radial(angle+0.21)*outer
                m.quad(a,b,c,d,i < 3 ? carrier : metal,east)
            }
        }
        let lock = center+east*0.013
        m.tube(lock-east*0.003,lock+east*0.001,0.016,carrier,n:14,caps:true)
        m.tube(lock+east*0.001,lock+east*0.002,0.012,nickel,n:12,caps:true)
    }

    private static func pulley(_ m: inout WorldMesh, _ c: V3, tint: UInt32, wrap: Int8) {
        let fixed = m.joint
        m.joint = wrap
        let face = c + east*0.002
        for i in 0..<24 {
            let a = radial(turn*Float(i)/24), b = radial(turn*Float(i+1)/24)
            let l = face + a*(i.isMultiple(of:2) ? 0.025 : 0.021)
            let r = face + b*(i.isMultiple(of:2) ? 0.021 : 0.025)
            m.quad(face+a*0.016,l,r,face+b*0.016,black,east)
            if i.isMultiple(of:4) {
                m.quad(face+a*0.006,face+a*0.017,face+b*0.017,face+b*0.006,tint,east)
            }
        }
        m.joint = fixed
        m.tube(c-east*0.011,c+east*0.011,0.009,black,n:10,caps:true)
        m.tube(c+east*0.011,c+east*0.012,0.0045,nickel,n:6,caps:true)
    }

    /// Fixed hanger, articulated body and split cage. The chain passes
    /// between the two cheeks, with a window over each jockey wheel.
    static func rear(_ m: inout WorldMesh, _ kit: RiderKit, axle: V3, guide: V3, tension: V3) {
        let group = kit.drivePart("derailleur")
        let style = group?.name ?? ""
        let axs = style.hasPrefix("SRAM")
        let ergo = style.hasPrefix("Campagnolo")
        let di2 = style.hasSuffix("Di2")
        let vintage = kit.model == .retro || style == "Sugino 75"
        let clutch = group?.single ?? (kit.model.tyre > 0.035)
        let body = group?.color ?? (vintage ? nickel : 0x242c38)
        let trim = group?.spider ?? (vintage ? alloy : 0x525f71)
        let mount = axle + V3(0.023,0,0)
        let pivot = mount + V3(0,-0.032,0.009)
        let lower = guide + V3(0.018,0.006,0.003)
        m.solid(mount,pivot,alloy,[V3(0,0.004,0.011),V3(0.48,0.004,0.008),V3(1,0.004,0.012)],n:6)
        m.tube(pivot-east*0.008,pivot+east*0.011,0.013,body,n:10,caps:true)
        // The motor and battery sit behind the hanger. Cable-actuated
        // versions instead expose the barrel adjuster and a loop of housing.
        let back = pivot + V3(0,-0.021,0.032)
        if axs || di2 || style == "Campagnolo Super Record" {
            let t = axs ? V3(0,0.024,0.014) : V3(0,0.014,-0.013)
            let p = back + t, q = back - t
            let w: Float = axs ? 0.016 : 0.012
            m.solid(p,q,black,[.zero,V3(0,w*0.8,0.009),V3(0.12,w,0.015),V3(0.80,w,0.015),
                                V3(1,w*0.72,0.012),V3(1,0,0)],n:8)
            m.solid(p,q,trim,[V3(0.16,w+0.001,0.016),V3(0.23,w+0.001,0.016)],n:8)
            m.tube(back,pivot,0.011,body)
        } else {
            let entry = back - up*0.007
            let exit = mount - south*0.069 - up*0.013
            BikeMesh.curve(&m,exit,mount+south*0.102,entry+south*0.076-up*0.038,entry,0.0026,black,steps:12)
            m.tube(entry,pivot-up*0.012,0.006,body)
            m.tube(entry,entry+south*0.012,0.005,nickel,caps:true)
        }
        let offset = east*0.012
        for sign: Float in [-1,1] {
            let rail = south*sign*0.013
            m.solid(pivot+rail,lower+rail,trim,[V3(0,0.007,0.005),V3(1,0.006,0.006)],n:6)
        }
        m.solid(pivot+offset,lower+offset,body,[V3(-0.15,0,0),V3(-0.04,0.008,0.014),
            V3(0.44,0.011,ergo ? 0.017 : 0.021),V3(0.9,0.008,0.016),V3(1.05,0,0)],n:8)
        let face = (pivot+lower)*0.5 + east*0.0238
        let tab = ergo ? V3(0,0.002,0.016) : V3(0,0.005,0.017)
        m.quad(face+tab,face-tab,face-tab-up*0.004,face+tab-up*0.004,trim,east)
        if let group {
            let name = di2 ? "Di2" : axs && !clutch ? "AXS" : group.word
            KitDecal.text(name).draw(&m,color:BikeMesh.contrast(body),maxWidth:0.034,maxHeight:0.010,normal:east) { x,y in
                face-south*x+up*(y+0.007-x*0.19)
            }
        }
        for p in [pivot,lower] {
            let size: Float = p == lower && clutch ? 0.018 : 0.011
            m.tube(p-east*0.005,p+east*0.021,size,body,n:10,caps:true)
            m.tube(p+east*0.021,p+east*0.022,size*0.72,trim,n:8,caps:true)
            m.tube(p+east*0.022,p+east*0.023,0.004,nickel,n:6,caps:true)
        }
        let normal = normalize(cross(tension-guide,east))
        for sign: Float in [-1,1] {
            let plate = east*sign*0.008
            let wide: Float = clutch ? 0.016 : 0.012
            for edge: Float in [-1,1] {
                let bow = normal*edge*wide
                let middle = (guide+tension)*0.5+plate+bow*0.65
                for axle in [guide,tension] {
                    m.solid(axle+plate+bow*0.33,middle,edge > 0 ? trim : body,
                            [V3(0,0.0025,0.006),V3(1.02,0.002,0.003)],n:4)
                }
            }
        }
        pulley(&m,guide,tint:trim,wrap:31)
        pulley(&m,tension,tint:trim,wrap:33)
    }

    static func front(_ m: inout WorldMesh, _ kit: RiderKit, center: V3, radius: Float) {
        let f = kit.model.fit
        let group = kit.designerGroupset
        let color = group?.color ?? (kit.model == .retro ? nickel : slate)
        let axis = normalize(f.seat-f.crank)
        let clamp = f.crank + axis*(radius+0.044)
        let point = center + up*(radius+0.012)
        let n = kit.model.steel ? Float(0.017) : 0.023
        m.tube(clamp-axis*0.007,clamp+axis*0.007,n,color,n:10)
        m.solid(clamp+east*0.01,point+south*0.02,color,
                [V3(0,0.011,0.009),V3(0.56,0.014,0.015),V3(1,0.010,0.013)],n:8,right:south)
        let motor = clamp + east*0.037
        if group?.name.hasSuffix("Di2") == true || group?.name.hasPrefix("SRAM") == true {
            let top = motor+axis*0.022
            m.solid(motor-axis*0.016,top,color,[.zero,V3(0.14,0.012,0.016),V3(0.68,0.013,0.021),
                                               V3(0.94,0.010,0.013),V3(1,0,0)],n:8)
            m.tube(top-east*0.006,top+east*0.006,0.004,slate,n:6,caps:true)
        }
        m.tube(motor,motor+east*0.015,0.005,nickel,caps:true)
        for side: Float in [-1,1] {
            let head = point + east*(side*0.007)
            let tail = head+south*0.068
            let nose = head-south*0.024
            m.solid(nose,tail,nickel,[.zero,V3(0.14,0.002,0.005),V3(0.74,0.002,0.005),
                                      V3(1,0.002,0.011),V3(1,0,0)],n:6)
            m.tube(head+south*0.013,clamp+east*0.024,0.005,slate)
        }
    }
}

#if DEBUG && os(macOS)
import simd
import Foundation

/// Local demo build. The frame, drivetrain, wheel and contact dimensions
/// come from the Garage. Only add the details specific to this one bike.
enum RidgeBike {
    static let kit: RiderKit = {
        var kit = RiderKit()
        kit.select(.terraRace)
        kit.helmet = .pearl
        kit.shell = .aero
        kit.pattern = .signal
        kit.design = [
            "frameName": "ORBEA", "frameColor": "#7545A2", "decalColor": "#F245A8",
            MeasuredBuild.field: "@44mm/165mm/8800g", "guards": "None",
            "frontWheel": "Auvren Track 30", "rearWheel": "Auvren Track 30",
            "rimColor": "#15161A", "rimName": "OQUO", "rimGraphics": "Stealth",
            "rimDecalColor": "#68696D", "sidewallColor": "#171818",
            "tyreName": "GRAVEL SPEEDERO", "spokeColor": "#222225",
            "bars": "Gravel flare", "hoodColor": "#101014", "tapeColor": "#181718",
            "saddleColor": "#121213", "bagColor": "#15151A", "bottles": "Double",
            "groupset": "Larm Range", "groupsetName": "SRAM", "derailleurName": "RIVAL",
            "crankName": "FORCE", "crankColor": "#1D1D21", "pedals": "Baniyes Trail Clip",
            "jerseyColor": "#F33615", "graphicColor": "#FFF6DE", "accentColor": "#3A201C",
            "glasses": "Shield", "lensColor": "#92462B"
        ]
        return kit
    }()

    static func append(to mesh: inout WorldMesh, body: RiderBody) {
        var stock = kit
        // Replace the default flat decals and saddle reflector with
        // conforming artwork and a separate post-mounted light.
        stock.design?["decalStyle"] = "Blank"
        stock.design?["lights"] = "None"
        stock.design?["tyreName"] = ""
        BikeMesh.append(to: &mesh, kit: stock, body: body)
        let fit = kit.model.fit
        mesh.joint = 4
        lettering(&mesh, fit)
        rearLamp(&mesh, fit)
        // Reflective registration stripe below the dropped seat cluster.
        let tube = normalize(fit.seat - fit.crank)
        let edge = cross(east, tube)*0.004
        for side: Float in [-1,1] {
            let a = fit.seat - tube*0.025 + east*(side*0.0213)
            let b = a - tube*0.078
            mesh.quad(a-edge, a+edge, b+edge, b-edge, 0x10ccc8ce, east*side)
        }
        mesh.joint = 8
        // Round power-meter battery cover on the non-drive crank spindle.
        mesh.tube(-east*0.070, -east*0.078, 0.015, 0x151519, n: 14, caps: true)
        mesh.tube(-east*0.078, -east*0.079, 0.012, 0x363539, n: 12, caps: true)
        for wheel: Int8 in [6, 7] {
            mesh.joint = wheel
            sidewall(&mesh, fit)
        }
    }

    private static func rearLamp(_ m: inout WorldMesh, _ fit: BikeFit) {
        let post = normalize(fit.saddle - fit.seat)
        let clamp = fit.seat + post*0.030
        let mount = clamp + south*0.036
        m.tube(clamp-post*0.010,clamp+post*0.010,0.021,0x15141b,n:12,caps:true)
        m.box(mount-south*0.014,V3(0.030,0.022,0.027),0x111217)
        m.solid(mount-up*0.032,mount+up*0.032,0x121518,[
            V3(0,0,0),V3(0.08,0.016,0.009),V3(0.19,0.019,0.011),
            V3(0.81,0.019,0.011),V3(0.92,0.016,0.009),V3(1,0,0)
        ],n:12)
        let lens = mount + south*0.010
        // Bit 27 marks the lens as emissive. Leave the housing unlit.
        m.solid(lens-up*0.029,lens+up*0.029,0x08ff1610,[
            V3(0,0,0),V3(0.09,0.012,0.005),V3(0.20,0.016,0.007),
            V3(0.8,0.016,0.007),V3(0.91,0.012,0.005),V3(1,0,0)
        ],n:12)
    }

    private static func sidewall(_ m: inout WorldMesh, _ fit: BikeFit) {
        let radius = fit.wheelRadius - 0.023
        for side: Float in [-1,1] {
            let axis = east*side
            func mark(_ text: String, _ angle: Float, _ size: Float, _ width: Float, _ tint: UInt32) {
                KitDecal.text(text).draw(&m, color: tint, maxWidth: width, maxHeight: size, normal: axis) { x,y in
                    let a = side * (angle - (x + 0.12*y)/radius)
                    return axis*0.0224 + V3(0,cos(a),sin(a))*(radius+y)
                }
            }
            mark(kit.designValue("tyreName") ?? "", 0, 0.008, 0.121, 0xe9e5e2)
            mark("HD", -0.18, 0.008, 0.017, 0xd42827)
            mark("44", -0.24, 0.007, 0.014, 0xff8a26)
            mark("TUFO", -0.34, 0.010, 0.038, 0xe9e5e2)
        }
    }

    // Wide, slanted letters wrapped directly onto each side of the
    // elliptical down tube. Use curved strips instead of a flat billboard.
    private static func lettering(_ m: inout WorldMesh, _ fit: BikeFit) {
        let start = fit.crank
        let delta = fit.crown + up*0.029 - start
        let center = start + delta*0.5
        let along = normalize(delta), across = normalize(cross(east,along))
        let ink = kit.designRGB("decalColor") ?? 0xf245a8
        for sign: Float in [-1,1] {
            let axis = east*sign
            func point(_ x: Float, _ y: Float) -> V3 {
                let v = y-0.5
                let height = v*0.042
                let f = height / 0.034
                let width: Float = 0.027 * sqrt(1 - f*f) + 0.0005
                let offset = (x - 3.13 + 0.14*v) * 0.060
                return center + along*(sign*offset) + across*height + axis*width
            }
            func band(_ base: Float, _ top: Float, _ profile: (Float) -> (Float, Float)) {
                let count = max(4, Int(ceil((top-base)*72)))
                var previous = profile(base)
                var y = base
                for i in 1...count {
                    let nextY = base + (top-base)*Float(i)/Float(count)
                    let next = profile(nextY)
                    m.quad(point(previous.0,y), point(previous.1,y),
                           point(next.1,nextY), point(next.0,nextY), ink, axis)
                    previous = next
                    y = nextY
                }
            }
            func bar(_ x: Float, _ x2: Float, _ y: Float, _ y2: Float) {
                band(y,y2) { _ in (x,x2) }
            }
            // Rounded outer shoulders, with a matching inner counter.
            func bowl(_ start: Float, _ end: Float, _ low: Float, _ high: Float, _ open: Bool) {
                let r = (high-low)*0.46
                let inset: Float = 0.16
                func cut(_ y: Float, _ radius: Float) -> Float {
                    let edge = max(0, max(low + r - y, y - high + r))
                    return sqrt(max(0, radius*radius - edge*edge))
                }
                let left = open ? start : start+r
                let right = end-r
                for (a,b) in [(low,low+inset),(high-inset,high)] {
                    band(a,b) { y in (open ? left : left-cut(y,r),right+cut(y,r)) }
                }
                band(low+inset,high-inset) { y in (right+cut(y,r-inset), right+cut(y,r)) }
                if !open {
                    band(low+inset,high-inset) { y in (left-cut(y,r),left-cut(y,r-inset)) }
                }
            }
            bowl(0,1.18,0,1,false)
            bar(1.31,1.50,0,1)
            bowl(1.50,2.38,0.38,1,true)
            band(0,0.38) { y in (2.16-0.86*y,2.42-0.86*y) }
            bar(2.56,2.75,0,1)
            bowl(2.75,3.55,0.50,1,true)
            bowl(2.75,3.60,0,0.50,true)
            bar(3.75,3.94,0,1)
            bar(3.94,4.76,0.84,1)
            bar(3.94,4.68,0.42,0.58)
            bar(3.94,4.76,0,0.16)
            band(0,1) { y in (4.87+0.53*y,5.10+0.53*y) }
            band(0,1) { y in (6.03-0.53*y,6.26-0.53*y) }
            bar(5.18,5.95,0.25,0.41)
        }
    }
}
#endif

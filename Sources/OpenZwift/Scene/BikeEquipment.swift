import Foundation
import simd

extension BikeMesh {
    static func saddle(_ m: inout WorldMesh, _ kit: RiderKit, contact p: V3) {
        let style = kit.designValue("saddle")
        let width, length, padding, nose: Float
        switch style {
        case "Faron Short": (width,length,padding,nose) = (0.078,0.248,0.021,0.022)
        case "Cervelle Slim": (width,length,padding,nose) = (0.067,0.275,0.016,0.016)
        case "Serevik Wide": (width,length,padding,nose) = (0.075,0.238,0.018,0.023)
        case "Bracken Leather": (width,length,padding,nose) = (0.087,0.279,0.034,0.019)
        case "Solvane Compact": (width,length,padding,nose) = (0.072,0.245,0.025,0.017)
        default: (width,length,padding,nose) = (0.073,0.254,0.022,0.021)
        }
        let leather = style == "Bracken Leather"
        let cover = kit.designRGB("saddleColor") ?? (leather ? 0x9a5031 : rubber)
        let tail = p + south*0.095
        let tip = tail - south*length
        for sign: Float in [-1,1] {
            let side = east*sign
            line(&m,[p+V3(sign*0.048,-0.01,0.052),p+V3(sign*0.023,-0.047,0.023),
                     p+V3(sign*0.023,-0.044,-0.036),p+V3(sign*0.012,-0.009,-0.107)],0.004,silver)
            let half = width*0.52
            m.solid(tail+side*(width-half),tip+side*nose*0.33,cover,
                    [V3(0,0.006,0.007),V3(0.06,half*0.8,padding*0.81),V3(0.19,half,padding),
                     V3(0.33,half*0.93,padding*0.78),V3(0.65,nose*0.66,0.012),
                     V3(0.9,nose*0.71,0.012),V3(1,0,0)],n:10)
            if leather {
                for j in 0..<4 {
                    let pos = tail+V3(sign*width*0.8,0.017,-0.024-Float(j)*0.013)
                    m.ball(pos,V3(repeating:0.005),0xffc867,n:6,rings:3)
                }
                line(&m,[tail+side*0.059-up*0.01,tail+side*0.049-up*0.044,p-up*0.039],0.005,silver)
            }
        }
        let clamp = p-up*0.045-south*0.009
        m.solid(clamp-south*0.024,clamp+south*0.024,graphite,
                [V3(0,0,0),V3(0.09,0.030,0.009),V3(0.5,0.031,0.015),V3(0.91,0.030,0.009),V3(1,0,0)],n:8)
        for side: Float in [-1,1] {
            let x = east*side
            m.tube(clamp+x*0.026,clamp+x*0.032,0.006,silver,n:6,caps:true)
            m.tube(clamp+x*0.032,clamp+x*0.0327,0.003,rubber,n:6,caps:true)
        }
        let lights = kit.designValue("lights")
        if lights == nil || lights == "Rear" || lights == "Front and rear" {
            let offset: Float = lights == nil ? 0.041 : 0.098
            let lamp = p-up*0.059+south*offset
            if lights != nil { m.tube(p-up*0.04,lamp,0.009,graphite) }
            m.box(lamp,V3(0.049,0.022,0.022),rubber)
            m.box(lamp+south*0.013,V3(0.041,0.016,0.006),0xff3f29)
        }
    }

    static func cockpit(_ m: inout WorldMesh, _ kit: RiderKit) {
        let model = kit.model, f = model.fit
        let cosmetics = BikeCosmetics(kit: kit)
        let g = f.grip
        let bars = kit.designValue("bars")
        let flat = kit.designerFlatBar
        let hoodPaint = kit.designRGB("hoodColor") ?? rubber
        let levers = kit.designRGB("leverColor")
        let wrap = kit.designRGB("tapeColor") ?? rubber
        let style = kit.designValue("tape")
        let trim = kit.designRGB("frameAccent") ?? contrast(wrap)
        let stemStyle = kit.designValue("stem")
        let split = kit.catalogueBike == .colnavaJ1RS && stemStyle == "Integrated" && bars == "Aero"
        let computer = kit.designValue("computer")
        let width: Float = g.x
        let ride = model == .zwiftRide
        let bar = AshTap.bar(kit)
        if let mount = AshTap(kit) { RiderCigarette.ashtray(&m, mount: mount) }
        let base = V3(0,bar.y-0.007,f.head.z+0.013)
        let stem = kit.designRGB("stemColor") ?? (model == .retro || stemStyle == "Classic quill" ? silver : rubber)
        let steering = kit.designRGB("stemColor") ?? graphite
        m.tube(f.head,base,ride ? 0.026 : 0.016,stem,n:12)
        m.tube(base-up*0.016,base+up*0.019,0.022,graphite,n:12,caps:true)
        switch stemStyle {
        case "Integrated":
            if split {
                let origin = f.head - south * 0.046 - up * 0.021
                for side: Float in [-1, 1] {
                    let root = origin + east * (0.020 * side)
                    let end = bar + east * (0.091 * side)
                    m.solid(root,end,stem,[V3(0,0.018,0.020),V3(0.47,0.024,0.014),
                                            V3(1,0.028,0.014)],n:12,right:south)
                }
                m.solid(f.crown-south*0.044,origin,kit.paintRGB,
                        [V3(0,0.019,0.024),V3(0.56,0.022,0.029),V3(1,0.018,0.019)],n:12)
            } else {
                m.solid(base,bar,stem,[V3(0,0.027,0.021),V3(0.51,0.032,0.016),V3(1,0.060,0.017)],n:10)
            }
        case "Classic quill":
            curve(&m,base-up*0.032,base+up*0.024,bar,bar,0.013,stem)
        case "Adjustable":
            let pivot = base-south*0.026-up*0.022
            line(&m,[base,pivot,bar],0.017,stem)
            m.tube(pivot-east*0.026,pivot+east*0.026,0.021,graphite,n:12,caps:true)
            m.tube(pivot-east*0.027,pivot+east*0.027,0.009,silver,n:6,caps:true)
        default:
            m.solid(base,bar,stem,[V3(0,0.019,0.019),V3(0.78,0.017,0.014),V3(1,0.019,0.017)],n:10)
            if stemStyle == "Forged" {
                for sign: Float in [-1,1] {
                    let p = bar+east*sign*0.024
                    m.tube(p,p-south*0.026,0.008,silver,n:6,caps:true)
                }
            }
        }
        if !split {
            m.tube(bar-east*0.023,bar+east*0.023,0.022,steering,n:10,caps:true)
            stemHardware(&m,base:base,bar:bar,integrated:ride || stemStyle == "Integrated")
        }
        if ride {
            let center = bar + V3(0,0.062,-0.047)
            m.box(center,V3(0.298,0.018,0.171),graphite)
            m.box(center+up*0.010,V3(0.265,0.006,0.150),rubber)
            m.box(center+south*0.082+up*0.013,V3(0.294,0.022,0.009),graphite)
            for x: Float in [-0.08,0.08] { m.tube(bar+east*x,center+east*x,0.012,rubber) }
            m.box(f.head+south*0.037+up*0.018,V3(0.037,0.025,0.025),0xff6a00)
        }
        if computer == nil && [.brff,.terraRace,.ajcpt3,.wechsel,.vanyon].contains(model) ||
            computer != nil && computer != "None" {
            headUnit(&m,bar:bar,indoor:ride,kind:computer)
        }
        let lights = kit.designValue("lights")
        if lights == "Front" || lights == "Front and rear" {
            let lamp = bar+V3(0.061,-0.04,-0.061)
            m.tube(bar+east*0.061,lamp,0.008,graphite)
            m.tube(lamp+south*0.035,lamp-south*0.029,0.025,rubber,n:12,caps:true)
            m.tube(lamp-south*0.029,lamp-south*0.033,0.021,0xfffab2,n:12,caps:true)
        }
        if kit.designValue("bag") == "Bar bag" {
            let p = bar-south*0.077-up*0.068
            let fabric = kit.designRGB("bagColor") ?? 0x526265
            m.tube(p-east*0.12,p+east*0.12,0.063,fabric,n:12,caps:true)
            for side: Float in [-1,1] {
                let x = east*side
                m.tube(p+x*0.070,p+x*0.087,0.065,rubber,n:12)
                m.tube(p+x*0.08,bar+x*0.08,0.01,graphite)
            }
            m.box(p-south*0.061,V3(0.073,0.013,0.005),cream)
        }
        for sign: Float in [-1,1] {
            let x = east*sign
            let grip = V3(sign*width,g.y,g.z)
            if flat {
                let top = grip - x*0.092
                let end = grip + x*0.072
                curve(&m,bar,bar+x*0.1,top-x*0.054-south*0.023,top,0.013,steering)
                wrapped(&m,top,top+x*0.045,end-x*0.045,end,0.018,wrap,trim,style)
                m.tube(end,end+x*0.008,0.019,kit.paintRGB,n:8,caps:true)
                if model != .kubikes && !cosmetics.noBrakes {
                    line(&m,[top,top-south*0.054,grip-south*0.061],0.006,levers ?? silver)
                }
                continue
            }
            let turn = bar+x*(width-0.057)
            if bars == "Aero" {
                let root = split ? bar + x * 0.090 : bar
                m.solid(root,turn,steering,[V3(0,0.038,0.014),V3(0.83,0.029,0.012),V3(1,0.022,0.015)],
                        n:10,right:south)
            } else {
                m.tube(bar,turn,ride ? 0.019 : 0.015,steering,n:12)
            }
            wrapped(&m,turn,turn+x*0.079,grip+south*0.081-up*0.025,grip,0.016,wrap,trim,style)
            if bars == "Bullhorn" || bars == "TT extensions" {
                let end = grip-south*0.049+up*0.043
                m.tube(grip,end,0.018,wrap,caps:true)
                if !cosmetics.noBrakes { m.tube(end,end-south*0.052-up*0.061,0.006,steering) }
                continue
            }
            let flare, drop, reach: Float
            switch bars {
            case "Gravel flare": (flare,drop,reach) = (0.079,0.133,0.069)
            case "Compact": (flare,drop,reach) = (0.009,0.116,0.050)
            case "Track": (flare,drop,reach) = (0,0.188,0.092)
            case "Aero": (flare,drop,reach) = (0.016,0.138,0.061)
            default: (flare,drop,reach) = (model.tyre > 0.034 ? 0.037 : 0.013,0.153,0.066)
            }
            let low = grip-up*drop+south*reach+x*flare
            wrapped(&m,grip,grip-up*0.054-south*0.018,low-south*0.11,low,0.015,wrap,trim,style)
            let endWrap = style == "Two tone" ? trim : wrap
            m.tube(low,low+south*0.086,0.016,endWrap,n:9,caps:true)
            m.tube(low+south*0.086,low+south*0.091,0.015,graphite,n:8,caps:true)
            let plug = low+south*0.091
            m.tube(plug,plug+south*0.002,0.011,kit.paintRGB,n:8,caps:true)
            m.tube(plug,plug+south*0.003,0.005,rubber,n:6,caps:true)
            m.tube(turn-x*0.011,turn+x*0.002,0.0175,graphite,n:10,caps:true)
            let brake = ride ? UInt32(0xff6a13) : (model == .wechsel || model == .retro ? silver : graphite)
            controls(&m,kit:kit,cosmetics:cosmetics,grip:grip,side:x,cover:hoodPaint,blade:levers ?? brake)
            if !cosmetics.noBrakes && (model.steel || model == .huso) {
                let port = f.head + x*0.023 - up*0.047
                curve(&m,grip,grip-south*0.089-up*0.146,port-south*0.172-up*0.080,port,0.0026,rubber)
            }
        }
    }

    private static func wrapped(_ m: inout WorldMesh,_ a: V3,_ b: V3,_ c: V3,_ d: V3,
                                _ radius: Float,_ base: UInt32,_ trim: UInt32,_ style: String?) {
        let factory = style == nil
        let style = style ?? "Smooth"
        // A parallel-transported cross-section keeps the tape continuous
        // through a drop bend and lets stripes wind around the actual bar.
        let steps = style == "Smooth" ? 14 : 24
        let sides = style == "Smooth" ? 8 : 12
        let stripe = factory ? mix(base,contrast(base),0.085) : trim
        var across = up
        var previous = [V3]()
        for i in 0...steps {
            let t = Float(i)/Float(steps), s = 1-t
            let center = a*(s*s*s)+b*(3*s*s*t)+c*(3*s*t*t)+d*(t*t*t)
            let left: V3 = (b-a)*(s*s)
            let mid: V3 = (c-b)*(2*t*s)
            let right: V3 = (d-c)*(t*t)
            let axis = normalize(left+mid+right)
            if abs(dot(axis,across)) > 0.99 { across = abs(axis.x) < 0.8 ? east : south }
            let normal = normalize(cross(axis,across))
            across = cross(normal,axis)
            var ring = [V3]()
            for j in 0..<sides {
                let angle = Float(j)*2*Float.pi/Float(sides)
                ring.append(center+radius*(across*cos(angle)+normal*sin(angle)))
            }
            if i > 0 {
                for j in 0..<sides {
                    let k = (j+1)%sides
                    let bright: Bool
                    switch style {
                    case "Chevron": bright = (i+abs(j-6)/2)%6 < 2
                    case "Spiral": bright = (i+j/2)%6 < 2
                    case "Two tone": bright = i > steps/2
                    default: bright = factory && (2*i+j)%8 < 2
                    }
                    m.quad(previous[j],previous[k],ring[k],ring[j],bright ? stripe : base,ring[j]-center)
                }
            }
            previous = ring
        }
    }

    private static func bottle(_ m: inout WorldMesh, from base: V3, direction: V3, paint: UInt32, filled: Bool) {
        let t = normalize(direction), inward = normalize(cross(east,t)) * (t.z > 0 ? -1 : 1)
        let p = base+inward*0.04
        let h = p+t*0.216
        m.tube(base,base+t*0.119,0.009,graphite)
        for side: Float in [-1,1] {
            let sideAxis = side*east
            let lip = p+inward*0.025+t*0.048
            line(&m,[base+t*0.11,p+sideAxis*0.037+t*0.132,lip+sideAxis*0.031,p+inward*0.03],0.0045,rubber)
        }
        if filled {
            m.solid(p,h,paint,[V3(0,0,0),V3(0,0.032,0.032),V3(0.03,0.035,0.035),V3(0.60,0.035,0.035),
                               V3(0.69,0.027,0.027),V3(0.73,0.033,0.033),V3(0.86,0.033,0.033)],n:12)
            if m.closeUp {
                // Colour-matched screw cap and a translucent-looking grey band.
                m.tube(p+t*0.18, p+t*0.195, 0.034, paint, n:12, caps:true)
                m.tube(p+t*0.195,h,0.012,mix(paint,graphite,0.32),n:9,caps:true)
                m.tube(p+t*0.165,p+t*0.170,0.0335,mix(paint,graphite,0.24),n:12)
                m.tube(h-t*0.005,h+t*0.0007,0.013,graphite,n:8,caps:true)
                return
            }
            m.tube(p+t*0.18,p+t*0.195,0.034,rubber,n:12,caps:true)
            m.tube(p+t*0.195,h,0.012,graphite,n:9,caps:true)
            let ink = mix(paint,contrast(paint),0.66)
            m.tube(p+t*0.018,p+t*0.022,0.0356,ink,n:12)
            m.tube(p+t*0.166,p+t*0.172,0.0335,ink,n:12)
            m.tube(h-t*0.005,h+t*0.0007,0.013,ink,n:8,caps:true)
            for side: Float in [-1,1] {
                let axis = east*side
                let start = p+axis*0.0356+t*0.085
                let across = inward*side
                for i in 0..<3 {
                    let a = start+t*Float(i)*0.011
                    let b = a+t*0.005
                    m.quad(a-across*0.011,b-across*0.011,b+t*0.011+across*0.011,
                           a+t*0.011+across*0.011,ink,axis)
                }
            }
        }
    }

    static func equipment(_ m: inout WorldMesh, _ kit: RiderKit, contact: V3) {
        let model = kit.model, f = model.fit
        let cosmetics = BikeCosmetics(kit: kit)
        let front = f.front, rear = f.rear
        let bag = kit.designValue("bag")
        let cloth = kit.designRGB("bagColor")
        let fabric = cloth ?? graphite
        let bottles = kit.designValue("bottles")
        let bottlePaint = kit.designRGB("bottleColor")
        let guards = cosmetics.mudguards ?? kit.designValue("guards")
        if bag == "Frame bag" {
            let a = model == .kubikes ? f.seat-up*0.12 : f.seat
            let b = f.head-up*(model == .kubikes ? 0.108 : 0.024)
            let c = a+(b-a)*0.46
            let p = a+(b-a)*0.08-up*0.026
            let q = a+(b-a)*0.68-up*0.026
            let low = c-up*0.126
            for sign: Float in [-1,1] {
                let x = east*sign*0.033
                m.face(p+x,q+x,low+x,fabric,x)
                let zip = x*1.04-up*0.019
                m.tube(p+zip+(q-p)*0.12,q+zip-(q-p)*0.19,0.003,silver)
            }
            m.quad(p+east*0.033,p-east*0.033,low-east*0.033,low+east*0.033,fabric,south)
            m.quad(q-east*0.033,q+east*0.033,low+east*0.033,low-east*0.033,fabric,-south)
            m.quad(p-east*0.033,p+east*0.033,q+east*0.033,q-east*0.033,fabric)
            for t: Float in [0.23,0.52] {
                let pos = a+(b-a)*t
                m.box(pos,V3(0.055,0.064,0.019),rubber)
            }
        }
        let stockBag = bag == nil && (model == .terraRace || (cloth != nil && model != .intec))
        if stockBag || bag == "Saddle roll" {
            // Wedge pack with a reflective zip and a strap looped over the rails.
            let nose = contact - up*0.095 + south*0.008
            let end = nose + up*0.021 + south*(bag == "Saddle roll" ? 0.204 : 0.151)
            let post = normalize(contact-f.seat)
            let tie = contact - post*0.087
            m.tube(tie-post*0.010,tie+post*0.010,0.020,rubber,n:10,caps:true)
            m.box((tie+nose)*0.5,V3(0.034,0.021,distance(nose,tie)+0.011),rubber)
            m.solid(nose,end,fabric,[V3(0,0.023,0.026),V3(0.19,0.038,0.034),
                                      V3(0.90,0.051,0.049),V3(1,0,0)],n:8)
            for side: Float in [-1,1] {
                let p = nose + south*0.072 + east*(side*0.045)
                let rail = contact + V3(side*0.032,-0.035,0.037)
                line(&m,[p-up*0.035,p+up*0.009,p+up*0.048-east*(side*0.021),rail],0.009,rubber)
                line(&m,[p+up*0.006,p+south*0.059+up*0.014],0.0025,silver)
            }
            let lamp = kit.designValue("lights")
            let light: UInt32 = lamp == "None" || lamp == "Front" ? silver : 0xff3858
            m.box(end+up*0.002,V3(0.058,0.013,0.009),light)
        }
        if bottles != "None" && (!model.flatBar || bottles != nil || bottlePaint != nil) {
            let tube = f.crown+up*0.029-f.crank
            let t = normalize(tube), n = normalize(cross(east,t))
            let base = f.crank+t*0.16+n*(model.steel ? 0.019 : model == .zwiftRide ? 0.067 : 0.043)
            let loaded = bottles != "Empty" && (bottles != nil || bottlePaint != nil || ![.ajcpt3,.retro,.zwiftRide].contains(model))
            let first = bottlePaint ?? (model == .terraRace ? 0xd7fa56 : graphite)
            bottle(&m,from:base,direction:t,paint:first,filled:loaded)
            if bottles == "Double" || bottles == "Empty" || (bottles == nil && model != .huso && model != .vanyon) {
                let seatTube = normalize(f.seat-f.crank)
                let offset = normalize(cross(east,seatTube)) * (model == .zwiftRide ? 0.05 : 0.023)
                let color = model == .terraRace ? UInt32(m.closeUp ? 0x72c9ca : 0x75dfc5) : rubber
                bottle(&m,from:f.crank+seatTube*0.112-offset,direction:seatTube,paint:bottlePaint ?? color,filled:loaded)
            }
        }
        let stockGuards = model == .intec || model == .stahlmaschine || model == .muellrad
        if guards == "Full" || guards == "Clip-on" || (guards == nil && stockGuards) {
            // Rack supports and rolled sheet mudguards.
            for center in [front,rear] {
                let r = f.wheelRadius + 0.018
                let short = guards == "Clip-on"
                let low: Float = center == rear ? -0.17 : (short ? -0.56 : -1.32)
                let high: Float = center == rear ? (short ? 0.72 : 1.37) : 0.27
                let width = east*((kit.designerTyre?.width ?? model.tyre)*0.61)
                var last = center + V3(0,cos(low),sin(low))*r
                for i in 1...27 {
                    let a = low + (high-low)*Float(i)/27
                    let p = center + V3(0,cos(a),sin(a))*r
                    m.quad(last-width,last+width,p+width,p-width,graphite,p-center)
                    for x in [-width,width] { m.tube(last+x,p+x,0.0024,rubber,n:4) }
                    last = p
                }
                for side: Float in [-1,1] {
                    let x = east*side
                    let axle = center+x*0.064
                    let a: Float = center == rear ? (short ? 0.61 : 1.03) : (short ? -0.53 : -1.0)
                    m.tube(axle,center + V3(0,cos(a),sin(a))*r + x*0.026,0.003,silver)
                }
            }
        }
        let panniers = bag == "Panniers" || (bag == nil && model == .intec)
        let stockRack = model == .stahlmaschine && bag == nil
        if panniers || stockRack || cosmetics.noodle {
            let deck = BikeCosmetics.rackDeck(f)
            for sign: Float in [-1,1] {
                let side = east*sign
                let x = side*0.073
                let toe = deck+x-south*0.18, tail = deck+x+south*0.173
                line(&m,[toe,rear+x,tail,toe,f.seat],0.006,graphite)
                m.tube(deck+x,deck-x,0.005,rubber)
                if panniers {
                    let bag = deck+side*0.145-up*0.311
                    m.solid(bag,bag+up*0.32,cloth ?? rubber,[V3(0,0,0),V3(0.03,0.068,0.104),V3(0.72,0.087,0.153),
                                                     V3(1,0.082,0.148),V3(1,0,0)],n:8)
                    m.box(bag+up*0.286,V3(0.171,0.064,0.312),fabric)
                    for z: Float in [-0.069,0.069] {
                        m.box(bag+up*0.247+side*0.082+south*z,V3(0.012,0.159,0.019),0x11151c)
                    }
                    m.box(bag+up*0.138+south*0.137,V3(0.091,0.021,0.012),silver)
                }
            }
            if panniers {
                m.solid(deck-east*0.207+up*0.063,deck+east*0.207+up*0.063,fabric,
                        [V3(0,0,0),V3(0.05,0.075,0.087),V3(0.95,0.075,0.087),V3(1,0,0)],n:10)
            } else if stockRack {
                let p = contact + south*0.11 - up*0.085
                m.box(p,V3(0.116,0.084,0.136),graphite)
                m.box(p+south*0.07,V3(0.093,0.016,0.01),0xe43224)
            } else {
                for z: Float in [-0.114, -0.040, 0.036, 0.103, 0.158] {
                    let rail = deck + south * z
                    m.tube(rail-east*0.074,rail+east*0.074,0.005,graphite,n:6)
                }
            }
        }
        if model == .muellrad {
            let base = front + up*0.396 - south*0.076
            m.box(base,V3(0.355,0.016,0.286),graphite)
            for sign: Float in [-1,1] {
                let x = east*sign
                m.tube(front+x*0.059,base+x*0.146,0.007,rubber)
                for i in 0...8 {
                    let t = Float(i)/4-1
                    m.tube(base+V3(sign*0.167,0,t*0.134),base+V3(sign*0.195,0.164,t*0.151),0.0027,silver)
                    m.tube(base+V3(t*0.167,0,sign*0.134),base+V3(t*0.195,0.164,sign*0.151),0.0027,silver)
                }
                let rim = base + up*0.164
                m.tube(rim+x*0.195-south*0.151,rim+x*0.195+south*0.151,0.006,silver)
                m.tube(rim-east*0.195+south*sign*0.151,rim+east*0.195+south*sign*0.151,0.006,silver)
            }
            m.ball(base+up*0.11,V3(0.166,0.124,0.131),graphite,n:9)
            m.box(base+up*0.201,V3(0.236,0.042,0.148),rubber)
        }
    }
}

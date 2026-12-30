import Foundation
import simd

/// Original, photo-referenced frames. All parts use the same metre-space
/// contact points as the rider rig and the rotating wheel and crank meshes.
enum BikeMesh {
    static let rubber: UInt32 = 0x12161f
    static let graphite: UInt32 = 0x252c39
    // Material 16 is reserved for polished hardware. Designer colors remain RGB.
    static let silver: UInt32 = 0x10b5c3c9
    static let cream: UInt32 = 0xf6f1dc

    static func append(to m: inout WorldMesh, kit: RiderKit, body: RiderBody = .standard) {
        let fit = kit.model.fit
        let contact = fit.saddle + Cyclist.saddleOffset(fit, body: body)
        m.joint = 4
        frame(&m, kit, contact: contact)
        cockpit(&m, kit)
        saddle(&m, kit, contact: contact)
        equipment(&m, kit, contact: contact)
        rewardAccessories(&m, kit: kit, contact: contact)
        cosmeticAccessories(&m, kit: kit)
        BikeRunningGear.append(to: &m, kit: kit)
        m.joint = 4
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ fraction: Float) -> UInt32 {
        var result: UInt32 = 0
        for shift in [0,8,16] {
            let from = Float((a >> shift) & 255), to = Float((b >> shift) & 255)
            result |= UInt32(from + (to-from)*min(1,max(0,fraction))) << shift
        }
        return result
    }

    static func contrast(_ color: UInt32) -> UInt32 {
        let luma = ((color >> 16) & 255) * 3 + ((color >> 8) & 255) * 6 + (color & 255)
        return luma < 1270 ? cream : rubber
    }

    static func line(_ mesh: inout WorldMesh, _ path: [V3], _ radius: Float, _ color: UInt32, n: Int = 6) {
        for (a,b) in zip(path, path.dropFirst()) where distance_squared(a,b) > 1e-10 {
            mesh.tube(a,b,radius,color,n:n)
        }
    }

    static func curve(_ mesh: inout WorldMesh, _ a: V3, _ b: V3, _ c: V3, _ d: V3,
                      _ radius: Float, _ color: UInt32, steps: Int = 9) {
        var p = a
        for i in 1...steps {
            let t = Float(i)/Float(steps), s = 1-t
            let q = a*(s*s*s) + b*(3*s*s*t) + c*(3*s*t*t) + d*(t*t*t)
            if distance_squared(p,q) > 1e-10 { mesh.tube(p,q,radius,color,n:6) }
            p = q
        }
    }

    /// Sweep the two halves of the crown into the blades. A quarter ellipse
    /// lets the legs clear wide tyres without splaying the dropout spacing.
    private static func forkShoulder(_ m: inout WorldMesh, crown: V3, finish: V3, side: Float,
                                     gap: Float, width: Float, depth: Float, paint: UInt32) -> V3 {
        let outward = east*side
        let descent = normalize(finish - (crown + outward*gap))
        let forward = normalize(cross(east,descent))
        let lateral = cross(descent,forward)*side
        let height: Float = 0.029
        let start = crown + outward*gap + descent*height
        var previous: [V3] = []
        var last = crown
        for i in 0...4 {
            let t = Float(i) * .pi / 8
            let center = crown + outward*(gap*sin(t)) + descent*(height*(1-cos(t)))
            let normal = lateral*sin(t) - descent*cos(t)
            let span = width + (0.017-width)*cos(t)
            var ring: [V3] = []
            for j in 0..<10 {
                let angle = Float(j) * .pi / 5
                ring.append(center + normal*(span*cos(angle)) + forward*(depth*sin(angle)))
            }
            if !previous.isEmpty {
                for j in ring.indices {
                    let k = (j+1) % ring.count
                    let hint = ring[j]-center + previous[k]-last
                    m.quad(previous[j],previous[k],ring[k],ring[j],paint,hint)
                }
            }
            last = center
            previous = ring
        }
        return start
    }

    private static func frame(_ m: inout WorldMesh, _ kit: RiderKit, contact: V3) {
        let model = kit.model, f = model.fit
        // Preserve the paint material independently of the visible RGB.
        // Bit 26 is reserved for lacquer in the close-range renderer.
        let lacquer: UInt32 = m.closeUp ? 0x04000000 : 0
        let paint = kit.paintRGB | lacquer
        let metal = model.steel
        let isRide = model == .zwiftRide, tiny = model == .kubikes
        let profile = kit.catalogueBike?.spec.profile
        let tubes = CatalogueTubeShape(kit.catalogueBike)
        let aero = profile.map { $0 == .aero || $0 == .timeTrial } ?? (model == .brff || isRide)
        let accent = contrast(paint)
        let customAccent = kit.designRGB("frameAccent")
        let secondary = customAccent ?? (kit.jerseyRGB == paint ? accent : kit.jerseyRGB)
        let pattern = kit.designValue("framePattern") ?? (customAccent == nil ? nil : "Split")
        let stockPaint = kit.factoryPaint == true && kit.designRGB("frameColor") == nil && pattern == nil
        let bb = f.crank
        let seat = f.seat
        let lower = f.crown + up * (isRide ? 0.008 : 0.029)
        let raceFit = m.closeUp && model == .terraRace
        let top = f.head - up * (raceFit ? 0.003 : (metal ? 0.005 : 0.020))
        let downA = tiny ? bb + up*0.07 : bb
        let downB = tiny ? f.head - up*0.072 : lower
        let width: Float = tubes?.downWidth ?? (metal ? 0.017 : (tiny ? 0.036 : isRide ? 0.039 : 0.027))
        let depth: Float = tubes?.downDepth ?? (metal ? 0.017 : (tiny ? 0.048 : isRide ? 0.065 : aero ? 0.045 : 0.034))
        let seatWidth: Float = metal ? 0.015 : (isRide ? 0.031 : 0.021)
        let seatDepth = tubes?.seatDepth ?? (aero ? 0.045 : seatWidth)
        let post = kit.designRGB("postColor") ?? (model == .retro ? silver : graphite)
        let postShape = kit.designValue("seatpost")
        let postDepth: Float = (postShape == "Aero" || (postShape == nil && aero)) ? 0.036 : 0.014
        let blackFork: Bool = [.wechsel, .backroadAL, .vanyon, .lavender, .kubikes, .muellrad, .huso].contains(model)
        let topPaint: UInt32 = model == .muellrad && stockPaint ? 0x99795b : paint
        let forkShape = kit.designValue("fork")
        let fork = kit.designRGB("forkColor") ?? (blackFork ? graphite : (model == .retro ? silver : paint))

        // Seat tube and exposed post. Both follow the saddle rails, including
        // the upright position and rectangular telescoping post on the trainer.
        m.solid(bb,seat,paint,[V3(-0.02,seatWidth*1.1,seatDepth), V3(0.7,seatWidth,seatDepth),
                              V3(1.034,seatWidth,seatDepth*0.88)],n:12)
        let head = contact - normalize(contact-seat)*0.041
        m.solid(seat,head,post,[V3(0,0.014,postDepth),V3(0.93,0.014,postDepth),
                                V3(1,0.017,0.019)],n:isRide ? 6 : 12)
        if postShape == "Dropper" || postShape == "Suspension" {
            m.solid(seat,head,post,[V3(0,0.019,0.019),V3(0.59,0.019,0.019)],n:12)
            m.solid(seat,head,silver,[V3(0.56,0.0196,0.0196),V3(0.62,0.0196,0.0196)],n:12)
            m.solid(seat,head,graphite,[V3(0.62,0.015,0.015),V3(0.91,0.015,0.015)],n:12)
            if postShape == "Suspension" {
                for i in 0..<5 {
                    let t = 0.63+Float(i)*0.051
                    m.solid(seat,head,post,[V3(t,0.015,0.015),V3(t+0.02,0.022,0.022),
                                                  V3(t+0.048,0.015,0.015)],n:10)
                }
            }
        } else if length(head - seat) > 0.105 {
            for side: Float in [-1,1] {
                let edge = east * side
                let axis = normalize(head-seat)
                let along = cross(east,axis)
                for i in 0..<6 {
                    let p = seat + axis*(0.036+Float(i)*0.009)
                    let end: Float = i.isMultiple(of:3) ? 0.76 : 0.40
                    let a = p + edge*0.0145
                    let b = p + edge*(0.0145*cos(end)) + along*(postDepth*sin(end))
                    m.quad(a,a+axis*0.002,b+axis*0.002,b,mix(post,contrast(post),0.38),edge)
                }
            }
        }
        m.solid(bb,seat,rubber,[V3(1.001,seatWidth+0.002,seatDepth+0.002),
                                V3(1.036,seatWidth+0.002,seatDepth+0.002),
                                V3(1.041,0.014,postDepth)],n:12)
        if !isRide {
            let tangent = normalize(cross(east,seat-bb))
            let binder = seat + (seat-bb)*0.019 + tangent*(seatDepth+0.003)
            m.tube(binder-east*0.012,binder+east*0.012,0.007,rubber,n:10,caps:true)
            m.tube(binder-east*0.013,binder+east*0.013,0.0045,silver,n:6,caps:true)
        }
        m.tube(bb-east*0.043,bb+east*0.043,metal ? 0.030 : 0.038,paint,n:18,caps:true)
        if tiny {
            // Deep step-through bridge and raised headset on the compact build.
            line(&m,[bb,downA,downB],0.035,paint,n:10)
            m.tube(f.crown,f.head,0.038,paint,n:12,caps:true)
            m.tube(bb+up*0.06, seat-up*0.10,0.029,paint)
        } else {
            let w: Float = metal ? 0.014 : (isRide ? 0.031 : 0.021)
            let h: Float = raceFit ? 0.011 : (tubes?.topDepth ?? (metal ? 0.014 : (isRide ? 0.027 : 0.016)))
            m.solid(seat,top,topPaint,[V3(0,w,h),V3(0.34,w*0.9,h*0.89),
                                    V3(0.86,w,h*1.12),V3(1,w*1.22,h*(aero ? 1.8 : 1.25))],n:12)
            m.solid(f.crown,f.head,topPaint,[V3(-0.01,metal ? 0.021 : 0.029,metal ? 0.022 : 0.037),
                                          V3(0.62,metal ? 0.019 : 0.026,aero ? 0.040 : 0.026),
                                          V3(1.05,metal ? 0.021 : 0.028,aero ? 0.037 : 0.028)],n:12)
            if metal {
                for joint in [seat,top,lower] { m.ball(joint, V3(0.019,0.019,0.019),topPaint,n:10) }
            }
        }

        let delta = downB-downA
        let gradient = model == .terraRace && stockPaint
        let bars = gradient ? 16 : (pattern == nil || pattern == "Solid" ? 1 : 32)
        func downPaint(_ i: Int) -> UInt32 {
            let u = Float(i)/Float(bars)
            if gradient { return mix(0x542597,0xff51a7,sin(u*3.1)) }
            switch pattern {
            case "Split": return i < 13 ? secondary : paint
            case "Fade": return mix(paint,secondary,u)
            case "Stripes": return (i/3)%2 == 0 ? secondary : paint
            case "Dash": return [4,5,7,21,22,28].contains(i) ? secondary : paint
            case "Rings": return i%7 == 2 ? secondary : paint
            default: return paint
            }
        }
        for i in 0..<bars {
            let u = Float(i)/Float(bars), v = Float(i+1)/Float(bars)
            let color = downPaint(i)
            m.solid(downA,downB,color,[V3(u,width,depth),V3(v,width,depth)],n:12)
        }
        if !metal {
            m.solid(downA,downB,paint,[V3(0,width*1.16,depth*1.1),V3(0.12,width,depth)],n:12)
            m.solid(downA,downB,paint,[V3(0.87,width*0.99,depth),V3(1,width*1.07,depth*1.18)],n:12)
        }
        // Large type is formed with original simple block lettering on both faces.
        let word = kit.catalogueBike?.name ?? model.wordmark
        let lettering = gradient ? UInt32(0x452064) :
            (stockPaint && (model == .vanyon || model == .stahlmaschine) ? UInt32(0x596275) : accent)
        let labelSize = min(0.058,depth*1.35)
        let center = downA + delta * (model == .backroadAL ? 0.37 : 0.52)
        let badge = kit.designValue("frameLogo") ?? (kit.designRGB("logoColor") == nil ? nil : KitDecal.openballern)
        let text = kit.designValue("frameName")
        let style = kit.designValue("decalStyle")
        if badge != nil || text != nil || style != nil || kit.designRGB("decalColor") != nil || pattern != nil {
            if style != "Blank" {
                let name = text ?? word
                let size: Float = style == "Compact" ? labelSize*0.63 : labelSize
                let color = kit.designRGB("decalColor") ?? contrast(downPaint(bars/2))
                decalOnTube(&m,.text(name),downA+delta*(badge == nil ? 0.5 : 0.455),delta,
                            width:width,depth:depth,size:size,span:length(delta)*(badge == nil ? 0.71 : 0.53),
                            color:color,slant:style == "Italic" ? 0.23 : 0)
            }
            if let badge {
                let logo = KitDecal.logo(badge)
                let shade = kit.designRGB("logoColor") ?? contrast(downPaint(Int(Float(bars)*0.8)))
                decalOnTube(&m,logo,downA+delta*0.80,delta,width:width,depth:depth,
                            size:depth*1.50,span:0.077,color:shade)
                let head = normalize(f.head-f.crown)
                let front = normalize(cross(head,east))
                let badgeCenter = f.crown+(f.head-f.crown)*0.64
                let distance: Float = tiny ? 0.039 : (metal ? 0.020 : (aero ? 0.042 : 0.029))
                let badgeSize: Float = metal ? 0.026 : 0.041
                logo.draw(&m,color:shade,maxWidth:badgeSize,maxHeight:badgeSize,normal:front) { x,y in
                    badgeCenter+front*distance-east*x+head*y
                }
            }
        } else {
            let usableSpan = length(delta) * (model == .backroadAL ? 0.52 : 0.70)
            let stockSize = min(labelSize,usableSpan*7/Float(word.count*6))
            letteringOnTube(&m,word,center,delta,width+0.001,stockSize,lettering)
        }
        if kit.measuredBuild == nil, kit.designValue("topTubeName") != nil || kit.designRGB("topTubeColor") != nil {
            let label = kit.designValue("topTubeName") ?? model.name
            let direction = tiny ? seat-bb : top-seat
            let origin = tiny ? bb+direction*0.66 : seat+direction*0.38
            let w: Float = tiny ? seatWidth : (metal ? 0.014 : (isRide ? 0.031 : 0.021))
            let h = tiny ? seatDepth : (tubes?.topDepth ?? (metal ? 0.014 : (isRide ? 0.027 : 0.016)))
            decalOnTube(&m,.text(label),origin,direction,width:w,depth:h,size:h*1.29,
                        span:length(direction)*0.56,color:kit.designRGB("topTubeColor") ?? contrast(topPaint))
        }
        if !tiny && !isRide {
            // Threaded mounts, with extra bosses on the alloy Backroad.
            let surface = normalize(cross(east,delta))
            for u: Float in [0.26,0.38,0.50] {
                let p = downA+delta*u+surface*depth
                m.tube(p,p+surface*0.005,0.0045,graphite,n:6,caps:true)
            }
        }

        let tyreHalf = (kit.designerTyre?.width ?? model.tyre)*0.5
        for side: Float in [-1,1] {
            let forkEnd = f.front + east*(side * 0.053)
            let rearEnd = f.rear + east*(side * 0.066)
            let fw, fd: Float
            switch forkShape {
            case "Aero blade":
                (fw,fd) = (profile == .timeTrial ? 0.021 : 0.017, tubes?.forkDepth ?? 0.048)
            case "Tapered": (fw,fd) = (0.019,0.029)
            case "Curved steel": (fw,fd) = (0.012,0.014)
            case "Suspension": (fw,fd) = (0.016,0.016)
            default:
                fw = isRide ? 0.025 : (metal ? 0.012 : 0.016)
                fd = tubes?.forkDepth ?? (aero ? 0.035 : (metal ? 0.016 : 0.025))
            }
            let bend = V3(0,0.062,0.042)
            let curved = forkShape == "Curved steel" || (forkShape == nil && (model == .retro || model == .intec))
            let finish = curved ? forkEnd+bend : forkEnd
            let gap = max(0.034,tyreHalf+fw*1.08+0.005)
            let start = forkShoulder(&m,crown:f.crown,finish:finish,side:side,
                                     gap:gap,width:fw,depth:fd,paint:fork)
            m.solid(start,finish,fork,[V3(0,fw,fd),V3(0.09,fw*1.08,fd),
                V3(0.35,fw*0.92,fd*0.94), V3(1,fw*0.73,fd*0.58)],n:10)
            if kit.catalogueBike == .cycling1991, forkShape == "Aero blade", kit.design?["framePattern"] == nil {
                // Follow the taper between the final two fork stations.
                let axis = normalize(finish-start)
                let along = normalize(cross(east,axis))
                let outward = cross(axis,along)*side
                Cycling1991.flame(&m, silver: 0xe7eaf0, normal: outward) { x,y in
                    let t = y*0.01, angle = x*0.020
                    let center = start + (finish-start)*(0.35 + t*0.65)
                    let width = fw*(0.92-0.19*t), depth = fd*(0.94-0.36*t)
                    return center + outward*(cos(angle)*width+0.001) + along*(sin(angle)*depth)
                }
            }
            if finish != forkEnd {
                curve(&m,finish,finish-up*0.04,forkEnd+south*0.033,forkEnd,0.009,fork)
            }
            if forkShape == "Suspension" {
                m.solid(start,finish,silver,[V3(0.16,0.018,0.018),V3(0.48,0.018,0.018)],n:12)
                m.solid(start,finish,fork,[V3(0.46,0.023,0.023),V3(1,0.019,0.019)],n:12)
                m.solid(start,finish,rubber,[V3(0.43,0.024,0.024),V3(0.49,0.024,0.024)],n:12)
            }
            if pattern != nil && pattern != "Solid" {
                for t: Float in [0.23,0.31] {
                    let scale: Float = forkShape == "Suspension" ? 1.24 : 1.08
                    m.solid(start,finish,secondary,[V3(t,fw*scale,fd*scale),V3(t+0.045,fw*scale,fd*scale)],n:10)
                }
            } else if stockPaint && (model == .retro || model == .ajcpt3 || model == .zwiftRide) {
                let band: UInt32 = model == .ajcpt3 ? 0x2d65a2 : model == .zwiftRide ? 0x171f2d : silver
                m.solid(start,finish,band,[V3(0.13,fw*1.08,fd*1.05),V3(0.22,fw*1.04,fd*1.02)],n:10)
            }
            let drop: Float = raceFit ? 0.125 : tubes?.stayDrop ?? (tiny ? 0.185 : (metal ? 0.012 : isRide ? 0.107 : 0.079))
            let stayTop = seat - normalize(seat-bb)*drop + east*side*(seatWidth*0.68)
            let stayWidth: Float = raceFit ? 0.008 : (metal ? 0.008 : (tiny ? 0.017 : 0.011))
            // The stays flare near the seat cluster, well before they cross
            // the tyre. Keep the chain-side heel clear at the rear axle.
            var shoulder = stayTop + (rearEnd-stayTop)*0.16
            shoulder.x = side*max(0.035,tyreHalf+stayWidth+0.005)
            m.solid(stayTop,shoulder,paint,[V3(0,stayWidth,stayWidth*1.35),
                    V3(1.055,stayWidth,stayWidth*1.18)],n:8)
            m.solid(shoulder,rearEnd,paint,[V3(-0.01,stayWidth,stayWidth*1.18),
                    V3(0.34,stayWidth*0.87,stayWidth),V3(1,stayWidth,stayWidth*1.22)],n:8)
            let stayColor = pattern == "Split" ? secondary : (model == .retro && stockPaint ? silver : paint)
            // Flatten the drive-side yoke where it passes between the
            // small chainring and rear tyre, then flare towards the axle.
            let drive = side > 0 && !tiny && !isRide
            let stayRoot = bb + east*(side*(drive ? 0.021 : 0.027))
            let waist = drive ? Float(0.0075) : stayWidth*1.16
            m.solid(stayRoot,rearEnd,stayColor,[V3(0,stayWidth*1.3,stayWidth*1.95),
                V3(0.16,waist,stayWidth*1.74),V3(0.24,waist,stayWidth*1.52),
                V3(0.33,stayWidth,stayWidth*1.35),V3(1,stayWidth,stayWidth*1.08)],n:8)
            if side > 0 && model.tyre > 0.035 && !model.singleSpeed {
                // Raised, ribbed chainstay protector on the gravel frames.
                m.solid(stayRoot,rearEnd,graphite,[V3(0.31,stayWidth,stayWidth*1.3),
                    V3(0.34,stayWidth*1.18,stayWidth*1.62),V3(0.82,stayWidth*1.13,stayWidth*1.36),
                    V3(0.85,stayWidth*1.02,stayWidth*1.16)],n:8)
                for i in 0..<6 {
                    let t = 0.38 + Float(i)*0.068
                    let p = stayRoot+(rearEnd-stayRoot)*t + up*(stayWidth*(1.60-0.31*t))
                    m.tube(p-east*0.008,p+east*0.008,0.0036,rubber,n:5,caps:true)
                }
            }
            for p in [rearEnd,forkEnd] {
                m.tube(p-east*0.008,p+east*0.008,0.015,paint,n:12,caps:true)
                m.tube(p-east*0.011,p+east*0.011,0.008,graphite,n:10,caps:true)
            }
            if model == .backroadAL {
                for u: Float in [0.29,0.45,0.61] {
                    let p = start + (finish-start)*u + east*(side*fw)
                    m.ball(p,V3(repeating:0.004),silver,n:6)
                }
            }
        }
        // Crown, headset compression rings and paint details.
        let steer = normalize(f.head-f.crown)
        let race: Float = metal ? 0.023 : 0.031
        m.solid(f.crown,f.crown+steer*0.016,metal ? silver : graphite,[
            V3(0,race,race),V3(0.62,race+0.001,race+0.001),V3(1,race-0.002,race-0.002)
        ],n:16)
        m.solid(f.head,f.head+steer*0.022,rubber,[
            V3(0,race,race),V3(0.45,race,race),V3(0.86,0.020,0.020),V3(1,0.020,0.020)
        ],n:16)
        if isRide {
            for side: Float in [-1,1] {
                let knob = bb+V3(side*0.044,0.016,0.13)
                m.tube(knob,knob+east*(side*0.021),0.025,0xff6911,n:12,caps:true)
            }
        }
        if model == .retro && stockPaint {
            for i in 0..<3 {
                let p = seat + (top-seat)*(0.29 + Float(i)*0.064)
                m.tube(p,p+normalize(top-seat)*0.016,0.0145,[0xe45263,0xeed465,0x71d2ef][i],n:10)
            }
        }
        if kit.bike != .road {
            let color = kit.jerseyRGB == paint ? accent : kit.jerseyRGB
            let band: (Float,Float,Int)
            switch kit.bike {
            case .classic: band = (0.76,0.025,2)
            case .aero: band = (0.03,0.22,1)
            case .blade: band = (0.66,0.035,3)
            case .chrono: band = (0.27,0.055,5)
            default: band = (0,0,0)
            }
            for i in 0..<band.2 {
                let fraction = band.0 + Float(i)*band.1*1.37
                m.solid(bb,seat,i%2 == 0 ? color : accent,
                        [V3(fraction,seatWidth+0.001,seatDepth+0.002),
                         V3(fraction+band.1,seatWidth+0.001,seatDepth+0.002)],n:12)
            }
        }
    }
}

extension BikeMesh {
    /// Conform the decal to the tube section. Reverse the longitudinal
    /// direction on the left face so neither side reads backwards.
    private static func decalOnTube(_ m: inout WorldMesh,_ decal: KitDecal,_ center: V3,_ delta: V3,
                                    width: Float,depth: Float,size: Float,span: Float,
                                    color: UInt32,slant: Float = 0) {
        let v = normalize(delta), across = normalize(cross(east,v))
        for sign: Float in [-1,1] {
            let normal = east*sign
            decal.draw(&m,color:color,maxWidth:span,maxHeight:size,normal:normal) { x,y in
                let offset = width*sqrt(max(0,1-y*y/(depth*depth)))+0.0011
                return center + v*(sign*(x+slant*y)) + across*y + normal*offset
            }
        }
    }

    /// Thin, slanted block lettering, laid along the down tube in mesh space.
    /// The two sides are oriented separately so both read left to right.
    private static let type: [Character: [Int]] = [
        "A":[14,17,17,31,17,17,17], "B":[30,17,17,30,17,17,30],
        "C":[15,16,16,16,16,16,15], "D":[30,17,17,17,17,17,30],
        "E":[31,16,16,30,16,16,31], "F":[31,16,16,30,16,16,16],
        "G":[15,16,16,19,17,17,15], "H":[17,17,17,31,17,17,17],
        "I":[31,4,4,4,4,4,31], "K":[17,18,20,24,20,18,17],
        "L":[16,16,16,16,16,16,31], "M":[17,27,21,21,17,17,17],
        "N":[17,25,25,21,19,19,17], "O":[14,17,17,17,17,17,14],
        "P":[30,17,17,30,16,16,16], "R":[30,17,17,30,20,18,17],
        "S":[15,16,16,14,1,1,30], "T":[31,4,4,4,4,4,4],
        "U":[17,17,17,17,17,17,14], "V":[17,17,17,17,10,10,4],
        "W":[17,17,17,21,21,27,17], "Y":[17,17,10,4,4,4,4]
    ]
    private static func letteringOnTube(_ m: inout WorldMesh, _ text: String, _ center: V3,
                                        _ delta: V3, _ offset: Float, _ size: Float, _ paint: UInt32) {
        let v = normalize(delta), y = normalize(cross(east,v))*size/7
        for sign: Float in [-1,1] {
            let x = v*sign*(size/7)
            let start = center + east*sign*offset - x*(Float(text.count)*3)
            for (i,c) in text.enumerated() {
                guard let glyph = type[c] else { continue }
                for (j,bits) in glyph.enumerated() {
                    let origin = start + x*(Float(i*6)+Float(3-j)*0.16) + y*Float(3-j)
                    for k in 0..<5 where bits & (1 << (4-k)) != 0 {
                        let p = origin+x*Float(k), a = x*1.18, b = y*1.08+x*0.16
                        m.quad(p,p+a,p+a+b,p+b,paint,east*sign)
                    }
                }
            }
        }
    }
}

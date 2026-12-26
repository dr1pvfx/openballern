import simd
import Foundation

/// Joint slots 0...3 belong to the scenery. The bike uses 4, 6, 7 and 8.
/// Every position is resolved in bike coordinates, then transformed into the
/// world. A lean moves the frame, both hands and both cleats together.
enum Cyclist {
    // The humeral head sits below the crest of the shoulder. The sleeve
    // covers the joint and rises toward the base of the neck.
    static let shoulderHeight: Float = 0.498
    static let shoulderWidth: Float = 0.169
    static let ankle = V3(0,0.101,0.094)
    static let upperArm: Float = 0.282
    static let forearm: Float = 0.272

    static func wrist(_ side: Float) -> V3 { V3(side*0.009,0.043,0.063) }

    /// Dimensions shared by the skeleton and the tailored mesh. Long bones
    /// vary with stature. Joint spacing changes less than soft-tissue volume.
    struct Proportions {
        let torso, arm, shoulder, hip: Float
        // Map the jersey pattern and the neck to the same anatomical span.
        var jerseyScale: Float { 0.94*torso }
        init(_ body: RiderBody) {
            let size = body.stature - 1
            torso = 1 + size * 0.80
            arm = 1 + size * 0.83
            shoulder = shoulderWidth * (1 + size * 0.56 + body.muscle * 0.045 + body.mass * 0.032)
            hip = 0.086 + size * 0.029 + body.mass * 0.007 + body.softness * 0.004
        }
    }

    /// Move the rider and seat together along the seat tube. Preserve room
    /// for the clamp on frames with a particularly high seat cluster.
    static func saddleOffset(_ fit: BikeFit, body: RiderBody) -> V3 {
        let axis = fit.saddle - fit.seat
        let rise = max(0.06 - axis.y, (body.stature - 1) * 0.68)
        return axis * (rise / axis.y)
    }

    /// The shorter-crank bikes keep the same slight bend at bottom dead centre.
    static func legLengths(_ fit: BikeFit, body: RiderBody = .standard) -> (thigh: Float, shin: Float) {
        let bottom = fit.crank - up*fit.crankLength + ankle
        let span = distance(bottom,fit.hip + saddleOffset(fit, body: body))*1.041
        return (span*0.507,span*0.493)
    }

    /// Fit a relaxed elbow to the bar by solving the hip-shoulder-wrist
    /// triangle in the sagittal plane. Keeping a little flex in reserve lets
    /// the shoulders yaw and sway without pulling a hand away from a hood.
    private static func backAngle(hips: V3, grip: V3, size: Proportions, load: Float) -> Float {
        let target = grip + wrist(1) - hips
        let reach = simd_length(SIMD2(target.y,target.z))
        let spine = shoulderHeight * size.torso
        // A relaxed reach leaves roughly 33° flexion at idle. Under
        // load the forearms drop and the chest moves closer to the bars.
        let span = (upperArm + forearm) * size.arm * (0.959 - 0.058 * load)
        // Average the squared lateral reach of the two arms as the hips sway.
        let dx = grip.x + wrist(1).x - size.shoulder
        let cosine = (spine*spine + reach*reach + dx*dx + hips.x*hips.x - span*span) / (2*spine*reach)
        return atan2(target.y,-target.z) + acos(min(1,max(-1,cosine)))
    }

    private struct Hinge {
        let proximal, distal, middle: simd_float4x4

        /// Two-bone inverse kinematics. Both meshes use the same
        /// bisector for the rounded surface across the elbow or knee.
        init(start: V3, end: V3, a: Float, b: Float, direction: V3) {
            let axis = normalize(end-start)
            let pole = normalize(direction - axis*dot(axis,direction))
            let length = distance(start,end)
            let along = (a*a - b*b + length*length) / (2*length)
            let flex = sqrt(max(0.0001,a*a-along*along))
            let hinge = start + axis*along + pole*flex
            func bone(_ origin: V3, _ y: V3) -> simd_float4x4 {
                let z = normalize(cross(east,y))
                return pose(origin,x:normalize(cross(y,z)),y:y,z:z)
            }
            let top = hinge-start, lower = end-hinge
            proximal = bone(start,top/a)
            distal = bone(hinge,lower/b)
            middle = bone(hinge,normalize(normalize(top)+normalize(lower)))
        }
    }

    /// One crank revolution, with positive forward travel on the downstroke.
    /// Use the same cycle half a turn later for the other foot.
    private struct Stroke {
        let forward, height, drive, turnover: Float

        init(phase: Float, activity: Float, load: Float) {
            forward = sin(phase)
            height = cos(phase)
            turnover = min(1,max(0,activity))
            drive = turnover * (0.55 + 0.45*load)
        }

        func shoePitch(_ side: Float) -> Float {
            // The heel settles under load, then rises through the back of
            // the stroke. A second harmonic rounds off the push over the top.
            let sweep = side*(0.154*forward - 0.061*height)
            let followThrough = 0.033*(height*height-forward*forward)
            return -0.149 + sweep + followThrough + 0.012*drive*side*forward
        }

        func kneePole(_ side: Float, mass: Float) -> V3 {
            // The thigh clears the torso on recovery and tracks back
            // toward the pedal line as the leg extends.
            let lift = max(0,side*(0.93*height-0.37*forward))
            let clearance = 0.016 + 0.024*mass + (0.026 + 0.016*drive)*lift*lift
            return V3(side*clearance,0,-1)
        }
    }

    static func skeleton(_ world: simd_float4x4, phase: Float, roll: Float,
                         activity: Float, model: ClubBike = .terraRace, crankLength: Float? = nil,
                         effort: Float = 0.5, body: RiderBody = .standard,
                         time: Float = 0, gaze: Float = 0, ashTap: AshTap? = nil,
                         roadside: RoadsideGesture = RoadsideGesture(nil)) -> [simd_float4x4] {
        let fit = model.fit
        let size = Proportions(body)
        // The pedal orbit follows the crank. The same rider keeps their leg lengths.
        let radius = crankLength ?? fit.crankLength
        let legs = legLengths(fit, body: body)
        let load = min(1.6,max(0,effort))
        let stroke = Stroke(phase:phase,activity:activity,load:load)
        let push = stroke.forward - 0.16*stroke.height
        let sway = push * stroke.drive * 0.039
        let bob = cos(phase*2-0.38)*stroke.turnover
        let bike = world * spin(sway*0.46,south)
        // The pelvis rocks onto the descending leg. Both femurs originate
        // in that moving frame while the shoulders counter-rotate above it.
        let shift = V3(-0.004*push*stroke.drive,0.0024*bob,0.002*stroke.drive*stroke.forward*stroke.height)
        let hips = fit.hip + saddleOffset(fit, body: body) + shift
        let pelvis = pose(hips) * spin(-0.48*sway,south) * spin(-0.66*sway,up)
        // The chest rises independently of the pedal stroke. Solve the arms
        // against the changed spine so the palms stay planted on the hoods.
        let breath = sin(time*2.15) * (0.005 + 0.003*load)
        let lean = backAngle(hips: hips, grip: fit.grip, size: size, load: load) + 0.006*bob + breath
        let shoulders = pose(hips) * spin(-sway,south) * spin(0.56*sway,up)
        let spine = shoulders * spin(lean - .pi/2,east)
        let headCenter = spine.point(V3(0,0.61*size.jerseyScale+0.118,0.031))
        let nod = -0.116 - load*0.036 - bob*0.012
        let head = pose(headCenter) * spin(gaze-sway*0.44,up) * spin(nod-breath*0.4,east)
        let gesture = ashTap?.motion(time: roadside.push > 0 ? 0 : time, head: head, grip: fit.grip)
        let wheel = spin(-roll,east)
        let spider = pose(fit.crank) * spin(-phase,east)
        var joints = Array(repeating: matrix_identity_float4x4, count: 23)
        joints[0] = bike
        joints[1] = bike * spine
        joints[2] = bike * pose(fit.rear) * wheel
        joints[3] = bike * pose(fit.front) * wheel
        joints[4] = bike * spider
        joints[11] = bike * head
        joints[22] = bike * pelvis

        for i in 0...1 {
            let side: Float = i == 0 ? 1 : -1
            let pedal = spider.point(V3(fit.pedalOffset*side,radius*side,0))
            let pitch = stroke.shoePitch(side)
            var shoe = pose(pedal) * spin(pitch,east)
            let hip = pelvis.point(east*(side*size.hip))
            if i == 0 && roadside.kick > 0 {
                shoe = roadside.shoe(from:shoe,hip:hip,length:legs.thigh+legs.shin)
            }
            let leg = Hinge(start: hip, end: shoe.point(ankle), a: legs.thigh, b: legs.shin,
                            direction: stroke.kneePole(side,mass:body.mass))
            joints[5+i*3] = bike * leg.proximal
            joints[6+i*3] = bike * leg.distal
            joints[7+i*3] = bike * shoe
            joints[18+i] = bike * leg.middle

            let shoulder = spine.point(V3(size.shoulder*side,shoulderHeight*size.torso,0))
            let grip = fit.grip * V3(side,1,1)
            var hand = i == 0 ? gesture?.hand ?? pose(grip) : pose(grip)
            if i == 0 && roadside.push > 0 {
                hand = roadside.hand(grip:grip,shoulder:shoulder,length:(upperArm+forearm)*size.arm)
            }
            // The elbow on the loaded side yields slightly while the
            // opposite arm braces against the fixed hood.
            let flare = 0.135 + 0.056*load + side*0.043*push*stroke.drive
            let arm = Hinge(start: shoulder, end: hand.point(wrist(side)),
                            a: upperArm*size.arm, b: forearm*size.arm,
                            direction: V3(side*flare,-0.5,1))
            joints[12+i*3] = bike * arm.proximal
            joints[13+i*3] = bike * arm.distal
            joints[14+i*3] = bike * hand
            joints[20+i] = bike * arm.middle
        }
        joints += BikeRunningGear.driveJoints(model, phase: phase, bike: bike)
        if let gesture {
            // Enclosed drivetrains omit their nine links. Keep the two
            // accessory indices stable across all frames.
            while joints.count < RiderCigarette.stickJoint - 4 { joints.append(bike) }
            joints.append(bike * gesture.cigarette)
            joints.append(bike * gesture.ash)
        }
        return joints
    }

    static func mesh(kit: RiderKit = RiderKit(), body: RiderBody = .standard) -> WorldMesh {
        var m = WorldMesh()
        BikeMesh.append(to: &m, kit: kit, body: body)
        RiderMesh(kit: kit, body: body).append(to: &m)
        return m
    }
}

extension simd_float4x4 {
    func point(_ position: V3) -> V3 {
        let p = self * SIMD4<Float>(position,1)
        return V3(p.x,p.y,p.z)
    }
}

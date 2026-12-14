import simd
import Foundation

/// Joint slots 0...3 belong to the scenery. The bike uses 4, 6, 7 and 8.
/// Every position is resolved in bike coordinates, then transformed into the
/// world. A lean moves the frame, both hands and both cleats together.
enum Cyclist {
    // The humeral head sits below the crest of the shoulder. The sleeve
    // covers the joint and rises toward the base of the neck.
    static let shoulderHeight: Float = 0.538
    static let shoulderWidth: Float = 0.169
    static let ankle = V3(0,0.101,0.094)
    static let upperArm: Float = 0.307
    static let forearm: Float = 0.272

    static func wrist(_ side: Float) -> V3 { V3(side*0.009,0.043,0.063) }

    /// Dimensions shared by the skeleton and the tailored mesh. Long bones
    /// vary with stature. Joint spacing changes less than soft-tissue volume.
    struct Proportions {
        let torso, arm, shoulder, hip: Float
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
        let dx = target.x - size.shoulder
        let cosine = (spine*spine + reach*reach + dx*dx - span*span) / (2*spine*reach)
        return atan2(target.y,-target.z) + acos(min(1,max(-1,cosine)))
    }

    private struct Hinge {
        let proximal, distal, middle: simd_float4x4

        /// Two-bone inverse kinematics. Both meshes share a single ring at the
        /// bisector so the inside of a bent elbow or knee stays closed.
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

    static func skeleton(_ world: simd_float4x4, phase: Float, roll: Float,
                         activity: Float, model: ClubBike = .terraRace,
                         effort: Float = 0.5, body: RiderBody = .standard,
                         time: Float = 0, gaze: Float = 0, ashTap: AshTap? = nil,
                         roadside: RoadsideGesture = RoadsideGesture(nil)) -> [simd_float4x4] {
        let fit = model.fit
        let size = Proportions(body)
        let legs = legLengths(fit, body: body)
        let spinRate = min(1.25,max(0,activity))
        let load = min(1.6,max(0,effort))
        let sway = sin(phase-0.18)*spinRate*(0.014+0.026*load)
        let bob = cos(phase*2-0.38)*spinRate
        let bike = world * spin(sway*0.46,south)
        let hips = fit.hip + saddleOffset(fit, body: body) + V3(-0.003*spinRate*sin(phase),0.002*bob,0)
        // The chest rises independently of the pedal stroke. Solve the arms
        // against the changed spine so the palms stay planted on the hoods.
        let breath = sin(time*2.15) * (0.005 + 0.003*load)
        let lean = backAngle(hips: hips, grip: fit.grip, size: size, load: load) + 0.006*bob + breath
        let shoulders = pose(hips) * spin(-sway,south) * spin(0.39*sway,up)
        let spine = shoulders * spin(lean - .pi/2,east)
        let headCenter = spine.point(V3(0,0.61*size.torso+0.118,0.031))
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
        joints[22] = bike * pose(hips) * spin(-0.28*sway,south)

        for i in 0...1 {
            let side: Float = i == 0 ? 1 : -1
            let pedal = spider.point(V3(fit.pedalOffset*side,fit.crankLength*side,0))
            // Heel lift follows the upstroke. The cleat remains at the pedal axis.
            let pitch = -0.107-side*(0.115*cos(phase)-0.073*sin(phase))
            var shoe = pose(pedal) * spin(pitch,east)
            let hip = hips + east*(side*size.hip)
            if i == 0 && roadside.kick > 0 {
                shoe = roadside.shoe(from:shoe,hip:hip,length:legs.thigh+legs.shin)
            }
            let leg = Hinge(start: hip, end: shoe.point(ankle), a: legs.thigh, b: legs.shin,
                            direction: V3(side*(0.021+0.022*body.mass),0,-1))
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
            let arm = Hinge(start: shoulder, end: hand.point(wrist(side)),
                            a: upperArm*size.arm, b: forearm*size.arm,
                            direction: V3(side*(0.135+0.056*load),-0.5,1))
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

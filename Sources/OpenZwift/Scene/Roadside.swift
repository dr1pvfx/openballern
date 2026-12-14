import Foundation
import simd

extension ParkedTraffic.Kind {
    func mesh() -> WorldMesh {
        if case .car(let car) = self { return car.mesh(parked:true) }
        var m = WorldMesh()
        m.joint = 4
        let rubber: UInt32 = 0x18202d, alloy: UInt32 = 0xb9c9d2, lime: UInt32 = 0xaaff26
        for z: Float in [-0.46,0.46] {
            let hub = V3(0,0.128,z)
            m.tube(hub-east*0.035,hub+east*0.035,0.125,rubber,n:20,caps:true)
            m.tube(hub-east*0.036,hub+east*0.036,0.086,alloy,n:16,caps:true)
            m.tube(hub-east*0.038,hub+east*0.038,0.064,rubber,n:16,caps:true)
            for side: Float in [-1,1] {
                let axle = hub+east*side*0.047
                let mount = z < 0 ? V3(0,0.32,-0.43) : V3(0,0.15,0.31)
                m.tube(axle,mount+east*side*0.047,0.022,lime)
                m.tube(axle-east*0.03,axle+east*0.03,0.023,alloy,caps:true)
            }
        }
        m.box(V3(0,0.134,0.025),V3(0.165,0.078,0.68),rubber)
        m.box(V3(0,0.175,0.025),V3(0.174,0.019,0.68),lime)
        m.box(V3(0,0.188,0.025),V3(0.136,0.009,0.63),rubber)
        m.tube(V3(0,0.155,-0.25),V3(0,0.315,-0.43),0.05,rubber)
        m.tube(V3(0,0.32,-0.43),V3(0,1.22,-0.306),0.041,lime,n:10)
        m.tube(V3(0,0.32,-0.43),V3(0,0.47,-0.41),0.051,rubber)
        m.tube(V3(-0.3,1.21,-0.31),V3(0.3,1.21,-0.31),0.018,alloy)
        for side: Float in [-1,1] {
            m.tube(V3(side*0.16,1.21,-0.31),V3(side*0.31,1.21,-0.31),0.029,rubber,n:8,caps:true)
        }
        m.box(V3(0,1.21,-0.31),V3(0.125,0.083,0.14),rubber)
        m.box(V3(0,1.253,-0.31),V3(0.076,0.005,0.089),0x51d9f9)
        m.box(V3(0,1.21,-0.384),V3(0.091,0.052,0.014),0xf3ffff)
        m.tube(V3(-0.07,0.14,0.18),V3(-0.19,0.005,0.26),0.013,alloy)
        m.box(V3(0,0.275,0.45),V3(0.105,0.035,0.26),rubber)
        m.box(V3(0,0.278,0.58),V3(0.089,0.031,0.015),0xff2e36)
        return m
    }
}

extension ParkedTraffic {
    static let carLane: Float = 3.24

    func joints(world: RideWorld, meters: Float) -> [simd_float4x4] {
        let road = world.sample(meters+Float(gap))
        let normal = normalize(cross(road.right,road.forward))
        let root = pose(road.point(scooter ? 2.46 : Self.carLane,0.008),x:road.right,y:normal,z:-road.forward)
        var bones = Array(repeating:matrix_identity_float4x4,count:4)
        let time = Float(impactAge ?? 0)
        switch kind {
        case .scooter:
            // Tip about the tyre contact line, then bounce on the grip.
            let t = min(1,time/0.34)
            let bounce = time > 0.34 ? max(0,1-(time-0.34)*5) * sin((time-0.34)*15) : 0
            let tilt = (0.65*t + 0.35*t*t) * 1.33 - bounce*0.23
            bones.append(root * spin(-0.15,up) * spin(-tilt,south))
        case .car(let car):
            bones.append(root)
            for center in car.wheelCenters { bones.append(root * pose(center)) }
            // Tumble around the housing until it lands beside the bike.
            let pivot = car.driverMirror
            let lift: Float = 3.5
            let landing = (lift + sqrt(lift*lift + 19.62*(pivot.y-0.1))) / 9.81
            let t = min(time,landing)
            let launch = Float(impactSpeed) + 2.5
            let travel = V3(-1.25*t,lift*t-4.905*t*t,-launch*t)
            let turn = spin(t*12,up) * spin(t*8,south)
            bones.append(root * pose(pivot+travel) * turn * pose(-pivot))
        }
        return bones
    }
}

/// Use the same contact instant as the roadside mesh. Targets stay within
/// the rider’s own reach and the normal skeleton solver bends the joints.
struct RoadsideGesture {
    let push, kick: Float
    private var mirror: V3 = .zero

    init(_ object: ParkedTraffic?) {
        guard let object, object.armed else { push = 0; kick = 0; return }
        if case .car(let car) = object.kind {
            mirror = car.driverMirror + V3(ParkedTraffic.carLane - Float(Drafting.lane),0.008,-Float(object.contact))
        }
        let until = (object.gap - object.contact) / max(1,object.speed)
        let progress = object.impactAge.map { 1 - $0 / 0.42 } ?? (1 - until / 0.28)
        let t = Float(min(1,max(0,progress)))
        let reach = t*t*(3-2*t)
        push = object.scooter ? reach : 0
        kick = object.scooter ? 0 : reach
    }

    func hand(grip: V3, shoulder: V3, length: Float) -> simd_float4x4 {
        let wrist = Cyclist.wrist(1)
        let start = grip + wrist
        let target = shoulder + normalize(V3(1,-0.23,-0.32)) * (length*0.98)
        return pose(start+(target-start)*push) * spin(-push,up) * pose(-wrist)
    }

    func shoe(from pedal: simd_float4x4, hip: V3, length: Float) -> simd_float4x4 {
        let start = pedal.point(Cyclist.ankle)
        let turn = spin(-1.05,up) * spin(0.35,east)
        let toe = V3(-0.01,0.034,-0.098)
        let reach = mirror - east*0.06 - turn.point(toe-Cyclist.ankle) - hip
        let target = hip + reach * min(1,length*0.98/simd_length(reach))
        let rotation = simd_slerp(simd_quatf(pedal),simd_quatf(turn),kick)
        return pose(start+(target-start)*kick) * simd_float4x4(rotation) * pose(-Cyclist.ankle)
    }
}

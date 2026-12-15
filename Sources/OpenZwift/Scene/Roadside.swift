import Foundation
import simd

extension ParkedTraffic.Kind {
    func mesh() -> WorldMesh {
        switch self {
        case .car(let car): return car.mesh(parked:true)
        case .scooter(let model): return model.mesh()
        }
    }
}

extension ParkedTraffic {
    static let carLane: Float = 3.24

    func joints(world: RideWorld, meters: Float) -> [simd_float4x4] {
        let road = world.sample(meters+Float(gap))
        let normal = normalize(cross(road.right,road.forward))
        let root = pose(road.point(scooter ? 2.56 : Self.carLane,0.008),x:road.right,y:normal,z:-road.forward)
        var bones = Array(repeating:matrix_identity_float4x4,count:4)
        let time = Float(impactAge ?? 0)
        switch kind {
        case .scooter(let model):
            // Tip about the tyre contact line, then bounce on first contact.
            let t = min(1,time/0.34)
            let bounce = time > 0.34 ? max(0,1-(time-0.34)*5) * sin((time-0.34)*15) : 0
            let tilt = (0.65*t + 0.35*t*t) * model.restingAngle - bounce*0.23
            let lift = pose(up * model.groundLift(tilt:tilt))
            bones.append(root * lift * spin(0.23,up) * spin(-tilt,south))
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

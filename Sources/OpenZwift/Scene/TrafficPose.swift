import simd
import Foundation

extension TrafficPass {
    func joints(world: RideWorld, meters: Float, distance: Double, speed: Float) -> [simd_float4x4] {
        let road = world.sample(meters+Float(gap))
        let normal = normalize(cross(road.right,road.forward))
        let root = pose(road.point(Float(lane),0.008),x:road.right,y:normal,z:-road.forward)
            * spin(-Float(yaw(speed:Double(speed))),up)
        let roll = Float(((distance+gap)/Double(car.radius)).truncatingRemainder(dividingBy:2 * .pi))
        var bones = Array(repeating:matrix_identity_float4x4,count:4)
        bones.append(root)
        for center in car.wheelCenters {
            bones.append(root * pose(center) * spin(-roll,east))
        }
        return bones
    }
}

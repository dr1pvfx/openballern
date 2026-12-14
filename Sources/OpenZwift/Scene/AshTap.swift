import Foundation
import simd

/// Bike-local targets shared by the cockpit mesh and the rider's right arm.
struct AshTap {
    let clamp, base, rim: V3
    let pinch: V3

    static func bar(_ kit: RiderKit) -> V3 {
        let grip = kit.model.fit.grip
        let flat = kit.designerFlatBar
        return V3(0, grip.y - (flat ? 0.045 : 0.031), grip.z + (flat ? -0.035 : 0.113))
    }

    init?(_ kit: RiderKit) {
        guard kit.hasCigarette else { return nil }
        clamp = Self.bar(kit) + east * 0.104
        let height: Float = kit.model == .zwiftRide ? 0.091 : 0.034
        let reach: Float = kit.designValue("bars") == "TT extensions" ? 0.110 : 0.018
        base = clamp + up * height - south * reach
        rim = base + up * 0.041
        pinch = kit.designerFlatBar ? V3(-0.031, -0.016, -0.012) : V3(-0.012, -0.010, -0.038)
    }

    struct Motion {
        let hand, cigarette, ash: simd_float4x4
    }

    func motion(time: Float, head: simd_float4x4, grip: V3) -> Motion {
        let t = time.truncatingRemainder(dividingBy: 20) - 8
        let restingAsh = pose(rim - up * 0.014)
        guard t > 0, t < 4 else {
            return Motion(hand: pose(grip), cigarette: head, ash: restingAsh)
        }

        func ease(_ value: Float) -> Float {
            let u = min(1, max(0, value))
            return u*u*(3 - 2*u)
        }
        let progress = min(t, 4-t)
        let reach = ease(progress / 0.72)
        let lower = ease((progress - 0.72) / 0.9)
        let tapTime = t - (t < 2 ? 1.77 : 2.13)
        let flick = ease((tapTime + 0.12) / 0.12) * (1 - ease(tapTime / 0.16))

        // Pull the filter clear of the face before lowering the tip to the bowl.
        // Roll the wrist palm-down while keeping the pinch point on the paper.
        let axis = RiderCigarette.axis
        let hold = spin(1.05, up) * spin(1.12, east)
        let contact = RiderCigarette.mouth + axis * 0.034
        let atLip = head.point(RiderCigarette.tip)
        let overTray = rim + up * (0.082 - 0.042*flick)
        let arc = 4 * lower * (1-lower)
        let tip = atLip + (overTray-atLip)*lower + V3(0.081,0.038,-0.092)*arc
        let tilt = simd_quatf(from: axis, to: normalize(V3(-0.58,-0.64-flick*0.38,-0.78)))
        let turn = simd_slerp(simd_quatf(head), tilt, lower)
        let cigarette = pose(tip) * simd_float4x4(turn) * pose(-RiderCigarette.tip)
        let palm = spin(0.58, up) * spin(-0.19 - flick*0.11, east)
        let grasp = simd_slerp(simd_quatf(head * hold), simd_quatf(palm), lower)
        let held = pose(cigarette.point(contact)) * simd_float4x4(grasp) * pose(-pinch)
        let wrist = Cyclist.wrist(1)
        let start = grip + wrist
        let approach = V3(0.095,0.04,-0.04) * (4*reach*(1-reach))
        let target = start + (held.point(wrist)-start)*reach + approach
        let rotation = simd_slerp(simd_quatf(angle: 0, axis: up), grasp, reach)
        let hand = pose(target) * simd_float4x4(rotation) * pose(-wrist)

        // The small ash cluster leaves the tip at the bottom of each tap.
        let ash = tapTime >= 0 && tapTime < 0.105
            ? pose(rim + up * (0.04 - 4.905*tapTime*tapTime)) : restingAsh
        return Motion(hand: hand, cigarette: cigarette, ash: ash)
    }
}

import Foundation

extension SpeedSettings.Position {
    /// Estimate scale relative to the rider portion of this posture's CdA.
    /// The reference rider is 178 cm, 75 kg, with the regular build.
    func riderAreaScale(_ rider: Rider) -> Double {
        let height = Double(rider.bodyProfile?.height ?? 178)
        let size = pow(rider.weight / 75, 0.425) * pow(height / 178, 0.725)

        // Compare like-sized silhouettes. This keeps the Du Bois size
        // calibration, without counting height and weight twice or letting
        // the skeleton's bike-fit limits flatten the effect of stature.
        let neutral = RiderBody(height: height, weight: rider.weight)
        let radians = torsoAngle * .pi / 180
        let actual = silhouette(rider.body, rider.kit ?? .standard, radians)
        let baseline = silhouette(neutral, .standard, radians)
        return min(1.85, max(0.55, size * (actual / baseline)))
    }

    // Nominal angles above horizontal for a cycle-averaged silhouette.
    private var torsoAngle: Double {
        switch self {
        case .upright: return 65
        case .automatic, .hoods: return 40
        case .drops: return 27
        case .aero: return 12
        }
    }

    /// Approximate projected area in m². Only the ratio to a neutral
    /// rider in the same posture is used. Sample the shared skeleton and
    /// tailoring once, independent of Metal, pedal phase and frame rate.
    private func silhouette(_ body: RiderBody, _ kit: RiderKit, _ angle: Double) -> Double {
        let bones = Cyclist.Proportions(body)
        let shape = RiderAnatomy(body, kit: kit)
        // Representative widths and lengths in metres from the jersey
        // rings and shoulder joints. Tilting the trunk exposes its depth.
        let hips = 0.330 * Double(shape.pelvis)
        let waist = 0.276 * Double(shape.waist)
        let chest = 0.352 * Double(shape.chest)
        let shoulders = 2 * Double(bones.shoulder) + 0.065 * Double(shape.chest + shape.arm)
        let bands = 0.12 * hips + 0.20 * waist + 0.15 * chest + 0.08 * shoulders
        let depth = 0.111 * Double(shape.abdomen) + 0.118 * Double(shape.depth)
        let endArea = Double.pi / 4 * depth * (waist + chest) / 2
        let trunk = bands * Double(bones.torso) * sin(angle) + endArea * cos(angle)

        // Exposed portions of both arms and both legs after overlap with
        // the torso and pedals. The head has a fixed area in this estimate.
        let arms = 2 * Double(bones.arm) * (0.018 * Double(shape.arm) + 0.011 * Double(shape.forearm))
        let legs = 2 * Double(body.stature) * (0.036 * Double(shape.thigh) + 0.032 * Double(shape.calf))
        return 0.038 + trunk + arms + legs
    }
}

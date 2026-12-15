import Foundation
import simd

/// Tube dimensions are in metres. The existing fit keeps the wheel, rider,
/// crank and steering contact points aligned across catalogue variations.
struct CatalogueTubeShape {
    var downWidth: Float
    var downDepth: Float
    var seatDepth: Float
    var topDepth: Float
    var stayDrop: Float
    var forkDepth: Float

    init?(_ bike: CatalogueBike?) {
        guard let bike else { return nil }
        switch bike {
        case .ballern67:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.017, 0.017, 0.015, 0.014, 0.014, 0.015)
        case .colnavaC64:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.020, 0.023, 0.020, 0.017, 0.029, 0.021)
        case .ballecernC420, .kubeAttain:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.025, 0.031, 0.023, 0.017, 0.066, 0.027)
        case .vanyonEndurance, .bianziaInfinita:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.026, 0.034, 0.025, 0.017, 0.093, 0.028)
        case .orbezaTerra, .kubeCross, .vayonGravelle:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.029, 0.038, 0.025, 0.020, 0.072, 0.034)
        case .sWerksAethos:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.021, 0.023, 0.018, 0.014, 0.034, 0.026)
        case .vanyonUltima, .orbezaOrka, .colnavaV5:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.025, 0.030, 0.021, 0.015, 0.10, 0.029)
        case .sWerksTarmac:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.028, 0.041, 0.035, 0.016, 0.132, 0.038)
        case .kubeLitening, .cycling1991:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.032, 0.055, 0.043, 0.020, 0.092, 0.051)
        case .vanyonAeroroad:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.030, 0.049, 0.047, 0.021, 0.116, 0.043)
        case .bianziaOltre:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.034, 0.056, 0.043, 0.022, 0.101, 0.050)
        case .orbezaOrkaAero:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.031, 0.053, 0.052, 0.019, 0.133, 0.044)
        case .colnavaJ1RS:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.032, 0.049, 0.060, 0.016, 0.17, 0.055)
        case .kubeAerium:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.031, 0.058, 0.048, 0.023, 0.142, 0.053)
        case .bianziaAquila:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.028, 0.061, 0.064, 0.020, 0.16, 0.042)
        case .vanyonSpeedmax:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.032, 0.062, 0.053, 0.027, 0.135, 0.046)
        case .sWerksShivver:
            (downWidth, downDepth, seatDepth, topDepth, stayDrop, forkDepth) = (0.033, 0.068, 0.056, 0.040, 0.163, 0.049)
        case .karkadiaBonanza, .ironingBoard:
            return nil
        }
    }
}

extension BikeMesh {
    static func rewardAccessories(_ mesh: inout WorldMesh, kit: RiderKit, contact: V3) {
        let fit = kit.model.fit
        let bars = kit.designValue("bars")
        if bars == "TT extensions" {
            ttExtensions(&mesh, fit: fit, paint: kit.paintRGB)
        }
        switch kit.catalogueBike?.spec.profile {
        case .cruiser:
            let tail = contact + south * 0.30
            mesh.solid(contact - south * 0.12, tail, 0x43242b,
                       [V3(0,0.043,0.018), V3(0.18,0.073,0.026), V3(0.78,0.070,0.028), V3(1,0.062,0.028)], n: 12)
            for side: Float in [-1, 1] {
                line(&mesh, [fit.rear + east * (0.048 * side), tail + east * (0.065 * side),
                             tail + east * (0.048 * side) + up * 0.23], 0.009, silver)
            }
            mesh.tube(tail + V3(-0.049,0.23,0), tail + V3(0.049,0.23,0), 0.009, silver)
        case .novelty:
            let front = fit.head + V3(0, -0.07, -0.05)
            let tail = fit.seat + V3(0, 0.09, 0.25)
            mesh.solid(front, tail, 0xf3d8aa, [V3(0,0.028,0.012), V3(0.18,0.14,0.015),
                       V3(0.82,0.14,0.015), V3(1,0.12,0.015)], n: 12)
        default:
            break
        }
        let windbreak = kit.windbreak
        if windbreak.diameter > 0 { parachute(&mesh, at: contact, diameter: windbreak.diameter) }
    }

    private static func ttExtensions(_ mesh: inout WorldMesh, fit: BikeFit, paint: UInt32) {
        for side: Float in [-1, 1] {
            let mount = V3(side * 0.057, fit.grip.y - 0.026, fit.grip.z + 0.11)
            let rise = mount + V3(side * 0.015, 0.051, -0.018)
            let tip = rise + V3(side * -0.009, 0.026, -0.23)
            line(&mesh, [mount, rise, tip - up * 0.012, tip], 0.012, graphite)
            mesh.tube(tip + south * 0.040 - up * 0.015, tip, 0.014, paint, n: 8, caps: true)
            mesh.box(rise + V3(side * 0.017, 0.017, 0.017), V3(0.080, 0.018, 0.094), rubber)
        }
    }

    private static func parachute(_ mesh: inout WorldMesh, at saddle: V3, diameter: Int) {
        let radius = Float(diameter) / 200
        let hitch = saddle + V3(0, -0.1, 0.056)
        let opening = hitch + south * 0.87
        let bridle = hitch + south * 0.55
        let tip = opening + south * (radius * 0.74)
        mesh.tube(hitch, bridle, 0.003, 0xeee2ca, n: 5)
        for panel in 0..<12 {
            func point(_ angle: Int) -> V3 {
                let t = Float(angle) * .pi / 6
                return east * (radius * cos(t)) + up * (radius * sin(t))
            }
            let a = point(panel), b = point(panel + 1)
            let middle = opening + south * (radius * 0.46)
            let color: UInt32 = panel.isMultiple(of: 3) ? 0xf1dfc0 : 0xe94f52
            mesh.quad(opening + a, opening + b, middle + b * 0.78, middle + a * 0.78, color, a + b)
            mesh.face(middle + a * 0.78, middle + b * 0.78, tip, color, a + b)
            if panel.isMultiple(of: 2) {
                mesh.tube(bridle, opening + a, 0.002, 0xeee2ca, n: 5)
            }
        }
    }
}

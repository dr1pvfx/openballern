import Foundation
import simd

/// These selections describe the rendered bike. Road load and trainer
/// control still read the equipped hardware through the normal kit fields.
struct BikeCosmetics {
    enum Glow: String, CaseIterable {
        case mint = "Mint", pink = "Hot pink", blue = "Ice blue", amber = "Amber"

        var rgb: UInt32 {
            switch self {
            case .mint: 0x49ff94
            case .pink: 0xff4edb
            case .blue: 0x4abaff
            case .amber: 0xff9b37
            }
        }

        func uniform(at z: Float) -> SIMD4<Float> {
            let color = SIMD3<Float>(Float(rgb >> 16), Float((rgb >> 8) & 255), Float(rgb & 255)) / 255
            return SIMD4(color, z)
        }
    }

    var glow: Glow?
    var wirelessChain = false
    var trailer = false
    var noodle = false
    var mudguards: String?
    var singleSpeed = false
    var noBrakes = false

    init() {}

    init(kit: RiderKit) {
        glow = kit.designValue("underglow").flatMap(Glow.init(rawValue:))
        wirelessChain = kit.designValue("wirelessChain") == "Equipped"
        trailer = kit.designValue("kidTrailer") == "Equipped"
        noodle = kit.designValue("poolNoodle") == "Equipped"
        mudguards = kit.designValue("mudguardLook")
        singleSpeed = kit.designValue("singleSpeedLook") == "Equipped"
        noBrakes = kit.designValue("noBrakeLook") == "Equipped"
    }

    static let noodleLength: Float = 1.5

    static func rackDeck(_ fit: BikeFit) -> V3 {
        fit.rear + up * (fit.wheelRadius + 0.052) + south * 0.064
    }

    static func noodleMount(_ fit: BikeFit) -> V3 {
        rackDeck(fit) + V3(-0.070, 0.036, 0.102)
    }

    static func trailerCenter(_ fit: BikeFit) -> V3 {
        V3(0, 0, fit.rear.z + 0.89)
    }

    func previewPoints(_ fit: BikeFit) -> [V3] {
        var points: [V3] = []
        if trailer {
            let center = Self.trailerCenter(fit)
            points += [center + V3(-0.4, 0, 0.47), center + V3(0.4, 0, 0.47),
                       center + V3(-0.26, 1.24, 0.60)]
        }
        if noodle { points.append(Self.noodleMount(fit) - east * Self.noodleLength) }
        return points
    }
}

extension BikeMesh {
    static func cosmeticAccessories(_ mesh: inout WorldMesh, kit: RiderKit) {
        let fit = kit.model.fit
        let cosmetics = BikeCosmetics(kit: kit)
        if let glow = cosmetics.glow { underglow(&mesh, fit: fit, color: glow.rgb) }
        if cosmetics.noodle { poolNoodle(&mesh, at: BikeCosmetics.noodleMount(fit)) }
        if cosmetics.trailer { childTrailer(&mesh, fit: fit) }
    }

    private static func underglow(_ mesh: inout WorldMesh, fit: BikeFit, color: UInt32) {
        let tubeAxis = normalize(fit.crown - fit.crank)
        let base = fit.crank + tubeAxis * 0.041 - up * 0.047
        // Material 144 is reserved for the emissive bike LEDs in RideShaders.
        let lamp = color | 0x90000000
        for sign: Float in [-1, 1] {
            let strip = base + east * (sign * 0.024)
            mesh.tube(strip, strip + tubeAxis * 0.218, 0.011, graphite, n: 8, caps: true)
            for i in 0..<8 {
                let led = strip - up * 0.009 + tubeAxis * (0.008 + Float(i) * 0.026)
                mesh.tube(led, led + tubeAxis * 0.016, 0.007, lamp, n: 8, caps: true)
            }
        }
    }

    private static func poolNoodle(_ mesh: inout WorldMesh, at start: V3) {
        let end = start - east * BikeCosmetics.noodleLength
        mesh.tube(start, end, 0.030, 0xff6859, n: 16, caps: true)
        mesh.tube(end, end - east * 0.0005, 0.012, rubber, n: 12, caps: true)
        for offset: Float in [0.50, 1.00, 1.46] {
            let mark = start - east * offset
            mesh.tube(mark, mark - east * 0.021, 0.031, 0xffec94, n: 16)
        }
        for offset: Float in [0.00, 0.060] {
            let strap = start + east * (0.029 - offset)
            mesh.tube(strap, strap - east * 0.025, 0.033, graphite, n: 12)
            mesh.tube(strap - up * 0.020, strap - east * 0.024 - up * 0.039, 0.006, rubber, n: 6)
        }
    }

    private static func childTrailer(_ mesh: inout WorldMesh, fit: BikeFit) {
        let center = BikeCosmetics.trailerCenter(fit)
        let canopy: UInt32 = 0xff9238, trim: UInt32 = 0xffd171
        let canvas: UInt32 = 0x326474, window: UInt32 = 0x206477
        let axle = center + up * 0.24 + south * 0.029
        let hitch = fit.rear - east * 0.073
        BikeMesh.line(&mesh, [hitch, hitch - east * 0.080 + south * 0.143,
                             center + V3(-0.235, 0.205, -0.55), center + V3(-0.206, 0.205, -0.31)],
                      0.012, silver)
        mesh.ball(hitch, V3(repeating: 0.023), graphite, n: 10, rings: 6)
        mesh.tube(axle - east * 0.39, axle + east * 0.39, 0.013, silver, n: 10)
        mesh.box(center + V3(0, 0.255, 0.015), V3(0.61, 0.076, 0.83), canvas)
        let nose = center + V3(0, 0.36, -0.40)
        let ridge = center + V3(0, 0.72, -0.11)
        let peak = center + V3(0, 0.73, 0.20)
        let tail = center + V3(0, 0.49, 0.42)
        let width: Float = 0.304
        let span = east * width
        mesh.quad(nose-span, nose+span, ridge+span, ridge-span, window, -south+up)
        mesh.quad(ridge-span, ridge+span, peak+span, peak-span, canopy)
        mesh.quad(peak-span, peak+span, tail+span, tail-span, canopy, south+up)
        mesh.quad(tail-span, tail+span, center+V3(width,0.28,0.42),
                  center+V3(-width,0.28,0.42), canvas, south)
        mesh.tube(nose, ridge, 0.010, trim, n: 6)
        for side: Float in [-1, 1] {
            let x = east * side
            let a = nose + x * width, b = ridge + x * width
            let c = peak + x * width, d = tail + x * width
            let baseA = center + V3(side * width, 0.28, -0.40)
            let baseB = center + V3(side * width, 0.28, 0.42)
            mesh.face(a, b, d, canopy, x)
            mesh.face(b, c, d, canopy, x)
            mesh.quad(baseA, a, d, baseB, canvas, x)
            let inset = x * 0.002
            mesh.quad(a+V3(0,0.027,0.19)+inset, b+V3(0,-0.052,0.023)+inset,
                      c+V3(0,-0.057,-0.031)+inset, d+V3(0,0.017,-0.111)+inset, window, x)
            line(&mesh, [baseA, a, b, c, d, baseB], 0.010, graphite)
            mesh.box(d+V3(-0.045*side,-0.115,0.006), V3(0.067,0.030,0.017), 0xff5353)
            let wheel = axle + x * 0.351
            mesh.tube(wheel - east * 0.023, wheel + east * 0.023, 0.24, rubber, n: 40, caps: true)
            mesh.tube(wheel - east * 0.024, wheel + east * 0.024, 0.196, silver, n: 36, caps: true)
            mesh.tube(wheel + x * 0.025, wheel + x * 0.033, 0.178, canvas, n: 36, caps: true)
            mesh.tube(wheel + x * 0.034, wheel + x * 0.046, 0.034, graphite, n: 14, caps: true)
        }
        let flag = tail + V3(-0.26, 0.75, -0.06)
        mesh.tube(tail + V3(-0.26, -0.10, -0.12), flag, 0.006, silver, n: 6)
        mesh.face(flag, flag-up*0.16, flag+south*0.24-up*0.074, 0xff512a, east)
    }
}

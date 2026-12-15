import simd

extension RiderKit {
    var cigaretteStyle: RiderCigarette.Style? {
        designValue("cigarette").flatMap(RiderCigarette.Style.init(rawValue:))
    }
    var hasCigarette: Bool { cigaretteStyle != nil }
}

enum RiderCigarette {
    enum Style: String, CaseIterable {
        case regular = "Equipped"
        case joint = "Joint (+10 W)"
    }

    // Inside the lip seam, with the filter angled out past the cheek.
    static let mouth = V3(0.013, -0.064, -0.095)
    static let axis = normalize(V3(0.58, -0.13, -1))
    static let tip = mouth + axis * 0.091
    static let ember: UInt32 = 0xa0ff6524
    static let enamel: UInt32 = 0x10355461

    static let stickJoint = 36
    static let ashJoint = 37

    static func cigarette(_ mesh: inout WorldMesh, style: Style) {
        let head = mesh.joint
        defer { mesh.joint = head }
        // ULTRA exports a fixed 32-bone rig, so retain its head attachment.
        if !mesh.closeUp {
            mesh.joint = Int8(ashJoint)
            mesh.ball(.zero, V3(0.004,0.003,0.003), 0x97918c)
            mesh.ball(V3(0.006,0.002,0), V3(repeating: 0.002), 0xc6bdb0)
            mesh.joint = Int8(stickJoint)
        }
        let radius: Float
        switch style {
        case .regular:
            let filter = mouth + axis * 0.024
            mesh.tube(mouth, filter, 0.0045, 0xd89043, n: 10)
            mesh.tube(filter - axis * 0.003, filter - axis * 0.001, 0.0046, 0xffdb91, n: 10)
            mesh.tube(filter, tip - axis * 0.008, 0.0045, 0xfffcf4, n: 10)
            radius = 0.0046
        case .joint:
            let crutch = mouth + axis * 0.018
            mesh.tube(mouth, crutch, 0.0035, 0xc9ae82, n: 10)
            mesh.tube(crutch - axis * 0.004, crutch, 0.0036, 0x537448, n: 10)
            mesh.solid(crutch, tip - axis * 0.008, 0xe9dfbd, [
                V3(0,0.0035,0.0035), V3(0.43,0.0058,0.0054), V3(0.92,0.008,0.0076),
                V3(1,0.0072,0.0072)
            ], n: 10)
            radius = 0.0072
        }
        mesh.tube(tip - axis * 0.008, tip - axis * 0.004, radius, 0x847c77, n: 10)
        mesh.tube(tip - axis * 0.004, tip, radius + 0.0001, ember, n: 10, caps: true)
    }

    static func ashtray(_ mesh: inout WorldMesh, mount: AshTap) {
        let clamp = mount.clamp, base = mount.base
        mesh.tube(clamp - east * 0.01, clamp + east * 0.01, 0.021, BikeMesh.graphite, n: 12, caps: true)
        mesh.tube(clamp, base, 0.008, BikeMesh.silver, n: 8)
        let rim = mount.rim
        mesh.solid(base, rim, enamel, [.zero, V3(0,0.026,0.026), V3(0.16,0.032,0.032),
                                      V3(1,0.036,0.036)], n: 24)
        let floor = rim - up * 0.017
        mesh.tube(floor - up * 0.002, floor, 0.031, 0x625e5e, n: 24, caps: true)
        // Recessed bowl and a rolled rim with two opposing cigarette rests.
        func radial(_ i: Int) -> V3 {
            let angle = Float(i) * .pi / 12
            return V3(cos(angle), 0, sin(angle))
        }
        func lip(_ i: Int) -> V3 { rim + up * (i % 12 == 0 ? 0 : 0.008) }
        for i in 0..<24 {
            let a = radial(i), b = radial(i+1)
            let outer = lip(i) + a * 0.036, next = lip(i+1) + b * 0.036
            let inner = lip(i) + a * 0.030, other = lip(i+1) + b * 0.030
            mesh.quad(rim + a * 0.036, outer, next, rim + b * 0.036, BikeMesh.silver, a+b)
            mesh.quad(outer, inner, other, next, BikeMesh.silver)
            mesh.quad(inner, floor + a * 0.030, floor + b * 0.030, other, BikeMesh.graphite, -a-b)
        }
        let stub = floor + V3(-0.013,0.004,0.009)
        let end = floor + V3(0.006,0.004,-0.005)
        mesh.tube(stub, end, 0.004, 0xd89043, n: 8, caps: true)
        mesh.tube(end, end + V3(0.005,0,-0.004), 0.004, 0xbeb9b1, n: 8, caps: true)
    }

    // Keep exhalations at the mouth while the ember moves with the hand.
    struct SmokeSource {
        let mouth, tip, side, rear: SIMD4<Float>

        init(joints: [simd_float4x4], speed: Float) {
            mouth = joints[15] * SIMD4(RiderCigarette.mouth, 1)
            tip = joints[RiderCigarette.stickJoint] * SIMD4(RiderCigarette.tip, 1)
            side = joints[4].columns.0
            var direction = joints[4].columns.2
            direction.w = speed
            rear = direction
        }
    }
}

// Offline asset compiler. Link against the debug app just like the bike previews.
import Foundation
import simd
@testable import OpenZwift

@main
enum RideAssets {
    static func main() throws {
        let world = RideWorld.azure
        let start = 10
        let length = 300
        let phases = 96
        let kit = RiderKit()
        var vertices = Coast.horizon(world: world).vertices
        // Leave room behind the chase camera and ahead of the finish.
        for block in 0...((start + length + 180) / Coast.block) {
            vertices += Coast.segment(block, world: world).0.vertices
        }
        vertices += Cyclist.mesh(kit: kit).vertices
        precondition(vertices.count.isMultiple(of: 3))
        precondition(vertices.allSatisfy { (0..<36).contains($0.normal.w) })

        // One sample per metre. The renderer interpolates between samples.
        var route = [Float]()
        for meter in start...(start + length) {
            let r = world.sample(Float(meter))
            let p = r.point(1.48)
            route += [p.x, p.y, p.z, r.forward.x, r.forward.y, r.forward.z,
                      Float(world.grade(at: Double(meter)))]
        }

        // Export one pedal cycle in bike space. Roll the wheels independently
        // at runtime based on actual distance travelled.
        var matrices = [Float]()
        for i in 0..<phases {
            let angle = Float(i) * 2 * .pi / Float(phases)
            let joints = Cyclist.skeleton(matrix_identity_float4x4, phase: angle, roll: 0,
                                          activity: 1, model: kit.model)
            precondition(joints.count == 32)
            for joint in joints {
                for column in 0..<4 {
                    let c = joint[column]
                    matrices += [c.x, c.y, c.z, c.w]
                }
            }
        }

        // A deterministic, offline replay doubles as the fallback for a build
        // without the optional physics module. Use the actual macOS ride loop.
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world,
                        routeOffset: Double(start))
        ride.speed = 8
        var trace = [Float]()
        repeat {
            trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]
            ride.advance(seconds: 0.1, sample: SensorSample(), trafficVisible: false)
        } while ride.distance < Double(length) && ride.elapsed < 180
        precondition(ride.distance >= Double(length))
        trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]

        // OB01 is little endian. Write each field explicitly so Swift struct
        // padding and SIMD alignment never become part of the wire format.
        var data = Data("OB01".utf8)
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        for count in [vertices.count, length, phases, trace.count / 4] { word(UInt32(count)) }
        word(kit.model.fit.wheelRadius.bitPattern)
        for values in [route, matrices, trace] {
            for value in values { word(value.bitPattern) }
        }
        for v in vertices {
            word(v.x.bitPattern)
            word(v.y.bitPattern)
            word(v.z.bitPattern)
            word(v.rgb)
            for axis in 0..<4 { data.append(UInt8(bitPattern: v.normal[axis])) }
        }
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
        print("\(world.name) · \(length) m · \(vertices.count / 3) triangles · \(data.count) bytes")
    }
}

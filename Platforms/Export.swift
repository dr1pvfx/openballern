// Offline asset compiler. Link against the debug app just like the bike previews.
import Foundation
import simd
@testable import OpenZwift

@main
enum RideAssets {
    static func main() throws {
        let world = RideWorld.azure
        let length = Int(world.length)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let phases = 96
        let kit = RiderKit()
        // Keep the rider and horizon resident. Road blocks can be fetched
        // independently and drawn again with a translation on later laps.
        let vertices = Coast.horizon(world: world).vertices + Cyclist.mesh(kit: kit).vertices
        precondition(length == 8000 && Coast.block == 100)
        for i in 0..<Coast.lap {
            let block = Coast.segment(i, world: world).0.vertices
            var bytes = Data()
            append(block, to: &bytes)
            try bytes.write(to: output.appendingPathComponent(String(format: "coast-%02d", i)))
        }

        // One sample per metre. The renderer interpolates between samples.
        var route = [Float]()
        for meter in 0...length {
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
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
        ride.speed = 8
        var trace = [Float]()
        repeat {
            trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]
            ride.advance(seconds: 0.1, sample: SensorSample(), trafficVisible: false)
        } while ride.distance < Double(length) && ride.elapsed < 3600
        precondition(ride.distance >= Double(length))
        trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]

        // OB02 is little endian. Write each field explicitly so Swift struct
        // padding and SIMD alignment never become part of the wire format.
        var data = Data("OB02".utf8)
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        for count in [vertices.count, length, phases, trace.count / 4] { word(UInt32(count)) }
        word(kit.model.fit.wheelRadius.bitPattern)
        for values in [route, matrices, trace] {
            for value in values { word(value.bitPattern) }
        }
        append(vertices, to: &data)
        try data.write(to: output.appendingPathComponent("scene"))
        print("\(world.name) · \(length) m · \(Coast.lap) road blocks · \(vertices.count / 3) resident triangles")
    }

    private static func append(_ vertices: [WorldVertex], to data: inout Data) {
        precondition(!vertices.isEmpty && vertices.count.isMultiple(of: 3))
        data.reserveCapacity(data.count + vertices.count * 20)
        for v in vertices {
            precondition((0..<36).contains(v.normal.w))
            for word in [v.x.bitPattern, v.y.bitPattern, v.z.bitPattern, v.rgb] {
                withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
            }
            for axis in 0..<4 { data.append(UInt8(bitPattern: v.normal[axis])) }
        }
    }
}

// Offline asset compiler. Link against the debug app just like the bike previews.
import Foundation
import simd
@testable import OpenZwift

@main
enum RideAssets {
    struct Course: Encodable {
        let id, name: String
        let length, ascent, first: Int
        let sprintStart, sprintEnd: Double
    }

    struct Step: Encodable {
        let name: String
        let seconds, percent: Int
        let absolute: Bool
    }

    struct Plan: Encodable {
        let name: String
        let blocks: [Step]
        let test: Bool

        init(_ name: String, _ steps: [Interval], test: Bool = false) {
            self.name = name
            self.test = test
            self.blocks = steps.map { Step(name: $0.name, seconds: $0.seconds, percent: $0.percent, absolute: $0.absolute) }
        }
    }

    struct Award: Encodable {
        let id, name, detail, period, unit: String
        let target, xp: Int

        init(_ badge: Progression.Badge) {
            (id, name, detail, period, unit) = (badge.id, badge.name, badge.detail, badge.period, badge.unit)
            (target, xp) = (badge.target, badge.xp)
        }
    }

    struct Catalog: Encodable {
        var awards = [Award]()
        var worlds = [Course]()
        // Use the native solver for every bike and size so hands and feet
        // stay planted on the contact points through the full pedal cycle.
        let fits = [[178, 75], [160, 56], [168, 77], [180, 98], [193, 88]]
        let bikes = ClubBike.allCases.map { ["id": $0.id, "name": $0.name, "paint": String(format: "#%06x", $0.paint)] }
        var plans = Workout.presets.map { Plan($0.name, $0.blocks) }
    }

    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        var catalog = Catalog()
        let progression = Progression(rider: Rider(), history: [])
        catalog.awards = (progression.badges + progression.challenges).map(Award.init)
        for ramp in RampProtocol.allCases {
            catalog.plans.append(Plan("Ramp test · " + ramp.rawValue, ramp.blocks, test: true))
        }
        catalog.plans.append(Plan(Mode.twenty.rawValue, Mode.twenty.plan(.sweetSpot), test: true))
        precondition(ClubBike.allCases.count == 14)
        for (index, bike) in ClubBike.allCases.enumerated() {
            for (fit, measurements) in catalog.fits.enumerated() {
                let body = RiderBody(height: Double(measurements[0]), weight: Double(measurements[1]))
                try export(bike, index: index, fit: fit, body: body, to: output)
            }
        }
        var first = 0
        for (index, world) in RideWorld.allCases.enumerated() {
            let course = Course(id: world.id, name: world.name, length: Int(world.length),
                                ascent: world.ascent, first: first,
                                sprintStart: world.sprintStart, sprintEnd: world.sprintEnd)
            catalog.worlds.append(course)
            try export(world, index: index, first: first, to: output)
            first += course.length / Coast.block
        }
        // The website and offline packagers allow exactly these asset ranges.
        precondition(first == 1000 && catalog.worlds.count == 8)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(catalog).write(to: output.appendingPathComponent("rides.json"))
    }

    private static func export(_ world: RideWorld, index: Int, first: Int, to output: URL) throws {
        let length = Int(world.length)
        let vertices = Coast.horizon(world: world).vertices
        precondition(length % Coast.block == 0 && Coast.block == 100)
        for i in 0..<(length / Coast.block) {
            let block = Coast.segment(i, world: world).0.vertices
            var bytes = Data()
            append(block, to: &bytes)
            try bytes.write(to: output.appendingPathComponent(String(format: "road-%03d", first + i)))
        }

        // One sample per metre. The renderer interpolates between samples.
        var route = [Float]()
        for meter in 0...length {
            let r = world.sample(Float(meter))
            let p = r.point(1.48)
            route += [p.x, p.y, p.z, r.forward.x, r.forward.y, r.forward.z,
                      Float(world.grade(at: Double(meter)))]
        }

        // A deterministic, offline replay is selectable on every platform.
        // Use the actual macOS ride loop.
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
        ride.speed = 8
        var trace = [Float]()
        repeat {
            trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]
            ride.advance(seconds: 0.1, sample: SensorSample(), trafficVisible: false)
        } while ride.distance < Double(length) && ride.elapsed < 10800
        precondition(ride.distance >= Double(length))
        trace += [Float(ride.distance), Float(ride.speed), Float(ride.watts), Float(ride.rpm ?? 0)]

        try write("OB03", length, UInt32(trace.count / 4), [route, trace], vertices,
                  to: output.appendingPathComponent("world-\(index)"))
        print("\(world.name) · \(length) m · \(length / Coast.block) road blocks · \(vertices.count / 3) resident triangles")
    }

    private static func export(_ bike: ClubBike, index: Int, fit: Int, body: RiderBody, to output: URL) throws {
        var kit = RiderKit()
        kit.select(bike)
        let phases = 96
        // Export one pedal cycle in bike space. Roll the wheels independently
        // at runtime based on actual distance travelled.
        var matrices = [Float]()
        for i in 0..<phases {
            let angle = Float(i) * 2 * .pi / Float(phases)
            var joints = Cyclist.skeleton(matrix_identity_float4x4, phase: angle, roll: 0,
                                          activity: 1, model: kit.model, body: body)
            // Enclosed drivetrains omit nine chain links. Keep the shader's
            // fixed pose stride without indexing past the native skeleton.
            if joints.count == 23 { joints += Array(repeating: joints[0], count: 9) }
            precondition(joints.count == 32)
            for joint in joints {
                for column in 0..<4 {
                    let c = joint[column]
                    matrices += [c.x, c.y, c.z, c.w]
                }
            }
        }

        try write("OBK1", phases, bike.fit.wheelRadius.bitPattern, [matrices], Cyclist.mesh(kit: kit, body: body).vertices,
                  to: output.appendingPathComponent(String(format: fit == 0 ? "bike-%02d" : "fit-\(fit)-%02d", index)))
    }

    // Explicit little-endian fields keep Swift padding out of the wire format.
    private static func write(_ magic: String, _ count: Int, _ extra: UInt32, _ arrays: [[Float]],
                              _ vertices: [WorldVertex], to url: URL) throws {
        var data = Data(magic.utf8)
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        word(UInt32(vertices.count))
        word(UInt32(count))
        word(extra)
        for values in arrays {
            for value in values { word(value.bitPattern) }
        }
        append(vertices, to: &data)
        try data.write(to: url)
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

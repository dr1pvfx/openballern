// Offline asset compiler. Link against the debug app just like the bike previews.
import Foundation
import simd
@testable import OpenZwift

@main
enum RideAssets {
    struct Course: Encodable {
        let id, name, theme, group: String
        let flat, straight: Bool
        let length, ascent, first: Int
        let sprintStart, sprintEnd: Double
        var circuit: Circuit?
        var credit: String?
    }

    struct Circuit: Encodable {
        let country, seasons, outline, aliases: String
        let lat, lon: Double
        let year: Int
        let night: Bool
        let ranges: [Int]
        let banks: [GrandPrix.Banking]
        let sections: [Nordschleife.Section]?
        let crossfall: [Float]?

        init(_ circuit: GrandPrix, _ ranges: [Int]) {
            lat = circuit.layout.lat
            lon = circuit.layout.lon
            country = circuit.layout.country
            aliases = circuit.venue+" "+circuit.aliases
            seasons = circuit.subtitle
            sections = circuit.ring?.sections
            crossfall = circuit.ring?.crossfall
            year = circuit.year
            night = circuit.night
            banks = circuit.banks
            self.ranges = ranges
            let coords = circuit.layout.points.map { point -> String in
                let p = circuit.diagram.project(point[0],point[1])
                return "\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
            }
            outline = "M" + coords.joined(separator:" ") + "Z"
        }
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

    struct Training: Encodable {
        let name, focus, guidance, source: String
        let url: URL?
        let libraryID: UUID?
        let featuredOrder: Int?
        let heartPercent, winterSlot: Int?
        let blocks: [Step]

        init(_ session: TrainingSession) {
            name = session.workout.name
            focus = session.focus.rawValue
            guidance = session.focus.guidance
            source = session.source?.rawValue ?? ""
            url = session.source?.url
            heartPercent = session.heartPercent
            winterSlot = WinterPlan.slots[session.id]
            featuredOrder = WorkoutLibrary.featuredOrder[session.id]
            libraryID = featuredOrder == nil ? nil : session.id
            blocks = Plan(name, session.workout.blocks).blocks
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

    // Tag stock geometry by rendering the same kit with distinct swatches.
    // Keep original RGB and material for every vertex without a matching selector.
    static let swatches = [
        "skinColor","eyeColor","hairColor","lipColor","helmetColor","helmetTrim","strapColor","lensColor",
        "eyewearColor","shortsColor","socksColor","gloveColor","shoeColor","collarColor","cuffColor",
        "sleeveColor","pocketColor","zipColor","hemColor","accentColor","graphicColor","logoColor",
        "forkColor","topTubeColor","tapeColor","hoodColor","postColor","saddleColor","stemColor",
        "brakeColor","leverColor","rimColor","hubColor","spokeColor","sidewallColor","valveColor",
        "chainColor","cassetteColor","crankColor","pedalColor","bagColor","bottleColor"
    ]
    struct Point: Hashable {
        let p: SIMD3<Float>
        let n: SIMD4<Int8>
        init(_ v: WorldVertex) { p = .init(v.x,v.y,v.z); n = v.normal }
    }
    static func tagged(_ kit: RiderKit, _ vertices: [WorldVertex],
                       render: (RiderKit) -> [WorldVertex]) -> [WorldVertex] {
        var test = kit
        var design = kit.design ?? [:]
        let marker: UInt32 = 0xa40120
        for (i,key) in swatches.enumerated() {
            design[key] = String(format: "#%06x", marker + UInt32(i))
        }
        test.design = design
        var tags = [Point:UInt32]()
        for v in render(test) {
            let code = (v.rgb & 0xffffff) &- marker
            if code < swatches.count { tags[Point(v)] = (160 + code) << 24 }
        }
        return vertices.map { v in
            var out = v
            if let tag = tags[Point(v)], v.rgb >> 24 != 1 { out.rgb = tag | (v.rgb & 0xffffff) }
            return out
        }
    }

    struct Load: Encodable {
        let mass, inertia, efficiency, drag, rolling, hardpack, loose: Double
        let novelty: Bool
        init(_ kit: RiderKit) {
            let b = BikePhysics(kit: kit)
            mass = b.mass
            inertia = b.rotatingMass
            efficiency = b.efficiency
            drag = b.dragArea
            rolling = b.rolling(on: .paved)
            hardpack = b.rolling(on: .hardpack)
            loose = b.rolling(on: .loose)
            novelty = kit.catalogueBike?.spec.profile.isNovelty == true
        }
    }
    struct Part: Encodable {
        let name: String
        let level, offset, count: Int
        let load: Load
    }
    struct Build: Encodable {
        let stock: Load
        var wheels = [Part]()
        var equipment = [Part]()
        var ranges = [[Int]]()
    }

    static func equipment(_ kit: RiderKit, _ body: RiderBody) -> [WorldVertex] {
        var m = WorldMesh()
        m.joint = 4
        let f = kit.model.fit
        BikeMesh.equipment(&m, kit, contact: f.saddle + Cyclist.saddleOffset(f, body: body))
        return m.vertices
    }

    static func parts(_ bike: ClubBike, index: Int, to output: URL) throws -> Build {
        var stock = RiderKit()
        stock.select(bike)
        var build = Build(stock: Load(stock))
        var bytes = Data()
        func part(_ name: String, _ level: Int, _ kit: RiderKit, _ vertices: [WorldVertex]) -> Part {
            let entry = Part(name: name, level: level, offset: bytes.count, count: vertices.count, load: Load(kit))
            if !vertices.isEmpty { append(vertices, to: &bytes) }
            return entry
        }
        func wheels(_ kit: RiderKit) -> [WorldVertex] {
            var m = WorldMesh()
            BikeRunningGear.append(to: &m, kit: kit)
            return m.vertices.filter { $0.normal.w == 6 || $0.normal.w == 7 }
        }
        for wheel in RiderKit.Wheels.allCases {
            var kit = stock
            kit.factoryWheels = false
            kit.wheels = wheel
            build.wheels.append(part(wheel.rawValue, wheel.level, kit, tagged(kit, wheels(kit), render: wheels)))
        }
        for (name,bag,bottles,guards) in [
            ("Bare","None","None","None"), ("Race","None","Single","None"),
            ("Endurance","Frame bag","Double","None"), ("Tour","Panniers","Double","Full"),
            ("Rain","None","Single","Clip-on"), ("Repair kit","Saddle roll","Double","None")
        ] {
            var kit = stock
            kit.design = ["bag":bag,"bottles":bottles,"guards":guards]
            let vertices = tagged(kit, equipment(kit,.standard)) { equipment($0,.standard) }
            build.equipment.append(part(name, 1, kit, vertices))
        }
        try bytes.write(to: output.appendingPathComponent(String(format: "parts-%02d", index)))
        return build
    }

    struct Rig: Encodable {
        let seat, saddle, hip, crank, grip: [Float]
        let crankLength, pedalOffset: Float
        let flatBar: Bool
        let bikeVertices: Int
        init(_ bike: ClubBike) {
            func xyz(_ v: V3) -> [Float] { [v.x,v.y,v.z] }
            let f = bike.fit
            flatBar = bike.flatBar
            seat = xyz(f.seat); saddle = xyz(f.saddle); hip = xyz(f.hip)
            crank = xyz(f.crank); grip = xyz(f.grip)
            crankLength = f.crankLength; pedalOffset = f.pedalOffset
            var kit = RiderKit()
            kit.select(bike)
            var mesh = WorldMesh()
            BikeMesh.append(to: &mesh, kit: kit)
            bikeVertices = mesh.vertices.count
        }
    }

    struct RewardBike: Encodable {
        let id, name, detail: String
        let level, model: Int
        let paint: UInt32
        let load: Load
        init(_ bike: CatalogueBike) {
            var kit = RiderKit()
            kit.select(bike)
            id = bike.rawValue; name = bike.name; detail = bike.spec.detail
            level = bike.level; model = ClubBike.allCases.firstIndex(of: kit.model)!
            paint = kit.paintRGB; load = Load(kit)
        }
    }

    struct StyleField: Encodable {
        let key, label, group: String
        let options: [String]
        let levels: [String:Int]
        init(_ field: DesignField) {
            key = field.key; label = field.label; group = field.group
            options = field.options; levels = field.levels
        }
    }

    // Store only changed triangles. All offsets are relative to the stock bike
    // or to the start of the rider, never to the other component.
    struct Triangle: Hashable {
        let a, b, c: Point
        let colors: SIMD3<UInt32>
        init(_ v: [WorldVertex], _ i: Int) {
            a = Point(v[i]); b = Point(v[i+1]); c = Point(v[i+2])
            colors = .init(v[i].rgb,v[i+1].rgb,v[i+2].rgb)
        }
    }
    struct Change: Encodable {
        let remove: [Int]
        let offset, count: Int
        let load: Load?
    }

    static func stylePack(_ stock: RiderKit, fields: [DesignField], rider: Bool, to url: URL) throws {
        func mesh(_ kit: RiderKit) -> [WorldVertex] {
            var m = WorldMesh()
            if rider { RiderMesh(kit: kit).append(to: &m) }
            else { BikeMesh.append(to: &m, kit: kit) }
            return m.vertices
        }
        let base = mesh(stock)
        var lookup = [Triangle:Int]()
        for i in stride(from: 0, to: base.count, by: 3) { lookup[Triangle(base,i)] = i }
        var changes = [String:[String:Change]]()
        var bytes = Data()
        func record(_ key: String, _ option: String, _ kit: RiderKit) {
            let vertices = mesh(kit)
            guard vertices.allSatisfy({ (4..<36).contains($0.normal.w) }) else { return }
            var keep = [Bool](repeating: false, count: base.count/3)
            var extra = [WorldVertex]()
            for i in stride(from: 0, to: vertices.count, by: 3) {
                if let j = lookup[Triangle(vertices,i)], !keep[j/3] { keep[j/3] = true }
                else { extra.append(contentsOf: vertices[i..<i+3]) }
            }
            var remove = [Int]()
            for (i,same) in keep.enumerated() where !same {
                if let n = remove.last, remove[remove.count-2]+n == i*3 { remove[remove.count-1] += 3 }
                else { remove += [i*3,3] }
            }
            changes[key, default: [:]][option] = Change(remove: remove, offset: bytes.count,
                count: extra.count, load: rider && key != "aeroSocks" ? nil : Load(kit))
            if !extra.isEmpty {
                let taggedVertices = tagged(kit,extra,render:mesh)
                append(taggedVertices, to:&bytes)
            }
        }
        for f in fields {
            for option in f.options {
                let kit = try DesignCatalog.applying([f.key:option], to:stock)
                record(f.key,option,kit)
            }
        }
        // The native mesh omits the eyes under opaque lenses. Replace
        // glasses, eyes and brows together to avoid drawing two pairs.
        if rider {
            let eyes = fields.first { $0.key == "eyeStyle" }!.options
            let brows = fields.first { $0.key == "browStyle" }!.options
            for lens in ["None", "Round"] {
                for eye in [""] + eyes {
                    for brow in [""] + brows {
                        let values = ["glasses":lens, "eyeStyle":eye, "browStyle":brow].filter { !$0.value.isEmpty }
                        let kit = try DesignCatalog.applying(values, to:stock)
                        record("eyewear", [lens,eye,brow].joined(separator:"/"), kit)
                    }
                }
            }
        } else {
            for reward in CatalogueBike.allCases where reward.spec.base == stock.model {
                var kit = stock
                kit.select(reward)
                record("catalogueBike",reward.rawValue,kit)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try encoder.encode(changes)
        var data = Data()
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { data.append(contentsOf:$0) }
        data.append(json)
        data.append(bytes)
        try data.write(to:url)
    }

    static let riderChoices = (DesignCatalog.base[0]+DesignCatalog.base[1]+DesignCatalog.jerseyFields+DesignCatalog.riderFields+DesignCatalog.buildFields.filter { $0.key == "aeroSocks" }).filter {
        $0.kind == .choice && !["jersey","helmet","socks","shorts","skin","cigarette","printPlacement","printPanel"].contains($0.key)
    }
    static let bikeChoices = (DesignCatalog.base[2]+DesignCatalog.buildFields).filter {
        $0.kind == .choice && !["clubBike","catalogueBike","bonusBike","frame","wheels","aeroSocks"].contains($0.key)
    }

    struct Catalog: Encodable {
        var circuitLicenses = [String]()
        let rigs = ClubBike.allCases.map(Rig.init)
        let unlocks = (1...100).map { RiderKit.unlocks(at:$0) }
        let rewardBikes = CatalogueBike.allCases.map(RewardBike.init)
        let riderChoices = RideAssets.riderChoices.map(StyleField.init)
        let bikeChoices = RideAssets.bikeChoices.map(StyleField.init)

        let colors = RideAssets.swatches
        var builds = [Build]()
        let finishes = RiderKit.Finish.allCases.map { ["name":$0.rawValue,"color":String(format:"#%06x",$0.rgb),"level":String($0.level)] }

        var awards = [Award]()
        var worlds = [Course]()
        // Use the native solver for every bike and size so hands and feet
        // stay planted on the contact points through the full pedal cycle.
        let fits = [[178, 75], [160, 56], [168, 77], [180, 98], [193, 88]]
        let bikes = ClubBike.allCases.map { ["id": $0.id, "name": $0.name, "paint": String(format: "#%06x", $0.paint)] }
        let training = WorkoutLibrary.sessions.map(Training.init)
        let winter = WinterPlan.sessions.map(Training.init)
        let phases = WinterPlan.phases
        var plans = Workout.presets.map { Plan($0.name, $0.blocks) }
    }

    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        var catalog = Catalog()
        catalog.circuitLicenses = try ["Layouts-LICENSE.md","Surroundings-LICENSE.md","Nordschleife-LICENSE.md"].map {
            try String(contentsOf: RealResources.url($0,in:"GrandPrix"),encoding:.utf8)
        }
        let progression = Progression(rider: Rider(), history: [])
        catalog.awards = (progression.badges + progression.challenges).map(Award.init)
        for ramp in RampProtocol.allCases {
            catalog.plans.append(Plan("Ramp test · " + ramp.rawValue, ramp.blocks, test: true))
        }
        catalog.plans.append(Plan(Mode.twenty.rawValue, Mode.twenty.plan(.sweetSpot), test: true))
        precondition(ClubBike.allCases.count == 14)
        var reference = RiderKit()
        reference.select(ClubBike.allCases[0])
        try stylePack(reference, fields:riderChoices, rider:true, to:output.appendingPathComponent("rider"))
        for (index, bike) in ClubBike.allCases.enumerated() {
            var stock = RiderKit()
            stock.select(bike)
            try stylePack(stock, fields:bikeChoices, rider:false,
                          to:output.appendingPathComponent(String(format:"style-%02d",index)))
            var build = try parts(bike, index: index, to: output)
            for (fit, measurements) in catalog.fits.enumerated() {
                let body = RiderBody(height: Double(measurements[0]), weight: Double(measurements[1]))
                build.ranges.append(try export(bike, index: index, fit: fit, body: body, to: output))
            }
            catalog.builds.append(build)
        }
        var first = 0
        for (index, world) in RideWorld.allCases.enumerated() {
            var course = Course(id: world.id, name: world.name, theme: world.scenery.rawValue,
                                group: world.routeGroup.rawValue, flat: world.isFlat, straight: world.isStraight,
                                length: Int(world.length), ascent: world.ascent, first: first,
                                sprintStart: world.sprintStart, sprintEnd: world.sprintEnd)
            course.circuit = try export(world, index: index, first: first, to: output)
            if let circuit = world.circuit {
                course.credit = circuit.ring != nil ? circuit.credit : "© OpenStreetMap contributors · Mapzen · julesr0y · bacinger"
            }
            catalog.worlds.append(course)
            if course.circuit == nil { first += course.length / Coast.block }
        }
        // The website and offline packagers allow exactly these asset ranges.
        precondition(first == 3004 && catalog.worlds.count == 186)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(catalog).write(to: output.appendingPathComponent("rides.json"))
    }

    private static func export(_ world: RideWorld, index: Int, first: Int, to output: URL) throws -> Circuit? {
        let length = Int(world.length)
        var vertices = Coast.horizon(world: world).vertices
        var circuit: Circuit?
        if let c = world.circuit {
            // A circuit is a single download. Rendering nearby sections by
            // location keeps infields, switchbacks and overpasses together.
            var ranges = [vertices.count]
            for i in 0..<c.sections {
                vertices += Coast.segment(i, world: world).0.vertices
                ranges.append(vertices.count)
            }
            circuit = Circuit(c,ranges)
        } else {
            precondition(length % Coast.block == 0 && Coast.block == 100)
            for i in 0..<(length / Coast.block) {
                let block = Coast.segment(i, world: world).0.vertices
                var bytes = Data()
                append(block, to: &bytes)
                try bytes.write(to: output.appendingPathComponent(String(format: "road-%03d", first + i)))
            }
        }

        // One sample per metre. The renderer interpolates between samples.
        var route = [Float]()
        for meter in 0...length {
            let r = world.sample(Float(meter))
            let p = world.riderPosition(r)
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
        print("\(world.name) · \(length) m · \(vertices.count / 3) resident triangles")
        return circuit
    }

    private static func export(_ bike: ClubBike, index: Int, fit: Int, body: RiderBody, to output: URL) throws -> [Int] {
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

        let original = Cyclist.mesh(kit: kit, body: body).vertices
        let gear = equipment(kit, body)
        var start = 0
        if let first = gear.first {
            start = original.indices.first { i in
                Point(original[i]) == Point(first) && i + gear.count <= original.count &&
                    zip(original[i...],gear).allSatisfy { Point($0) == Point($1) }
            }!
        }
        let vertices = tagged(kit, original) { Cyclist.mesh(kit: $0, body: body).vertices }
        try write("OBK1", phases, bike.fit.wheelRadius.bitPattern, [matrices], vertices,
                  to: output.appendingPathComponent(String(format: fit == 0 ? "bike-%02d" : "fit-\(fit)-%02d", index)))
        return [start,gear.count]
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
        #if _endian(little)
        // The native packed Metal vertex is also the WebGL wire layout.
        precondition(MemoryLayout<WorldVertex>.stride == 20 &&
                     MemoryLayout<WorldVertex>.offset(of: \.rgb) == 12 &&
                     MemoryLayout<WorldVertex>.offset(of: \.normal) == 16)
        precondition(vertices.allSatisfy { (0..<36).contains($0.normal.w) })
        vertices.withUnsafeBytes { data.append(contentsOf:$0) }
        #else
        data.reserveCapacity(data.count + vertices.count * 20)
        for v in vertices {
            precondition((0..<36).contains(v.normal.w))
            for word in [v.x.bitPattern, v.y.bitPattern, v.z.bitPattern, v.rgb] {
                withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
            }
            for axis in 0..<4 { data.append(UInt8(bitPattern: v.normal[axis])) }
        }
        #endif
    }
}

#if DEBUG && os(macOS)
import XCTest
import simd
import Darwin
@testable import OpenZwift

final class RidgeRideTests: XCTestCase {
    private func field<T>(_ type: T.Type, _ data: Data, _ offset: Int) -> T {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) }
    }

    func testUniformClosedRoadMatchesPhysics() throws {
        let track = try ValSerra.track()
        XCTAssertTrue(track.isLoop)
        XCTAssertEqual(track.samples.first, track.samples.last)
        XCTAssertEqual(track.grade(at: 0), track.grade(at: track.length), accuracy: 1e-8)
        XCTAssertTrue((3200...3300).contains(track.length))
        XCTAssertTrue((40...55).contains(track.ascent))
        let data = ValSerra.course(track)
        XCTAssertEqual(data.prefix(4), Data("RTE1".utf8))
        let count = Int(field(UInt32.self, data, 4))
        XCTAssertEqual(data.count, 12 + count * 12)
        XCTAssertEqual(field(Float.self, data, 8), Float(track.length))
        func point(_ i: Int) -> V3 {
            let at = 12 + (i + count) % count * 12
            return V3(field(Float.self, data, at), field(Float.self, data, at+4), field(Float.self, data, at+8))
        }

        let spacing = track.length / Double(count)
        var steepest = 0.0
        for i in 0..<count {
            let a = point(i-1), p = point(i), b = point(i+1)
            let at = Double(i)*spacing
            XCTAssertEqual(distance(p, b), Float(spacing), accuracy: 0.003)
            XCTAssertLessThan(length(b - 2*p + a), 0.15) // Smooth even through the seam.
            XCTAssertEqual(Double(p.z), track.elevation(at: at), accuracy: 0.001)
            let grade = track.roadProfile(at: at).grade
            XCTAssertEqual(Double(b.z - a.z) * 50 / spacing, grade, accuracy: 0.05)
            steepest = max(steepest, grade)
        }
        XCTAssertTrue((5...7).contains(steepest))
    }

    func testOneDetailedRigWithHelmetAndSwappableFace() throws {
        XCTAssertEqual(ValSerra.kit.model, .terraRace)
        XCTAssertEqual(ValSerra.kit.designValue("guards"), "None")
        XCTAssertEqual(ValSerra.kit.crankLength, 0.165)
        XCTAssertEqual(ValSerra.kit.designerTyre?.width, 0.044)
        XCTAssertEqual(BikePhysics(kit: ValSerra.kit).mass, 8.8)
        let data = try ValSerra.rig()
        XCTAssertEqual(data.prefix(4), Data("RIG1".utf8))
        let count = Int(field(UInt32.self, data, 4))
        let bike = Int(field(UInt32.self, data, 8))
        XCTAssertEqual(data.count, 12 + count * 20)
        XCTAssertGreaterThan(bike / 3, 60_000)
        XCTAssertGreaterThan((count-bike) / 3, 20_000)
        var face = 0, helmet = 0, lens = 0
        for i in stride(from: bike, to: count, by: 3) {
            let v = field(WorldVertex.self, data, 12 + 20*i)
            guard v.normal.w == 15 else { continue }
            if v.rgb & 0x02000000 != 0 { face += 1 }
            if v.rgb & 0x80000000 != 0 { helmet += 1 }
            if v.rgb & 0x20000000 != 0 { lens += 1 }
        }
        XCTAssertGreaterThan(face, 100)
        XCTAssertGreaterThan(helmet, 100)
        XCTAssertGreaterThan(lens, 100)
    }

    func testRideCommandsPoseAndOdometer() throws {
        let track = try ValSerra.track()
        var session = RidgeRide(track: track, sensors: false)
        session.command(2)
        XCTAssertEqual(session.effort, 25)
        for i in 1...100 {
            session.advance(seconds: 0.1, now: Double(i)/10)
        }
        let moving = try session.frame()
        XCTAssertEqual(moving.prefix(4), Data("RID1".utf8))
        XCTAssertEqual(moving.count, 488)
        XCTAssertEqual(field(Float.self, moving, 4), Float(session.ride.distance))
        XCTAssertEqual(field(Float.self, moving, 12), Float(session.ride.grade / 100))
        XCTAssertGreaterThan(field(Float.self, moving, 20), 0)
        session.command(4)
        session.advance(seconds: 1, now: 11)
        let hold = try session.frame()
        XCTAssertEqual(field(UInt32.self, hold, 36), 1)
        XCTAssertEqual(field(Float.self, hold, 8), 0)
        XCTAssertEqual(hold.suffix(448), moving.suffix(448))
        XCTAssertEqual(session.ride.elapsed, 10, accuracy: 0.0001)
        session.command(4)
        session.command(5)
        session.advance(seconds: 0.1, now: 11.1)
        let coast = try session.frame()
        XCTAssertEqual(session.ride.watts, 0)
        XCTAssertGreaterThan(session.ride.speed, 0)
        XCTAssertNotEqual(coast.suffix(448), hold.suffix(448))
        session.command(3)
        XCTAssertFalse(session.coasting)
        for i in 1...900 where session.laps == 0 {
            session.advance(seconds: 1, now: 11.1 + Double(i))
        }
        XCTAssertEqual(session.laps, 1)
        XCTAssertGreaterThan(session.ride.speed, 0)
        XCTAssertEqual(session.distance, session.ride.distance + track.length)
        XCTAssertEqual(session.ride.ascent, Double(track.ascent), accuracy: 1)
        session.command(6)
        XCTAssertEqual(session.distance, 0)
        XCTAssertEqual(session.ride.elapsed, 0)
    }

    func testFilmFramesOnlyMoveOnRequest() throws {
        var session = RidgeRide(track: try ValSerra.track(), sensors: false)
        session.advance(seconds: 10, now: 10)
        var other = session
        for i in 0...30 {
            let frame = try session.frame()
            XCTAssertEqual(field(UInt32.self, frame, 36), UInt32(i) << 8)
            XCTAssertEqual(session.ride.elapsed, 10 + Double(i) / 30, accuracy: 1e-8)
            XCTAssertEqual(try session.frame(), frame)
            XCTAssertEqual(try other.frame(), frame)
            session.nextFilmFrame()
            other.nextFilmFrame()
        }
    }

    func testSensorsNeverSubstituteDemoPower() throws {
        var session = RidgeRide(track: try ValSerra.track(), sensors: true)
        session.command(2)
        session.command(5)
        XCTAssertFalse(session.coasting)
        XCTAssertEqual(session.effort, 0)
        session.advance(seconds: 1, now: 1)
        XCTAssertEqual(field(UInt32.self, try session.frame(), 36), 6)
        XCTAssertEqual(session.distance, 0)
        let sample = SensorSample(watts: 268, rpm: 94, bpm: 132)
        session.advance(seconds: 0.1, now: 1.1, sample: sample)
        let active = try session.frame()
        XCTAssertEqual(field(UInt32.self, active, 36), 2)
        XCTAssertEqual(field(Float.self, active, 16), 268)
        XCTAssertEqual(field(Float.self, active, 20), 94)
        XCTAssertEqual(field(Float.self, active, 28), 132)
        let distance = session.distance
        session.advance(seconds: 1, now: 2.1)
        XCTAssertTrue(session.waiting)
        XCTAssertEqual(session.distance, distance)
        XCTAssertEqual(field(Float.self, try session.frame(), 16), 0)
    }

    func testPrivateChannelDeliversCommandsAndDropsBacklog() throws {
        let channel = try RidgeChannel()
        let frame = try RidgeRide(track: ValSerra.track(), sensors: false).frame()
        XCTAssertTrue(channel.publish(frame))
        XCTAssertEqual(channel.input.readData(ofLength: frame.count), frame)
        var pause: UInt8 = 4
        XCTAssertEqual(send(channel.input.fileDescriptor, &pause, 1, MSG_DONTWAIT), 1)
        XCTAssertEqual(channel.reply(), pause)
        XCTAssertNil(channel.reply())
        XCTAssertTrue((0..<4096).contains { _ in !channel.publish(frame) })
    }
}
#endif

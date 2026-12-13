import XCTest
@testable import OpenZwift

final class RealRideTests: XCTestCase {
    private let sample = SensorSample(watts:193,rpm:89,bpm:140)
    private func track() throws -> RealTrack {
        try RealTrack(name:"North",coordinates:[
            .init(latitude:53.55,longitude:10,elevation:9),
            .init(latitude:53.57,longitude:10,elevation:9)
        ])
    }
    private func wind(_ from: Double, speed:Double = 6, rain:Double = 0) -> RideWeather {
        .init(time:Date(),temperature:15,pressure:1013,precipitation:rain,clouds:20,wind:speed,from:from,code:0,daylight:true)
    }

    func testRealWindFollowsRoadAndAffectsShiftingButNeverERGOrRecovery() throws {
        let t = try track()
        var head = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(t))
        var tail = head, calm = head, cross = head, wet = head
        head.weather = wind(0)
        tail.weather = wind(180)
        cross.weather = wind(90)
        wet.weather = wind(270,speed:0,rain:1.2)
        XCTAssertEqual(head.heading,0,accuracy:0.001)
        XCTAssertEqual(head.weather!.components(heading:head.heading).head,6,accuracy:0.01)
        var reverse = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(try t.reversed()))
        reverse.weather = wind(0)
        for _ in 0..<90 {
            head.advance(seconds:1,sample:sample)
            tail.advance(seconds:1,sample:sample)
            cross.advance(seconds:1,sample:sample)
            calm.advance(seconds:1,sample:sample)
            wet.advance(seconds:1,sample:sample)
            reverse.advance(seconds:1,sample:sample)
        }
        XCTAssertLessThan(head.distance,cross.distance)
        XCTAssertLessThan(cross.distance,calm.distance)
        XCTAssertLessThan(wet.distance,calm.distance)
        XCTAssertGreaterThan(tail.distance,calm.distance)
        XCTAssertEqual(reverse.distance,tail.distance,accuracy:0.05)
        XCTAssertGreaterThan(head.simulationGrade,head.grade)
        XCTAssertLessThan(tail.simulationGrade,tail.grade)
        XCTAssertLessThanOrEqual(head.simulationGrade-head.grade,2.5)
        head.gear = 1
        XCTAssertEqual(TrainerControl.Target.road(gradePercent:head.simulationGrade,gear:head.gear),.easy)
        var erg = Ride(rider:Rider(),source:.bluetooth,mode:.workout,world:.real(t))
        let target = erg.target
        erg.weather = wind(0,speed:32)
        erg.advance(seconds:20,sample:sample)
        XCTAssertEqual(erg.target,target)
        XCTAssertEqual(erg.simulationGrade,erg.grade)
        var idle = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(t))
        idle.weather = wind(180,speed:22)
        idle.advance(seconds:40,sample:SensorSample(watts:0,rpm:0))
        XCTAssertEqual(idle.distance,0,accuracy:0.001)
    }

    func testRejectsMissingInvalidAndStaleForecast() throws {
        let now = Date(timeIntervalSince1970:1_797_183_000)
        let json = """
        {"current":{"time":1797183000,"temperature_2m":1.3,"precipitation":0.1,"weather_code":71,"cloud_cover":95,"surface_pressure":1006.4,"wind_speed_10m":2.19,"wind_direction_10m":43,"is_day":0}}
        """
        let data = Data(json.utf8)
        let weather = try RideWeather.decode(data,now:now)
        XCTAssertTrue(weather.snow)
        XCTAssertEqual(weather.compass,"NE")
        XCTAssertFalse(weather.daylight)
        XCTAssertEqual(weather.wind,2.19)
        XCTAssertThrowsError(try RideWeather.decode(data,now:now.addingTimeInterval(3601)))
        XCTAssertThrowsError(try RideWeather.decode(Data("{}".utf8),now:now))
        XCTAssertThrowsError(try RideWeather.decode(Data(json.replacingOccurrences(of:"2.19",with:"-5").utf8),now:now))
    }

    func testOnePassFinishAndSummarySurviveWithoutGeometry() throws {
        let t = try track()
        for mode: Mode in [.free,.workout] {
            var r = Ride(rider:Rider(),source:.bluetooth,mode:mode,world:.real(t))
            r.advance(seconds:500,sample:sample)
            XCTAssertTrue(r.finished)
            XCTAssertEqual(r.distance,t.length)
            XCTAssertEqual(r.lapDistance,t.length)
            XCTAssertEqual(r.lap,0)
            XCTAssertEqual(r.sprint.attempts,0)
            XCTAssertNil(r.previousLap)
            let first = r.elapsed
            r.advance(seconds:300,sample:sample)
            XCTAssertEqual(r.elapsed,first)
            let summary = r.summary
            XCTAssertFalse(summary.workoutCompleted == true)
            XCTAssertEqual(summary.courseName,t.name)
            let data = try JSONEncoder().encode(summary)
            let restored = try JSONDecoder().decode(RideSummary.self,from:data)
            XCTAssertEqual(restored.courseID,r.world.rawValue)
            XCTAssertEqual(restored.routeLength,t.length)
            XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("latitude"))
            XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("samples"))
        }
    }

    func testWorldCompatibilityAndOfflineSample() async throws {
        for world in RideWorld.allCases {
            let data = try JSONEncoder().encode(world)
            XCTAssertEqual(try JSONDecoder().decode(String.self,from:data),world.rawValue)
            XCTAssertEqual(try JSONDecoder().decode(RideWorld.self,from:data),world)
        }
        let missing = Data("\"gpx-00000\"".utf8)
        XCTAssertEqual(try JSONDecoder().decode(RideWorld.self,from:missing),.azure)
        let sample = try await RealResources.read(RealResources.url("Hamburg.gpx"),online:false)
        XCTAssertTrue((8000...8600).contains(sample.length))
        XCTAssertGreaterThan(sample.ascent,10)
        XCTAssertTrue(FileManager.default.fileExists(atPath:RealResources.url("Land.json").path))
        let world = RideWorld.real(sample)
        XCTAssertEqual(world.sample(0).p,sample.sample(0).p)
        let (road,_) = Coast.segment(0,world:world)
        XCTAssertFalse(road.vertices.isEmpty)
        XCTAssertTrue(road.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    @MainActor
    func testOfflineGPXRideKeepsTrafficWhenChangingCamera() throws {
        let game = Game(previewOnly: true)
        game.chooseWorld(.real(try track()))
        game.setTraffic(true)
        game.start()
        game.advancePreview(seconds: TrafficFlow.demoDelay + 1)
        let car = try XCTUnwrap(game.ride.traffic.pass)
        let distance = game.ride.routeDistance
        XCTAssertEqual(game.camera, 0)
        game.nextCamera()
        XCTAssertEqual(game.camera, 1)
        XCTAssertEqual(game.ride.traffic.pass?.id, car.id)
        XCTAssertEqual(game.ride.routeDistance, distance)
        XCTAssertFalse(game.liveEarth)
    }

    @MainActor
    func testPerSessionPrivacyAndRouteSelection() throws {
        let t = try track()
        let game = Game(previewOnly:true)
        XCTAssertFalse(game.liveEarth)
        game.chooseWorld(.real(t))
        XCTAssertEqual(game.world.track,t)
        game.online.shareLocation = true
        game.chooseWorld(.real(try t.reversed()))
        XCTAssertFalse(game.online.shareLocation)
        game.liveEarth = true
        game.saveRider(Rider(name:"Friend"))
        XCTAssertFalse(game.liveEarth)
        game.chooseWorld(.real(t))
        game.forgetRoute(t)
        XCTAssertNil(game.world.track)
        XCTAssertNil(game.ride.world.track)
        XCTAssertFalse(game.library.riders.contains { $0.preferredWorld?.track == t })
    }
}

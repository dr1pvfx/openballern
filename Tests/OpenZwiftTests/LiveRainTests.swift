import XCTest
@testable import OpenZwift

final class LiveRainTests: XCTestCase {
    private func conditions(_ mm: Double, code: Int = 0, wind: Double = 0) -> RideWeather {
        .init(time:Date(), temperature:15, pressure:1013, precipitation:mm,
              clouds:75, wind:wind, from:90, code:code, daylight:true)
    }

    private func route() throws -> RealTrack {
        try RealTrack(name:"Flat",coordinates:[
            .init(latitude:53.55,longitude:10,elevation:9),
            .init(latitude:53.58,longitude:10,elevation:9)
        ])
    }

    func testSamePowerSlowsWithIncreasingRainAndPreservesCalibration() throws {
        let track = try route()
        let rider = Rider(weight:75, speedSettings:SpeedSettings(bikeKg:10,cda:0.32,crr:0.004))
        var previousSpeed = Double.infinity
        var previousDistance = Double.infinity
        for amount in [0.0,0.1,1.0,3.0] {
            var ride = Ride(rider:rider,source:.bluetooth,mode:.free,world:.real(track))
            ride.weather = conditions(amount)
            let sample = SensorSample(watts:200,rpm:90)
            for _ in 0..<120 { ride.advance(seconds:1,sample:sample) }
            XCTAssertEqual(ride.watts,200)
            XCTAssertEqual(ride.grade,0,accuracy:0.001)
            XCTAssertLessThan(ride.speed,previousSpeed)
            XCTAssertLessThan(ride.distance,previousDistance)
            previousDistance = ride.distance
            previousSpeed = ride.speed
            let road = ride.roadLoad(at:ride.routeDistance)
            let normal = 85.0 * 9.80665
            XCTAssertEqual(road.rolling-road.wetRolling,normal*0.004,accuracy:1e-8)
            XCTAssertEqual(road.wetRolling,normal*road.air.wetCrr,accuracy:1e-8)
            XCTAssertEqual(ride.roadLoad(at:0,draftReduction:0.22).rolling,road.rolling,accuracy:1e-8)
            ride.weather = nil
            XCTAssertEqual(ride.roadLoad(at:0).wetRolling,0)
        }
    }

    func testWetGripWorksInFreeRoamAndKeepsTrainerTargetsSeparate() throws {
        let track = try RealTrack(roam:.init(name:"North",latitude:53.55,longitude:10,bearing:0))
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(track))
        let street = RealMapFeature(layer:"transportation",kind:2,tags:["class":"minor"],
                                    paths:[[.init(0,-500),.init(0,500)]])
        let map = try XCTUnwrap(RealSceneryMesh.build(track:track,distance:0,features:[street],tiles:[:],
                                                      mapped:true,partial:false,revision:1,roam:ride.roam?.pose))
        ride.installScenery(map)
        XCTAssertEqual(ride.roam?.ready,true)
        ride.speed = 8
        ride.weather = conditions(0)
        var dryRide = ride
        let dry = ride.roadLoad(at:0)
        ride.weather = conditions(0.1)
        let light = ride.roadLoad(at:0)
        let grade = ride.simulationGrade
        ride.weather = conditions(3)
        let heavy = ride.roadLoad(at:0)
        XCTAssertLessThan(heavy.traction,dry.traction)
        XCTAssertLessThan(heavy.step(speed:8,wheelWatts:200,seconds:0.2).speed,
                          light.step(speed:8,wheelWatts:200,seconds:0.2).speed)
        XCTAssertEqual(ride.simulationGrade,grade)
        let input = SensorSample(watts:200,rpm:85)
        dryRide.advance(seconds:10,sample:input)
        ride.advance(seconds:10,sample:input)
        XCTAssertGreaterThan(ride.distance,0)
        XCTAssertLessThan(ride.distance,dryRide.distance)
        XCTAssertLessThan(ride.speed,dryRide.speed)
        ride.gear = 1
        XCTAssertEqual(ride.simulationGrade,ride.grade,accuracy:0.001)
        ride.toggleFreeERG()
        let target = try XCTUnwrap(ride.target)
        ride.weather = nil
        XCTAssertEqual(ride.target,target)
    }

    func testClearingShowerRestoresDrySpeedAndRollingResistanceDuringARide() throws {
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(try route()))
        let input = SensorSample(watts:200,rpm:85)
        func wetResistance() -> Double {
            ride.roadLoad(at:ride.routeDistance).wetRolling
        }
        ride.weather = conditions(0)
        let drySpeed = ride.physics.steadySpeed(watts:200,grade:0,air:ride.roadLoad(at:0).air)
        ride.speed = drySpeed
        XCTAssertEqual(wetResistance(),0)
        ride.weather = conditions(0.1)
        let light = wetResistance()
        XCTAssertGreaterThan(light,0)
        ride.weather = conditions(3)
        XCTAssertGreaterThan(wetResistance(),light)
        for _ in 0..<90 { ride.advance(seconds:1,sample:input) }
        XCTAssertLessThan(ride.speed,drySpeed)
        ride.weather = conditions(0)
        XCTAssertEqual(wetResistance(),0)
        XCTAssertNil(PrecipitationField(ride:ride,sideView:false))
        let beforeRecovery = ride.speed
        ride.advance(seconds:1,sample:input)
        XCTAssertGreaterThan(ride.speed,beforeRecovery)
        XCTAssertLessThan(ride.speed,drySpeed)
        for _ in 0..<120 { ride.advance(seconds:1,sample:input) }
        XCTAssertEqual(ride.speed,drySpeed,accuracy:0.001)
    }

    func testCurrentIntervalTraceRainAndSnow() throws {
        let now = Date(timeIntervalSince1970:1_797_183_000)
        func decoded(_ mm: Double, _ interval: Int) throws -> RideWeather {
            let json = """
            {"current":{"time":1797183000,"interval":\(interval),"temperature_2m":12,"precipitation":\(mm),"weather_code":61,
             "cloud_cover":80,"surface_pressure":1013,"wind_speed_10m":0,"wind_direction_10m":0,"is_day":1}}
            """
            return try .decode(Data(json.utf8),now:now)
        }
        let trace = try decoded(0,900)
        XCTAssertEqual(conditions(0).wetRollingResistance,0)
        XCTAssertGreaterThan(trace.wetRollingResistance,0)
        XCTAssertLessThanOrEqual(trace.wetRollingResistance,try decoded(0.01,900).wetRollingResistance)
        XCTAssertEqual(try decoded(0.5,900).millimetersPerHour,2)
        XCTAssertEqual(try decoded(0.5,900).precipitationIntensity,try decoded(2,3600).precipitationIntensity)
        XCTAssertThrowsError(try decoded(1,0))
        XCTAssertEqual(conditions(500).precipitationIntensity,1)
        XCTAssertLessThan(conditions(500).wetRollingResistance,conditions(1,code:71).wetRollingResistance)
        XCTAssertEqual(conditions(0,code:45).precipitationIntensity,0)
    }

    func testFieldRespondsToWindSpeedAndRainAtBoundedCost() throws {
        var ride = Ride(rider:Rider(),source:.demo,mode:.free,world:.real(try route()))
        let size = CGSize(width:1280,height:720)
        XCTAssertNil(PrecipitationField(ride:ride,sideView:false))
        ride.weather = conditions(0)
        XCTAssertNil(PrecipitationField(ride:ride,sideView:false))
        ride.weather = conditions(0.1,wind:6)
        let drizzle = try XCTUnwrap(PrecipitationField(ride:ride,sideView:false))
        XCTAssertLessThan(drizzle.drift,0)
        ride.speed = 10
        ride.weather = conditions(3)
        let rain = try XCTUnwrap(PrecipitationField(ride:ride,sideView:false))
        XCTAssertGreaterThan(rain.approach,drizzle.approach)
        XCTAssertGreaterThan(rain.count(in:size),drizzle.count(in:size))
        XCTAssertLessThanOrEqual(rain.count(in:.init(width:5120,height:2880)),720)
        XCTAssertLessThan(try XCTUnwrap(PrecipitationField(ride:ride,sideView:true)).drift,0)
        let time = 800_000_000.0
        let a = rain.drop(5,at:time,in:size)
        let b = rain.drop(5,at:time+1.0/30,in:size)
        XCTAssertNotEqual(a.start,b.start)
        XCTAssertGreaterThan(a.end.y,a.start.y+5)
        ride.weather = conditions(1,code:71)
        let flake = try XCTUnwrap(PrecipitationField(ride:ride,sideView:false)).drop(5,at:time,in:size)
        XCTAssertLessThan(flake.end.y-flake.start.y,2)
    }

    @MainActor
    func testOptOutClearsBothEffectsWithoutCoveringDesktop() throws {
        let track = try route()
        let game = Game(previewOnly:true)
        game.chooseWorld(.real(track))
        game.liveEarth = true
        game.weatherSettings.mode = .live
        var ride = Ride(rider:Rider(),source:.demo,mode:.free,world:.real(track))
        ride.weather = conditions(0,code:61)
        game.showPreviewRide(ride)
        game.minimal = true
        XCTAssertNotNil(game.visiblePrecipitation)
        game.desktopActive = true
        XCTAssertNil(game.visiblePrecipitation)
        game.desktopActive = false
        game.weatherSettings.mode = .off
        XCTAssertTrue(game.liveEarth)
        XCTAssertNil(game.ride.weather)
        XCTAssertNil(game.visiblePrecipitation)
        XCTAssertEqual(game.ride.roadLoad(at:0).wetRolling,0)
        game.weatherSettings.mode = .live
        XCTAssertNil(game.visiblePrecipitation)
        game.showPreviewRide(ride)
        XCTAssertNotNil(game.visiblePrecipitation)
        game.liveEarth = false
        XCTAssertNotNil(game.visiblePrecipitation)
        game.weatherSettings.mode = .off
        XCTAssertNil(game.ride.weather)
        XCTAssertNil(game.visiblePrecipitation)
        XCTAssertEqual(game.ride.roadLoad(at:0).wetRolling,0)
        var virtual = Ride(rider:Rider(),source:.demo,mode:.free,world:.azure)
        virtual.weather = conditions(2)
        XCTAssertNil(PrecipitationField(ride:virtual,sideView:false))
        XCTAssertEqual(virtual.roadLoad(at:0).wetRolling,0)
    }
}

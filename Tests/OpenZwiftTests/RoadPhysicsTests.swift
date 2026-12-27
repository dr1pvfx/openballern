import XCTest
@testable import OpenZwift

final class RoadPhysicsTests: XCTestCase {
    let reference = SpeedSettings(bikeKg:9, cda:0.32, crr:0.004)
    let sample = SensorSample(watts:200,rpm:85,bpm:120)

    private func flat(_ altitude:Double = 0) throws -> RideWorld {
        .real(try RealTrack(name:"Level",coordinates:[
            .init(latitude:53,longitude:10,elevation:altitude),
            .init(latitude:53.16,longitude:10,elevation:altitude)
        ]))
    }

    private func air(_ head:Double = 0, _ cross:Double = 0) -> RoadAir {
        RoadAir(density:1.225,head:head,cross:cross)
    }

    func testIndependentSteadyStateSolutionsAndConvergenceFromRest() {
        let model = SpeedModel(rider:Rider(speedSettings:reference),source:.bluetooth)
        // Independently solved P = v*(mg sinθ + mg Crr cosθ + Fdrag + Fbearings).
        // Each row is hub watts, percent grade, head/crosswind m/s, expected km/h.
        let cases: [(Double,Double,Double,Double,Double)] = [
            (150,0,0,0,30.617330), (200,0,0,0,34.136433), (250,0,0,0,37.081440),
            (200,5,0,0,15.011634), (200,-5,0,0,57.569111), (200,12,0,0,7.039777),
            (200,0,5,0,23.951749), (200,0,-5,0,46.250250), (200,0,0,5,32.756063),
            (0,-5,0,0,49.884431), (200,25,0,0,3.541969)
        ]
        for (power, grade, head, cross, expected) in cases {
            let wind = air(head,cross)
            let load = model.load(grade:grade,air:wind)
            let steady = model.steadySpeed(watts:power, grade:grade, air:wind)
            XCTAssertEqual(steady*3.6,expected,accuracy:0.00001)
            var v = 0.0
            for _ in 0..<3000 {
                v = load.step(speed:v,wheelWatts:power,seconds:0.1).speed
            }
            XCTAssertEqual(v*3.6,expected,accuracy:0.0005)
        }
    }

    func testPublishedRoadPowerExample() {
        // Martin et al. (1998) pp. 290–291. They use an axial speed and
        // yaw-specific drag area. Projecting the wind vector at constant
        // CdA adds ~1.4 W of aero power at this example's 7.7 degree yaw.
        let v = 8.36
        let road = RoadLoad(mass:90,rotatingMass:0.14/(0.311*0.311),grade:0.3,cda:0.2609,crr:0.0032,
                            air:RoadAir(density:1.2234,head:2.55,cross:1.47))
        XCTAssertEqual(road.gravity*v,22.1,accuracy:0.1)
        XCTAssertEqual(road.rolling*v,23.6,accuracy:0.1)
        XCTAssertEqual(road.bearings(at:v)*v,1.4,accuracy:0.1)
        XCTAssertEqual(road.drag(at:v)*v,158.8,accuracy:1.6)
        let acceleration = 0.5*road.inertialMass*(8.45*8.45-8.28*8.28)/56.42
        XCTAssertEqual(acceleration,2.3,accuracy:0.1)
        XCTAssertEqual((road.total(at:v)*v + acceleration)/0.976,213.3,accuracy:1.7)
    }

    func testMidpointConservesWorkAndUsesWheelInertiaOnlyForAcceleration() {
        let a = RoadLoad(mass:84,rotatingMass:1.8,grade:9,cda:0.32,crr:0.004,air:air(-4,3))
        let b = RoadLoad(mass:84,rotatingMass:0,grade:9,cda:0.32,crr:0.004,air:air(-4,3))
        XCTAssertEqual(a.total(at:7),b.total(at:7))
        let change = a.step(speed:7,wheelWatts:900,seconds:0.1)
        XCTAssertGreaterThan(b.step(speed:7,wheelWatts:900,seconds:0.1).speed,change.speed)
        let kinetic = a.inertialMass * (change.speed*change.speed - 49) / 2
        let work = a.total(at:change.meters/0.1)*change.meters
        XCTAssertEqual(kinetic + work,90,accuracy:1e-7)
        let stopping = a.step(speed:0.01,wheelWatts:0,seconds:0.1)
        XCTAssertEqual(stopping.speed,0)
        XCTAssertGreaterThan(stopping.meters,0)
        XCTAssertLessThan(stopping.meters,0.0005)
        XCTAssertEqual(a.step(speed:0,wheelWatts:0,seconds:0.1).meters,0)
    }

    func testCadenceAndWkgDoNotSetGroundSpeed() throws {
        let world = try flat()
        var slow = Ride(rider:Rider(speedSettings:reference),source:.bluetooth,mode:.free,world:world)
        var fast = slow
        var erg = Ride(rider:slow.rider,source:.bluetooth,mode:.workout,world:world)
        slow.gear = 1
        fast.gear = 24
        slow.advance(seconds:180,sample:SensorSample(watts:200,rpm:55))
        fast.advance(seconds:180,sample:SensorSample(watts:200,rpm:118))
        erg.advance(seconds:180,sample:sample)
        XCTAssertEqual(slow.distance,fast.distance)
        XCTAssertEqual(erg.distance,fast.distance)
        XCTAssertEqual(erg.speed*3.6,34.136433,accuracy:0.001)
        XCTAssertEqual(erg.points.last?.speed,erg.speed)
        var heavier = Ride(rider:Rider(weight:90,speedSettings:reference),source:.bluetooth,mode:.free,world:world)
        heavier.advance(seconds:180,sample:SensorSample(watts:240,rpm:85))
        XCTAssertGreaterThan(heavier.speed,fast.speed)
    }

    func testEquivalentFractionalTimestepsAndCoasting() throws {
        let world = try flat()
        var a = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:world)
        var b = a
        a.advance(seconds:60,sample:sample)
        for _ in 0..<3600 { b.advance(seconds:1.0/60,sample:sample) }
        XCTAssertEqual(a.distance,b.distance,accuracy:0.15)
        XCTAssertEqual(a.speed,b.speed,accuracy:0.001)
        let old = a.distance
        a.advance(seconds:8,sample:SensorSample(watts:0,rpm:0))
        XCTAssertGreaterThan(a.distance,old)
        XCTAssertLessThan(a.speed,b.speed)
        XCTAssertGreaterThan(a.speed,0)
        a.advance(seconds:200,sample:SensorSample(watts:0,rpm:0))
        XCTAssertEqual(a.speed,0)
    }

    func testTailwindDuringCoastingRainAndAltitude() throws {
        let world = try flat()
        var idle = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:world)
        let tail = RideWeather(time:Date(),temperature:20,pressure:980,precipitation:1,
                               clouds:90,wind:16,from:180,code:63,daylight:true)
        idle.weather = tail
        idle.advance(seconds:2,sample:SensorSample(watts:0,rpm:0))
        XCTAssertEqual(idle.distance,0)
        let load = idle.roadLoad(at:0)
        XCTAssertEqual(load.air.head,-12,accuracy:0.0001)
        XCTAssertLessThan(load.drag(at:4),0)
        let wetDraft = idle.roadLoad(at:0,draftReduction:0.22)
        XCTAssertEqual(wetDraft.rolling,load.rolling)
        XCTAssertEqual(wetDraft.gravity,load.gravity)
        XCTAssertEqual(wetDraft.drag(at:20),0.78*load.drag(at:20),accuracy:1e-8)
        XCTAssertEqual(RoadAir(elevation:1000,weather:tail,heading:0).density,tail.density)
        idle.weather = nil
        XCTAssertLessThan(idle.roadLoad(at:0).rolling,wetDraft.rolling)
        let mountain = Ride(rider:idle.rider,source:.bluetooth,mode:.free,world:try flat(2000))
        XCTAssertEqual(mountain.roadLoad(at:0).air.density,1.0065,accuracy:0.001)
        XCTAssertLessThan(mountain.roadLoad(at:0).drag(at:10),idle.roadLoad(at:0).drag(at:10))
    }

    func testLocalCalibrationAndPowerMeterAreAppliedOnce() throws {
        let legacy = try JSONDecoder().decode(Rider.self,from:JSONEncoder().encode(Rider()))
        XCTAssertNil(legacy.speedSettings)
        var draft = SpeedDraft()
        draft.bike = "9,00"
        draft.area = "0,32"
        draft.rolling = "0.004"
        XCTAssertEqual(draft.settings,reference)
        draft.position = .aero
        draft.surface = .loose
        let rider = Rider(speedSettings:draft.settings)
        XCTAssertEqual(try JSONDecoder().decode(Rider.self,from:JSONEncoder().encode(rider)),rider)
        let hub = SpeedModel(rider:rider,source:.bluetooth)
        XCTAssertEqual(hub.mass,84)
        XCTAssertEqual(hub.cda,0.32)
        XCTAssertEqual(hub.crr,0.004)
        XCTAssertEqual(hub.efficiency,1)
        draft.meter = .crank
        let pedal = SpeedModel(rider:Rider(speedSettings:draft.settings),source:.bluetooth)
        XCTAssertEqual(pedal.efficiency,0.975)
        XCTAssertEqual(hub.steadySpeed(watts:195,grade:0),pedal.steadySpeed(watts:200,grade:0))
        for bad in ["-3","0","NaN","0,34.0","9999"] {
            draft.area = bad
            XCTAssertFalse(draft.settings.valid)
            XCTAssertNotNil(draft.message)
        }
    }

    func testVirtualRacingTracksSoloFlatBenchmarksFromRest() throws {
        // Historical solo route averages, 183 cm, no drafting.
        // https://zwiftinsider.com/wkg-tests/
        let world = try flat()
        let benchmarks: [(Double, [Double])] = [(75, [31.2, 36, 40]), (100, [32.8, 38, 43])]
        for (kg, targets) in benchmarks {
            let rider = Rider(weight: kg, bodyProfile: BodyProfile(height: 183),
                              speedSettings: SpeedSettings(bikeKg: 9))
            for (wkg, target) in zip(2...4, targets) {
                var ride = Ride(rider: rider, source: .bluetooth, mode: .free, world: world)
                let watts = kg * Double(wkg)
                ride.advance(seconds: 240, sample: SensorSample(watts: Int(watts), rpm: 85))
                XCTAssertEqual(ride.physics.preset, .virtualRacing)
                XCTAssertEqual(ride.physics.crr, 0.004)
                XCTAssertEqual(ride.speed * 3.6, target, accuracy: 0.7)
                XCTAssertEqual(ride.physics.steadySpeed(watts: watts, grade: 0), ride.speed, accuracy: 0.0001)
            }
        }
    }

    func testMeasuredBuildMatchesBrowserVirtualRacingReference() throws {
        // Same bike and athlete as scripts/tests/ride-presets.mjs.
        let kit = try DesignCatalog.applying([
            "clubBike": "terraRace", "topTubeName": "@46mm/170mm/9000g",
            "frontWheel": "Auvren Track 30", "rearWheel": "Auvren Track 30"
        ], to: .starter)
        let rider = Rider(weight: 100, bodyProfile: BodyProfile(height: 183), kit: kit)
        let model = SpeedModel(rider: rider, source: .bluetooth)
        XCTAssertEqual(model.mass, 109)
        XCTAssertEqual(model.crr, 0.004)
        XCTAssertEqual(model.steadySpeed(watts: 200, grade: 0) * 3.6, 32.85972, accuracy: 0.00001)
    }

    func testPresetChangesEstimatesOnlyAndLeavesOffRoadTyresAlone() throws {
        var rider = Rider(weight: 90, bodyProfile: BodyProfile(height: 180), kit: .standard)
        let race = SpeedModel(rider: rider, source: .bluetooth)
        XCTAssertTrue(race.usesRacingTyres)
        let realistic = try XCTUnwrap(RideSetupPreview(rider, source: .bluetooth, preset: .realistic))
        let bike = BikePhysics(kit: .standard)
        XCTAssertEqual(realistic.model.crr, bike.rolling(on: .paved))
        XCTAssertGreaterThan(realistic.model.crr, race.crr)
        XCTAssertGreaterThan(realistic.model.cda, race.cda)
        XCTAssertEqual(realistic.model.mass, race.mass)
        XCTAssertEqual(realistic.model.rotatingMass, race.rotatingMass)
        XCTAssertEqual(realistic.equipped.preset, .virtualRacing)
        XCTAssertLessThan(RideSetupComparison(realistic, kmh: 30, grade: 0).wattsSaved, 0)
        for preset in SpeedPreset.allCases {
            rider.speedPreset = preset
            for surface in [RoadSurface.hardpack, .loose] {
                rider.speedSettings = SpeedSettings(surface: surface)
                let model = SpeedModel(rider: rider, source: .bluetooth)
                XCTAssertFalse(model.usesRacingTyres)
                XCTAssertEqual(model.crr, bike.rolling(on: surface))
            }
            rider.speedSettings = SpeedSettings(meter: .crank, bikeKg: 9, cda: 0.27, crr: 0.005)
            let calibrated = SpeedModel(rider: rider, source: .bluetooth)
            XCTAssertEqual(calibrated.cda, 0.27)
            XCTAssertEqual(calibrated.crr, 0.005)
            XCTAssertFalse(calibrated.usesRacingTyres)
            XCTAssertEqual(calibrated.mass, 99)
            XCTAssertEqual(calibrated.efficiency, bike.efficiency)
        }
    }

    func testPostureTyreAndSizeAffectSimulation() throws {
        let slick = try DesignCatalog.applying(["tyres":"Continental GP 5000"],to:.standard)
        func speed(_ rider: Rider) -> Double {
            SpeedModel(rider:rider,source:.bluetooth).steadySpeed(watts:200,grade:0)
        }
        let stock = speed(Rider())
        XCTAssertGreaterThan(speed(Rider(speedPreset: .realistic, kit: slick)),
                             speed(Rider(speedPreset: .realistic, kit: .standard)))
        XCTAssertLessThan(speed(Rider(speedSettings:SpeedSettings(surface:.hardpack))),stock)
        XCTAssertLessThan(speed(Rider(speedSettings:SpeedSettings(position:.upright))),stock)
        XCTAssertGreaterThan(speed(Rider(speedSettings:SpeedSettings(position:.aero))),stock)
        XCTAssertLessThan(speed(Rider(bodyProfile:BodyProfile(height:193))),stock)
        XCTAssertNotEqual(speed(Rider(bodyProfile:BodyProfile(source:.entered,percent:30))),stock)
    }

    func testWeakPowerOnSteepGradeConvergesWithoutRocking() {
        let model = SpeedModel(rider:Rider(speedSettings:reference),source:.bluetooth)
        let road = model.load(grade:25)
        var v = 0.0
        for _ in 0..<18 {
            let next = road.step(speed:v,wheelWatts:1,seconds:0.1).speed
            XCTAssertGreaterThanOrEqual(next,v-1e-12)
            v = next
        }
        XCTAssertEqual(v*3.6,0.017727,accuracy:0.00001)
    }

    func testHamburgFinishAcrossSimulationRates() async throws {
        let track = try await RealResources.read(RealResources.url("Hamburg.gpx"),online:false)
        func finish(_ fps: Int) -> Ride {
            var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(track))
            while !ride.finished && ride.elapsed < 1800 {
                ride.advance(seconds:1/Double(fps),sample:sample)
            }
            return ride
        }
        let a = finish(10), b = finish(60)
        XCTAssertTrue(a.finished && b.finished)
        XCTAssertEqual(a.distance,track.length)
        XCTAssertEqual(a.distance,b.distance)
        XCTAssertEqual(a.elapsed,b.elapsed,accuracy:0.15)
        XCTAssertEqual(a.ascent,b.ascent,accuracy:0.1)
        XCTAssertEqual(a.joules,200*a.elapsed,accuracy:0.001)
        XCTAssertEqual(a.summary.average,200)
    }

    func testProfileCalibrationSurvivesSavingAndIsFixedDuringARide() async throws {
        try await MainActor.run {
            let game = Game(previewOnly:true)
            let calibration = SpeedSettings(position:.drops, surface:.hardpack, bikeKg:12, cda:0.265)
            var rider = game.library.rider
            rider.speedSettings = calibration
            let legacy = try JSONDecoder().decode(Rider.self, from: JSONEncoder().encode(rider))
            XCTAssertNil(legacy.speedPreset)
            var draft = SpeedDraft(legacy)
            XCTAssertEqual(draft.preset, .virtualRacing)
            draft.preset = .realistic
            XCTAssertTrue(game.updateGarage(draft.apply))
            XCTAssertEqual(game.ride.physics.cda,0.265)
            let library = try JSONDecoder().decode(Library.self, from:JSONEncoder().encode(game.library))
            XCTAssertEqual(library.rider.speedSettings,calibration)
            XCTAssertEqual(SpeedDraft(library.rider).preset, .realistic)
            game.start()
            XCTAssertTrue(game.updateGarage(SpeedDraft().apply))
            XCTAssertEqual(game.ride.physics.bikeKg,12)
            XCTAssertEqual(game.ride.physics.cda,0.265)
            XCTAssertEqual(game.ride.physics.preset, .realistic)
            XCTAssertNil(game.library.rider.speedPreset)
            XCTAssertEqual(SpeedModel(rider: game.library.rider, source: .bluetooth).preset, .virtualRacing)
            XCTAssertNil(game.library.rider.speedSettings)
        }
    }

    func testForecastAndLiveIntegratorAgreeAcrossTheGarage() throws {
        var biggest = 0.0, residual = 0.0
        for model in ClubBike.allCases {
            for tyre in [""] + BikeTyre.catalog.map(\.name) {
                var kit = RiderKit.standard
                kit.select(model)
                kit = try DesignCatalog.applying(["tyres":tyre],to:kit)
                for surface in RoadSurface.allCases {
                    for position in SpeedSettings.Position.allCases {
                        let s = SpeedModel(rider:Rider(speedSettings:SpeedSettings(position:position,surface:surface),kit:kit),source:.bluetooth)
                        for grade:Double in [-18,-5,0,6,18] {
                            for watts:Double in [0,80,240,900] {
                                let target = s.steadySpeed(watts:watts,grade:grade)
                                let load = s.load(grade:grade)
                                let final = load.step(speed:target,wheelWatts:watts,seconds:0.1)
                                XCTAssertTrue(target.isFinite && target >= 0 && final.speed.isFinite && final.meters >= 0)
                                let work = target * load.total(at:target)
                                biggest = max(biggest,abs(final.speed-target))
                                residual = max(residual,abs(work-watts))
                            }
                        }
                    }
                }
            }
        }
        XCTAssertLessThan(biggest, 1e-7)
        XCTAssertLessThan(residual, 1e-6)
    }
}

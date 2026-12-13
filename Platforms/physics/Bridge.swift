// Fixed reference rider for the lab. Read meters() immediately after speed()
// so a partial-step stop uses the distance computed by the same integration.
private var lastMeters = 0.0

@_cdecl("speed")
public func speed(_ v: Double, _ watts: Double, _ grade: Double, _ dt: Double) -> Double {
    let road = RoadLoad(mass: 84, rotatingMass: 1.8, grade: grade, cda: 0.32, crr: 0.004, air: .standard)
    let step = road.step(speed: v, wheelWatts: watts, seconds: dt)
    lastMeters = step.meters
    return step.speed
}

@_cdecl("meters")
public func meters() -> Double { lastMeters }

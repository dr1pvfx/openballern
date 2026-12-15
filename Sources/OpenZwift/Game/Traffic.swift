import Foundation

/// A local encounter runs on active simulation time. Its longitudinal gap
/// stays positive after the pass, even if the cyclist suddenly accelerates.
struct TrafficPass: Equatable {
    static let honkAt = 1.85
    static let reportOpens = 3.2
    static let reportDuration = 12.0
    static let leadLength = 500.0
    static let passLane = -0.02
    static let mergeAt = 2.6
    static let mergeDuration = 0.6

    let id: Int
    let car: TrafficCar
    let approach: Double
    let returnLane: Double
    var age = 0.0
    var reportedAt: Double?

    var remaining: Double { Self.reportOpens + Self.reportDuration - age }
    var canReport: Bool { reportedAt == nil && age >= Self.reportOpens && remaining > 0 }
    var showReceipt: Bool { reportedAt.map { age - $0 < 2.5 } ?? false }

    private(set) var leadMeters = 0.0
    private(set) var leadSpeed = 0.0
    private static let minimumGap = 3.65
    private var separation = Self.minimumGap
    private var leaving = false

    init(id: Int, car: TrafficCar, approach: Double, returnLane: Double, age: Double = 0) {
        self.id = id
        self.car = car
        self.approach = approach
        self.returnLane = returnLane
        self.age = age
    }

    var leading: Bool { age >= Self.reportOpens && !leaving }
    var finished: Bool { gap > 100 && remaining <= 0 && !showReceipt }
    var reduction: Double {
        leading ? Drafting.car(clearance:gap - Double(car.halfLength) - 0.9) : 0
    }

    // Clear the front wheel before turning. Brake to the rider's speed
    // during the merge, leaving only a fraction of a metre at the bumper.
    var gap: Double {
        if age < Self.mergeAt { return (age - 2) * approach }
        let start = (Self.mergeAt - 2) * approach
        return start + (separation - start) * merge
    }
    private var merge: Double { min(1,max(0,(age-Self.mergeAt)/Self.mergeDuration)) }
    var lane: Double {
        let t = merge
        return Self.passLane + (returnLane-Self.passLane)*t*t*(3-2*t)
    }
    func yaw(speed: Double) -> Double {
        let sideways = (returnLane-Self.passLane)*6*merge*(1-merge)/Self.mergeDuration
        return atan2(sideways,max(8,speed))
    }

    mutating func advance(_ dt: Double, speed: Double, meters: Double) {
        let previous = age
        age += dt
        guard age >= Self.reportOpens else { return }
        // Capture the target once. Reapplying 1.3x every frame would make
        // catching the car impossible. Match a surge at the minimum gap.
        if previous < Self.reportOpens { leadSpeed = max(3, speed * 1.3) }
        let time = min(dt, age - Self.reportOpens)
        let travel = meters * time / dt
        if leaving {
            leadSpeed = max(speed + 5, leadSpeed + 3 * time)
        } else {
            leadMeters += travel
            if leadMeters >= Self.leadLength { leaving = true }
        }
        let next = separation + leadSpeed * time - travel
        if next < Self.minimumGap { leadSpeed = max(leadSpeed, speed) }
        separation = max(Self.minimumGap, next)
        if separation >= 55 { leaving = true }
    }
}

struct ParkedTraffic: Equatable {
    enum Kind: Hashable { case scooter(TrafficScooter), car(TrafficCar) }
    let id: Int
    let kind: Kind
    var gap: Double
    private(set) var armed = false
    private(set) var impactAge: Double?
    private(set) var impactSpeed = 0.0
    var scooter: Bool {
        if case .scooter = kind { return true }
        return false
    }
    var canAct: Bool { !armed && (-1...reach).contains(gap) }
    private(set) var speed: Double
    var reach: Double { min(35, max(9, speed * 1.8)) }
    // The mirror is forward of the car centre. Wait until it is level
    // with the outstretched foot before triggering the kick.
    var contact: Double {
        if case .car(let car) = kind { return Double(car.driverMirror.z) + 0.30 }
        return 0.36
    }

    init(id: Int, kind: Kind, gap: Double, speed: Double) {
        self.id = id
        self.kind = kind
        self.gap = gap
        self.speed = speed
    }

    mutating func arm() {
        guard canAct else { return }
        armed = true
        if gap <= contact { impactAge = 0; impactSpeed = speed }
    }

    mutating func advance(_ dt: Double, speed: Double, meters: Double) {
        gap -= meters
        self.speed = speed
        if let age = impactAge { impactAge = age + dt }
        else if armed && gap <= contact {
            impactSpeed = speed
            impactAge = dt * min(1, (contact-gap)/max(meters,0.001))
        }
    }
}

/// Draw each model once per cycle, avoiding a repeat across the boundary.
/// Keep independent rotations for passing cars, parked cars and scooters.
private struct ModelRotation<Model: CaseIterable & Equatable> {
    private var remaining: [Model] = []
    private var last: Model?

    mutating func draw(using random: inout LandscapeRandom) -> Model {
        if remaining.isEmpty { remaining = Array(Model.allCases) }
        var index = Int(random.next()*Float(remaining.count))
        if remaining[index] == last { index = (index+1) % remaining.count }
        let model = remaining.remove(at:index)
        last = model
        return model
    }
}

struct TrafficFlow {
    static let reportXP = 5
    static let interval = 120.0...240.0
    static let demoDelay = 8.0
    static let colors: [UInt32] = [0xffaf13,0xe54035,0x2175ef,0xecefe9,0x27ba95,0xb46aee,0x53667e]
    private var random: LandscapeRandom
    private var next: Double?
    private var serial = 0
    private var parkedSerial = 0
    private var passingCars = ModelRotation<TrafficCar.Body>()
    private var parkedCars = ModelRotation<TrafficCar.Body>()
    private var scooters = ModelRotation<TrafficScooter>()
    private(set) var parked: ParkedTraffic?
    private(set) var pass: TrafficPass?
    private(set) var reports = 0
    private(set) var honks = 0
    var xp: Int { reports * Self.reportXP }

    init(seed: Int = Int.random(in: 0...Int.max), reports: Int = 0) {
        random = LandscapeRandom(seed)
        self.reports = reports
    }

    mutating func clear() {
        next = nil
        pass = nil
        parked = nil
    }

    /// Called in simulation slices no larger than 100 ms. A trainer waiting
    /// for the first pedal stroke does not accumulate traffic or rewards.
    mutating func advance(_ dt: Double, demo: Bool, moving: Bool, speed: Double, meters: Double, remaining: Double = .infinity) {
        guard dt > 0 else { return }
        if var current = pass {
            let previous = current.age
            current.advance(dt, speed:speed, meters:meters)
            if previous < TrafficPass.honkAt && current.age >= TrafficPass.honkAt { honks += 1 }
            pass = current.finished ? nil : current
        }
        parked?.advance(dt, speed:speed, meters:meters)
        if let object = parked, object.gap < -18 { parked = nil }
        guard moving else { return }
        if parked == nil {
            let gap = parkedSerial == 0 ? 70.0 : Double(random.between(95,165))
            if gap + 3 < remaining {
                parkedSerial += 1
                let kind: ParkedTraffic.Kind
                if parkedSerial.isMultiple(of:2) {
                    let body = parkedCars.draw(using:&random)
                    kind = .car(TrafficCar(body:body,paint:random.pick(Self.colors),number:parkedSerial % 100))
                } else {
                    kind = .scooter(scooters.draw(using:&random))
                }
                parked = ParkedTraffic(id:parkedSerial,kind:kind,gap:gap,speed:speed)
            }
        }
        if next == nil { next = demo && serial == 0 ? Self.demoDelay : delay() }
        guard let wait = next else { return }
        next = wait - dt
        if wait > dt || pass != nil { return }
        let body = passingCars.draw(using:&random)
        let car = TrafficCar(body:body,paint:random.pick(Self.colors),number:1 + Int(random.next()*99))
        serial += 1
        pass = TrafficPass(id:serial,car:car,approach:Double(random.between(5.8,6.1)),
                           returnLane:Double(random.between(1.04,1.12)),age:dt-wait)
        next = delay()
    }

    @discardableResult
    mutating func interact(_ id: Int) -> Bool {
        guard parked?.id == id, parked?.canAct == true else { return false }
        parked?.arm()
        return true
    }

    private mutating func delay() -> Double {
        Double(random.between(Float(Self.interval.lowerBound),Float(Self.interval.upperBound)))
    }

    @discardableResult
    mutating func report(_ id: Int) -> Bool {
        guard var current = pass, current.id == id, current.canReport else { return false }
        current.reportedAt = current.age
        pass = current
        reports += 1
        return true
    }
}

import Foundation

/// A local encounter runs on active simulation time. Its longitudinal gap
/// stays positive after the pass, even if the cyclist suddenly accelerates.
struct TrafficPass: Equatable {
    static let honkAt = 1.85
    static let reportOpens = 3.2
    static let reportDuration = 12.0
    static let lifetime = 21.0

    let id: Int
    let car: TrafficCar
    let approach: Double
    let returnLane: Double
    var age = 0.0
    var reportedAt: Double?

    var remaining: Double { Self.reportOpens + Self.reportDuration - age }
    var canReport: Bool { reportedAt == nil && age >= Self.reportOpens && remaining > 0 }
    var showReceipt: Bool { reportedAt.map { age - $0 < 2.5 } ?? false }

    /// The driver slows briefly to merge after clearing the front wheel,
    /// then pulls away. The visual pass never feeds back into ride physics.
    var gap: Double {
        let t = age - 2
        if t < 0 { return t * approach }
        let surge = max(0,t-3)
        return 2.7*t + (approach-2.7)*(1-exp(-t)) + 0.98*surge*surge
    }
    private var merge: Double { min(1,max(0,(age-2.7)/1.65)) }
    var lane: Double {
        let t = merge
        return -1.79 + (returnLane+1.79)*t*t*(3-2*t)
    }
    func yaw(speed: Double) -> Double {
        let sideways = (returnLane+1.79)*6*merge*(1-merge)/1.65
        let passing = 2.7+(approach-2.7)*exp(-max(0,age-2))
        return atan2(sideways,max(8,speed+passing))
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
    }

    /// Called in simulation slices no larger than 100 ms. A trainer waiting
    /// for the first pedal stroke does not accumulate traffic or rewards.
    mutating func advance(_ dt: Double, demo: Bool, moving: Bool) {
        guard dt > 0 else { return }
        if var current = pass {
            let previous = current.age
            current.age += dt
            if previous < TrafficPass.honkAt && current.age >= TrafficPass.honkAt { honks += 1 }
            pass = current.age < TrafficPass.lifetime ? current : nil
        }
        guard moving else { return }
        if next == nil { next = demo && serial == 0 ? Self.demoDelay : delay() }
        guard let wait = next else { return }
        next = wait - dt
        if wait > dt || pass != nil { return }
        let bodies = TrafficCar.Body.allCases
        let body = bodies[min(bodies.count-1,Int(random.next()*Float(bodies.count)))]
        let car = TrafficCar(body:body,paint:random.pick(Self.colors),number:1 + Int(random.next()*99))
        serial += 1
        pass = TrafficPass(id:serial,car:car,approach:Double(random.between(5.8,7.3)),
                           returnLane:Double(random.between(1.34,1.90)),age:dt-wait)
        next = delay()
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

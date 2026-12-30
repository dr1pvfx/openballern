import Foundation

func durationText(_ seconds: Int) -> String {
    let n = max(0, seconds)
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
                     : String(format: "%02d:%02d", n / 60, n % 60)
}

struct Rider: Identifiable, Codable, Equatable {
    static let ftpRange = 40...600
    var id = UUID()
    var name = "Rider"
    var ftp = 220
    var weight = 75.0
    var bodyProfile: BodyProfile? = nil
    var speedSettings: SpeedSettings? = nil
    // Local to this rider. Companion syncs measurements independently.
    var speedPreset: SpeedPreset? = nil
    var kit: RiderKit? = .starter
    var looks: [String:RiderKit]? = nil
    var shareDesign: Bool? = nil
    var weeklyMinutes: Int? = nil
    var cyclingThresholdHR: Int? = nil
    var featuredBadgeID: String? = nil
    var trackedChallengeID: String? = nil
    var showGhost: Bool? = nil
    var trafficEnabled: Bool? = nil
    var hornMuted: Bool? = nil
    var preferredWorld: RideWorld? = nil
    var hasSeenFirstRide: Bool? = nil

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 30
            && Self.ftpRange.contains(ftp) && (25...250).contains(weight) && (bodyProfile?.valid ?? true)
            && (speedSettings?.valid ?? true)
    }
}

struct Interval: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var seconds: Int
    var percent: Int
    var absolute = false
    init(_ name: String, _ seconds: Int, _ percent: Int, absolute: Bool = false) {
        self.name = name
        self.seconds = seconds
        self.percent = percent
        self.absolute = absolute
    }

    var valid: Bool {
        (5...10800).contains(seconds) && (absolute ? 30...800 : 20...250).contains(percent)
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 28
    }

    func watts(ftp: Int, bias: Int = 0) -> Int {
        let w = absolute ? Double(percent) : Double(ftp * percent) / 100
        return min(800, max(30, Int((w * Double(100 + bias) / 100).rounded())))
    }
}

struct Workout: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var blocks: [Interval]
    var duration: Int { blocks.reduce(0) { $0 + min(10800, max(0, $1.seconds)) } }
    var valid: Bool {
        (1...100).contains(blocks.count) && blocks.allSatisfy(\.valid)
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 40
    }
    static let sweetSpot = Workout(name: "Sweet spot · 3 × 6", blocks: [
        .init("Warm up", 300, 55), .init("Build", 180, 75),
        .init("Effort 1", 360, 90), .init("Recover", 120, 55),
        .init("Effort 2", 360, 90), .init("Recover", 120, 55),
        .init("Effort 3", 360, 90), .init("Cool down", 240, 50)
    ])
    static let endurance = Workout(name: "Steady endurance", blocks: [
        .init("Warm up", 300, 50), .init("Endurance", 1200, 68), .init("Cool down", 300, 45)
    ])
    static let openers = Workout(name: "Quick spins · 5 × 30s", blocks:
        [.init("Warm up", 180, 55)] + (1...5).flatMap { i in
            [Interval("Spin \(i)", 30, 115), Interval("Recover", 60, 55)]
        } + [.init("Cool down", 90, 45)])
    static let recovery = Workout(name: "Easy spin", blocks: [
        .init("Warm up", 240, 45), .init("Spin", 720, 55), .init("Cool down", 240, 40)
    ])
    static let threshold = Workout(name: "Threshold · 2 × 10", blocks: [
        .init("Warm up", 300, 50), .init("Build", 180, 75),
        .init("Threshold 1", 600, 100), .init("Recover", 300, 50),
        .init("Threshold 2", 600, 100), .init("Cool down", 300, 45)
    ])
    static let overUnders = Workout(name: "Over-unders · 3 × 6", blocks:
        [.init("Warm up", 300, 50), .init("Build", 180, 75)] + (1...3).flatMap { i in
            [Interval("Under \(i)A", 120, 90), Interval("Over \(i)A", 60, 105),
             Interval("Under \(i)B", 120, 90), Interval("Over \(i)B", 60, 105),
             Interval(i == 3 ? "Cool down" : "Recover", i == 3 ? 300 : 180, 50)]
        })
    static let presets = [sweetSpot, endurance, openers, recovery, threshold, overUnders]
}

enum RideInput: String, CaseIterable {
    case demo = "Demo", bluetooth = "Bluetooth"
}

enum Mode: String, CaseIterable {
    case free = "Free ride", workout = "ERG workout", ramp = "Ramp test", twenty = "20 min test"
    var isTest: Bool { self == .ramp || self == .twenty }

    func plan(_ workout: Workout, ramp: RampProtocol = .standard) -> [Interval] {
        switch self {
        case .free: return []
        case .workout: return workout.blocks
        case .ramp: return ramp.blocks
        case .twenty: return [
            Interval("Warm up", 480, 55), Interval("Build", 120, 80),
            Interval("Hard effort", 300, 108), Interval("Recover", 300, 50),
            Interval("20 min effort", 1200, 0), Interval("Cool down", 300, 45)
        ]
        }
    }
}

struct RidePoint: Codable, Equatable {
    let second: Int
    let watts: Int
    let cadence: Int?
    let heart: Int?
    let distance: Double
    let speed: Double
    let grade: Double
    let gear: Int?
    let erg: Int?
}

/// Estimate metabolic energy from rider work at 22% cycling efficiency.
/// One dietary kilocalorie is 4,184 joules.
private func estimatedKilocalories(joules: Double) -> Int {
    Int(exactly: (max(0, joules) / (4184 * 0.22)).rounded()) ?? 0
}

/// Captured at the final interval boundary, before any free riding.
struct WorkoutStats: Codable, Equatable {
    let duration: Int
    let distance: Double
    let average: Int
    let peak: Int
}

/// Active ride time and percentage points relative to the original workout.
/// A changing interval target or automatic heart-rate control is not a shift.
struct WorkoutIntensityChange: Codable, Equatable {
    enum Source: String, Codable { case manual, coach }
    let second, step, fromBias, toBias: Int
    let source: Source

    var lowered: Bool { toBias < fromBias }
}

struct RideSummary: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    // Recorded activities retain the FIT start independently of the date
    // used for history and progression. Older activities use their date.
    var fitStartedAt: Date? = nil
    // History and sample indices use whole seconds. FIT totals also include
    // the fraction ridden after the last sample, including GPX finishes.
    var fitDuration: TimeInterval? = nil
    var peakSpeed: Double? = nil
    let riderID: UUID
    let title: String
    let duration: Int
    let distance: Double
    let ascent: Double
    let average: Int
    let peak: Int
    let kilojoules: Int
    // Keep the HUD's precision on save. Older rides only have whole kJ.
    var joules: Double? = nil
    var estimatedCalories: Int {
        estimatedKilocalories(joules: joules ?? Double(kilojoules) * 1000)
    }
    let ftp: Int?
    let input: String
    var mode: String? = nil
    var workoutCompleted: Bool? = nil
    var workoutStats: WorkoutStats? = nil
    var intensityChanges: [WorkoutIntensityChange]? = nil
    var workoutID: UUID? = nil
    var customWorkout: Bool? = nil
    var analytics: RideAnalytics? = nil
    // History stays readable after a route is removed. Only the mapped FIT
    // carries the ridden geometry. No track points enter the summary.
    var routeID: String? = nil
    var routeName: String? = nil
    var routeLength: Double? = nil
    // Samples always start at zero. Retain the course position separately
    // so history can recover true start-line crossings from those samples.
    var routeOffset: Double? = nil
    var freeRoam: Bool? = nil
    var course: RideWorld? = nil
    var courseName: String { routeName ?? world.name }
    var courseID: String { routeID.map { "gpx-" + $0 } ?? world.rawValue }
    var bestSprint: Double? = nil
    var assisted: Bool? = nil
    var trafficReports: Int? = nil
    var trafficXP: Int {
        guard input == RideInput.bluetooth.rawValue else { return 0 }
        let maxReports = max(0, duration) / Int(TrafficFlow.interval.lowerBound)
        return min(maxReports, max(0,trafficReports ?? 0)) * TrafficFlow.reportXP
    }
    var world: RideWorld { course ?? .azure }

    func isEligible(for riderID: UUID, now: Date) -> Bool {
        self.riderID == riderID && input == RideInput.bluetooth.rawValue &&
        date <= now && duration > 0 && distance.isFinite && ascent.isFinite &&
        distance >= 0 && ascent >= 0 && (average > 0 || distance > 0 || kilojoules > 0)
    }
}

struct Ride {
    var rider: Rider
    let world: RideWorld
    private(set) var roam: RoamState?
    var location: GeoPoint? {
        guard let track = world.track else { return nil }
        if let roam {
            guard roam.startFix != nil else { return nil }
            return track.map.unproject(roam.pose.xy, elevation: roam.pose.elevation)
        }
        return track.coordinate(at: routeDistance)
    }

    mutating func installScenery(_ scene: RealScenerySnapshot?) {
        guard let track = world.track, track.isRoaming else { return }
        roam?.install(scene, track: track)
        if roam?.ready == false { speed = 0 }
    }

    mutating func steer(_ value: Double, brake: Double) {
        roam?.input(steer: value, brake: brake)
    }

    mutating func resetSteering() { roam?.resetInput() }
    let routeOffset: Double
    private(set) var sprint = SprintClock()
    var traffic = TrafficFlow()
    var weather: RideWeather?
    private(set) var assisted = false
    private(set) var physics: SpeedModel
    enum Assistance { case none, draft, band }
    private(set) var assistance = Assistance.none
    private(set) var dragReduction = 0.0
    private(set) var draftingCar = false
    private var dragAverage = DragAverage()
    var cda3s: Double { dragAverage.value ?? physics.cda }
    var draftPercent: Int { Int((dragReduction * 100).rounded()) }
    private var bends = RoadBends()
    private(set) var brakeWatts = 0.0
    private var soloSpeed: Double?
    var unassistedSpeed: Double { soloSpeed ?? speed }
    var source: RideInput
    var mode: Mode
    private(set) var workoutStats: WorkoutStats?
    // Live controls switch to free ride. The recording keeps its workout identity.
    private var recordedMode: Mode { workoutStats == nil ? mode : .workout }
    var title: String
    var blocks: [Interval]
    var elapsed = 0.0
    /// Odometer for this activity only. Exports, rewards and records use it.
    var distance = 0.0
    /// Course position for rendering, physics and nearby riders. A GPX is
    /// one-way, while a built-in course runs on through successive laps.
    var routeDistance: Double { routeComplete ? world.length : routeOffset + distance }
    var ascent = 0.0
    private var lapStart = 0.0
    private(set) var previousLap: Double?
    var routeLap: Int { world.track == nil ? Int(routeDistance / world.length) : 0 }
    var partialLap: Bool { world.track == nil && routeOffset > 0 && routeLap == 0 }
    /// A jump-in rider must first cross the start before a lap can count.
    var lap: Int { max(0, routeLap - (routeOffset > 0 ? 1 : 0)) }
    var lapDistance: Double { world.track == nil ? routeDistance.truncatingRemainder(dividingBy: world.length) : routeDistance }
    var lapElapsed: Double { elapsed - lapStart }
    var speed = 0.0
    private(set) var peakSpeed = 0.0
    var gear = 12
    var effort = 0
    var bias = 0
    private(set) var intensityChanges = [WorkoutIntensityChange]()
    // A free ride has no interval clock. Its last ERG setting belongs to
    // this ride only and survives temporary returns to simulation.
    static let freeERGRange = 30...800
    static func defaultERG(ftp: Int) -> Int {
        max(freeERGRange.lowerBound, min(freeERGRange.upperBound, Int((Double(ftp) * 0.6 / 5).rounded()) * 5))
    }
    private(set) var freeERGWatts: Int
    private(set) var freeERGEnabled = false
    var watts = 0

    private var sprintNeutral: Bool {
        world.track == nil && (world.sprintStart - 50 ... world.sprintEnd).contains(lapDistance)
    }

    private var allowsJointBoost: Bool {
        rider.kit?.cigaretteStyle == .joint && !mode.isTest && !sprintNeutral
    }

    /// The bonus drives the virtual bike. Keep watts, FTP, trainer commands
    /// and activity samples on the original sensor or demo signal.
    var drivingWatts: Int {
        watts > 0 && allowsJointBoost ? watts + 10 : watts
    }

    var rpm: Int?
    var heart: Int?
    var joules = 0.0
    var peak = 0
    var index = 0
    var blockElapsed = 0.0
    var lastDrinkBreak: Double?
    var points = [RidePoint]()
    private(set) var metrics = RideMetrics()
    private var assessment = FTPAssessment()
    private(set) var customWorkout = false
    private(set) var workoutID: UUID?
    // Only catalogue labels, never rider-authored names, enter a coach prompt.
    var trainingFocus: WorkoutFocus? {
        guard mode == .workout else { return nil }
        if let workoutID { return WorkoutLibrary.byID[workoutID]?.focus }
        if customWorkout { return .custom }
        // Preset interval UUIDs change across launches and ride recovery.
        let presets: [(Workout, WorkoutFocus)] = [
            (.endurance, .aerobic), (.recovery, .recovery), (.sweetSpot, .sweet),
            (.threshold, .threshold), (.openers, .short), (.overUnders, .over)
        ]
        return presets.first { workout, _ in
            blocks.elementsEqual(workout.blocks) {
                $0.seconds == $1.seconds && $0.percent == $1.percent && $0.absolute == $1.absolute
            }
        }?.1
    }
    private var heartPercent: Int?
    private var pulse = HeartRateControl()
    var heartGoal: Int? {
        guard index == 2, current != nil else { return nil }
        return HeartRateControl.goal(threshold: rider.cyclingThresholdHR, percent: heartPercent)
    }
    var pulseStatus: String? {
        guard index == 2, current != nil, heartPercent != nil else { return nil }
        guard let goal = heartGoal else { return "Power only" }
        guard let heart, (40...240).contains(heart) else { return "Waiting for HR" }
        return "HR goal \(goal) bpm"
    }
    private var skipped = false
    private var simulatedHeart = 108.0
    var current: Interval? { blocks.indices.contains(index) ? blocks[index] : nil }
    var target: Int? {
        if mode == .free { return freeERGEnabled ? freeERGWatts : nil }
        guard let block = current, block.percent > 0 else { return nil }
        let watts = block.watts(ftp: rider.ftp, bias: bias)
        guard heartGoal != nil else { return watts }
        return min(800, max(30, watts + pulse.offset))
    }
    var routeComplete: Bool { roam == nil && world.track != nil && distance >= world.length - routeOffset }
    var finished: Bool { routeComplete || (mode != .free && !blocks.isEmpty && index >= blocks.count) }
    var grade: Double { roam?.pose.grade ?? world.roadProfile(at: routeDistance).grade }
    var meanPower: Int { elapsed > 0 ? Int((joules / elapsed).rounded()) : 0 }
    var estimatedCalories: Int { estimatedKilocalories(joules: joules) }
    var inTest: Bool { (mode == .twenty && current?.percent == 0) || (mode == .ramp && index > 0 && !finished) }

    init(rider: Rider, source: RideInput, mode: Mode, workout: Workout = .sweetSpot,
         world: RideWorld = .azure, routeOffset: Double = 0, ramp: RampProtocol = .standard,
         freeERG: Int? = nil) {
        self.world = world
        roam = world.track?.roamStart.map(RoamState.init(start:))
        let start = routeOffset.isFinite ? max(0,routeOffset) : 0
        self.routeOffset = world.track == nil ? start.truncatingRemainder(dividingBy: world.length) : min(world.length,start)
        self.rider = rider
        self.source = source
        self.mode = mode
        title = mode == .workout ? workout.name : mode.rawValue
        if mode == .ramp { title += " · " + ramp.rawValue }
        blocks = mode.plan(workout, ramp: ramp)
        freeERGWatts = Self.defaultERG(ftp: rider.ftp)
        if mode == .free, let freeERG, Self.freeERGRange.contains(freeERG) {
            freeERGWatts = freeERG
            freeERGEnabled = true
        }
        if mode == .workout && !Workout.presets.contains(workout) {
            if let session = WorkoutLibrary.byID[workout.id], session.workout == workout {
                workoutID = session.id
                heartPercent = session.heartPercent
            } else {
                customWorkout = true
            }
        }
        physics = SpeedModel(rider:rider,source:source)
    }

    func recoveryHeader(startedAt: Date) throws -> RideRecovery.Header {
        var profile = rider
        // The exact route is stored below. Loading a profile snapshot should
        // never look up mutable or removed route library data.
        profile.preferredWorld = nil
        let track: Data? = try world.track.flatMap { $0.isRoaming ? nil : try RealTrackStore.encodeArchive($0) }
        return RideRecovery.Header(startedAt: startedAt, rider: profile, title: title, mode: recordedMode.rawValue,
                                   blocks: blocks, customWorkout: customWorkout, world: world.rawValue, courseName: world.name,
                                   routeOffset: routeOffset, track: track, roamStart: world.track?.roamStart,
                                   workoutID: workoutID)
    }

    var recoveryState: RideRecovery.State {
        RideRecovery.State(savedAt: Date(), elapsed: elapsed, distance: distance, ascent: ascent, joules: joules, peak: peak,
                           index: index, bias: bias, freeERGWatts: freeERGWatts, trafficReports: traffic.reports,
                           blockElapsed: blockElapsed, lapStart: lapStart, previousLap: previousLap,
                           freeERGEnabled: freeERGEnabled, skipped: skipped, assisted: assisted,
                           sprint: sprint, roam: roam?.recovery, finished: nil, pulseOffset: pulse.offset,
                           lastDrinkBreak: lastDrinkBreak, peakSpeed: peakSpeed, workoutStats: workoutStats,
                           intensityChanges: intensityChanges.isEmpty ? nil : intensityChanges)
    }

    init(recovery: RideRecovery) throws {
        let header = recovery.header, state = recovery.state
        guard let mode = Mode(rawValue: header.mode), (0...header.blocks.count).contains(state.index),
              header.blocks.allSatisfy({ (1...10_800).contains($0.seconds) && (0...800).contains($0.percent) }),
              Self.freeERGRange.contains(state.freeERGWatts), (-30...30).contains(state.bias),
              state.blockElapsed >= 0, state.lapStart >= 0, state.lapStart <= state.elapsed,
              state.joules >= 0, (0...4000).contains(state.peak), (0...recovery.points.count).contains(state.trafficReports),
              (header.roamStart == nil) == (state.roam == nil) else { throw CocoaError(.fileReadCorruptFile) }
        self.init(rider: header.rider, source: .bluetooth, mode: mode, world: try header.restoreWorld(),
                  routeOffset: header.routeOffset, freeERG: state.freeERGEnabled ? state.freeERGWatts : nil)
        title = header.title
        blocks = header.blocks
        customWorkout = header.customWorkout
        if mode == .workout, !customWorkout, let id = header.workoutID {
            workoutID = id
            heartPercent = WorkoutLibrary.byID[id]?.heartPercent
            pulse.resume(reduction: state.pulseOffset ?? 0, ftp: rider.ftp)
        }
        elapsed = state.elapsed
        distance = state.distance
        ascent = state.ascent
        joules = state.joules
        peak = state.peak
        peakSpeed = state.peakSpeed ?? 0
        index = state.index
        blockElapsed = state.blockElapsed
        lastDrinkBreak = state.lastDrinkBreak
        bias = state.bias
        intensityChanges = (state.intensityChanges ?? []).suffix(32).filter { change in
            header.blocks.indices.contains(change.step) && change.second >= 0 && Double(change.second) <= state.elapsed &&
            (-30...30).contains(change.fromBias) && (-30...30).contains(change.toBias) && change.fromBias != change.toBias
        }
        freeERGWatts = state.freeERGWatts
        lapStart = state.lapStart
        previousLap = state.previousLap
        skipped = state.skipped
        if let stats = state.workoutStats {
            guard mode == .workout, !skipped, index == blocks.count,
                  stats.duration == blocks.reduce(0, { $0 + $1.seconds }),
                  stats.duration <= Int(elapsed) else { throw CocoaError(.fileReadCorruptFile) }
            workoutStats = stats
            self.mode = .free
            freeERGEnabled = state.freeERGEnabled
        }
        assisted = state.assisted
        sprint = state.sprint
        sprint.interrupt()
        traffic = TrafficFlow(reports: state.trafficReports)
        points = recovery.points
        for point in points { metrics.record(point) }
        if let location = state.roam { roam?.restore(location, fixes: recovery.fixes) }
        if mode.isTest { assessment.interrupt() }
        // The next control handshake starts from rest and minimum load.
        gear = 1
    }

    mutating func updatePreviewRider(_ next: Rider) {
        rider = next
        physics = SpeedModel(rider:next,source:source)
    }

    mutating func toggleFreeERG() {
        guard mode == .free, !finished else { return }
        freeERGEnabled.toggle()
        if !freeERGEnabled && source == .bluetooth { gear = 1 }
    }

    mutating func shift(_ direction: Int, source: WorkoutIntensityChange.Source = .manual) {
        if mode == .free && freeERGEnabled {
            freeERGWatts = min(Self.freeERGRange.upperBound, max(Self.freeERGRange.lowerBound,
                                                               freeERGWatts + 5 * direction.signum()))
        } else if target != nil {
            if mode == .workout {
                let old = bias
                bias = min(30, max(-30, bias + 5 * direction))
                if old != bias {
                    if intensityChanges.count == 32 { intensityChanges.removeFirst() }
                    intensityChanges.append(.init(second: Int(elapsed), step: index, fromBias: old,
                                                  toBias: bias, source: source))
                }
            }
        } else {
            gear = min(24, max(1, gear + direction))
        }
    }

    mutating func skip() {
        guard mode == .workout, !finished else { return }
        skipped = true
        index += 1
        blockElapsed = 0
    }

    mutating func invalidateInterruptedTest() {
        sprint.interrupt()
        pulse.interrupt()
        if inTest { assessment.interrupt() }
    }

    var estimate: Int? {
        source == .bluetooth ? assessment.estimate(mode) : nil
    }

    var testInterrupted: Bool { source == .bluetooth && assessment.interrupted }

    var ftpResultNote: String {
        source == .demo ? "Demo efforts cannot set FTP." : assessment.note(mode)
    }

    /// A reported cadence collapse can end a ramp. Missing or stale
    /// packets must follow the interruption path instead.
    func shouldFinishRamp(sample: SensorSample, now: Double, cadenceAt: Double, powerAt: Double) -> Bool {
        guard inTest, mode == .ramp, estimate != nil,
              sample.watts != nil, let rpm = sample.rpm, (0..<35).contains(rpm) else { return false }
        return (0...2.2).contains(now - cadenceAt) && (0...2.2).contains(now - powerAt)
    }

    private mutating func record() {
        if roam != nil, let location { roam?.record(location) }
        let point = RidePoint(second: Int(elapsed.rounded()), watts: watts, cadence: rpm, heart: heart, distance: distance,
                              speed: speed, grade: grade, gear: target == nil ? gear : nil, erg: target)
        points.append(point)
        metrics.record(point)
    }

    var windbreakWatts: Double? {
        guard physics.windbreak.diameter > 0 else { return nil }
        return roadLoad(at: routeDistance).windbreakWatts(at: speed)
    }

    func roadLoad(at position: Double, draftReduction: Double = 0) -> RoadLoad {
        if let pose = roam?.pose {
            let air = RoadAir(elevation: pose.elevation, weather: weather, heading: pose.bearing)
            return physics.load(grade: pose.grade, air: air)
        }
        let road = world.roadProfile(at:position)
        let conditions = world.track == nil ? nil : weather
        let air = RoadAir(elevation:road.elevation, weather:conditions,
                          heading:conditions == nil ? 0 : heading(at:position))
        return physics.load(grade:road.grade, air:air, draftReduction:draftReduction)
    }

    /// Keep a second, unaided solution while assistance is active so that a
    /// tow cannot carry into a competitive sprint. The group speed target
    /// applies only in an explicitly banded ride.
    private mutating func move(seconds dt: inout Double, groupPace: Double, draftReduction: Double, carReduction: Double) -> Double {
        let power = drivingWatts
        let boosted = power > watts
        if boosted { assisted = true }
        let wheel = Double(power) * physics.efficiency
        if roam != nil {
            let load = roadLoad(at: routeDistance)
            dragAverage.record(load.effectiveCdA(at:speed),seconds:dt)
            let path = roam!.step(road: load, speed: speed, power: wheel,
                                  dt: dt, ascent: &ascent)
            speed = path.speed
            brakeWatts = path.brakeWatts
            return path.meters
        }
        let racing = sprintNeutral
        let eligible = !mode.isTest && !racing && watts > 0 && (rpm ?? 0) > 0
        let banded = eligible && groupPace.isFinite && groupPace > 0
        let potential = eligible && !banded ? max(draftReduction,carReduction) : 0
        dragReduction = potential > 0
            ? Drafting.sheltered(potential,speed:speed,air:roadLoad(at:routeDistance).air) : 0
        if dragReduction < 0.005 { dragReduction = 0 }
        let draft = dragReduction > 0
        draftingCar = draft && carReduction >= draftReduction
        // Keep momentum when coasting, while the independent solo solution
        // stays free of power bonuses and group tows for the sprint gates.
        let poweredRide = boosted || (soloSpeed != nil && allowsJointBoost)
        let carry = assistance == .draft && !draft && !banded && !racing && !mode.isTest && !poweredRide
        let solo = carry ? speed : unassistedSpeed
        let initial = assistance == .band && !banded && poweredRide ? solo : speed
        let soloWheel = Double(watts) * physics.efficiency
        let start = routeDistance
        let remaining = world.length - routeOffset - distance

        if let track = world.track {
            bends.update(track:track, at:start, surface:physics.surface, wet:weather?.wetRollingResistance ?? 0)
        }

        func integrate(_ road: RoadLoad, from speed: Double, wheel: Double, for duration: Double) -> RoadLoad.Step {
            let path = road.step(speed:speed,wheelWatts:wheel,seconds:duration)
            return bends.apply(path,from:speed,at:start,seconds:duration,inertia:road.inertialMass)
        }

        func solution(_ duration: Double) -> (path: RoadLoad.Step, solo: Double, cda: Double) {
            let at = start + (banded || draft || poweredRide ? initial : solo) * duration * 0.5
            let road = roadLoad(at:at)
            let free = integrate(road,from:solo,wheel:soloWheel,for:duration)
            if banded {
                let delta = min(30,groupPace) - initial
                let v = max(0, initial + min(4,max(-4,delta*1.6)) * duration)
                return (RoadLoad.Step(speed:v,meters:0.5*(initial+v)*duration),free.speed,road.effectiveCdA(at:initial))
            }
            if draft || poweredRide {
                let load = draft ? roadLoad(at:at,draftReduction:dragReduction) : road
                let path = integrate(load,from:initial,wheel:wheel,for:duration)
                return (path,free.speed,load.effectiveCdA(at:initial))
            }
            return (free,free.speed,road.effectiveCdA(at:solo))
        }

        var result = solution(dt)
        var meters = result.path.meters
        if world.track != nil && meters >= remaining {
            // End a GPX at the crossing instant. A full timestep of extra
            // acceleration or training work would skew short finishes.
            var lo = 0.0, hi = dt
            for _ in 0..<28 {
                let mid = (lo+hi)*0.5
                if solution(mid).path.meters < remaining { lo = mid } else { hi = mid }
            }
            dt = hi
            result = solution(dt)
            meters = remaining
        }
        dragAverage.record(result.cda,seconds:dt)
        speed = result.path.speed
        brakeWatts = result.path.brakeWatts
        assistance = banded ? .band : draft ? .draft : .none
        if assistance != .none || poweredRide {
            assisted = true
            soloSpeed = result.solo
        } else {
            soloSpeed = nil
        }
        return meters
    }

    mutating func advance(seconds: Double, sample: SensorSample, groupPace: Double = 0, draftReduction: Double = 0, trafficVisible: Bool = true) {
        var dt = seconds
        // GPX bends and short elevation changes can span just a few metres.
        let stepLimit = world.track == nil ? 0.1 : 1.0/30.0
        while dt > 1e-8 && !finished && roam?.ready != false {
            let remaining = current.map { Double($0.seconds) - blockElapsed } ?? .infinity
            var slice = min(dt, stepLimit, floor(elapsed) + 1 - elapsed, remaining)
            if source == .demo {
                let base = Double(rider.ftp) * 0.84 + Double((gear - 12) * 10 + effort)
                let wobble = 6 * sin(elapsed * 0.87) + 8 * sin(elapsed * 0.13)
                let power = target.map { Double($0) + wobble * 0.35 } ?? (base + wobble + grade * 2)
                watts = Int(min(1200, max(0, power.rounded())))
                rpm = watts > 0 ? Int(88 + 3 * sin(elapsed / 6)) : 0
                simulatedHeart += (min(199, 78 + Double(watts) / Double(rider.ftp) * 77) - simulatedHeart) * slice * 0.17
                heart = Int(simulatedHeart)
            } else {
                watts = min(4000, max(0, sample.watts ?? 0))
                heart = sample.bpm
                rpm = sample.rpm
            }

            if heartGoal != nil && (heart.map { !(40...240).contains($0) } ?? true) {
                pulse.interrupt()
            }
            let old = routeDistance
            let boundary = Double(routeLap + 1) * world.length
            let timingLap = !partialLap
            let toFinish = world.length - routeOffset - distance
            let trafficActive = roam == nil && trafficVisible && rider.trafficEnabled == true && world != .glenmore && world.circuit == nil
            let carInView = world.track == nil || (traffic.pass?.gap ?? 0) < toFinish
            let car = trafficActive && carInView ? traffic.pass?.reduction ?? 0 : 0
            let movement = move(seconds:&slice, groupPace:groupPace, draftReduction:draftReduction, carReduction:car)
            if source == .bluetooth && inTest {
                assessment.measure(mode, power: sample.watts, duration: slice)
            }
            if roam == nil && world.track != nil && movement >= toFinish {
                distance = world.length - routeOffset
            } else {
                distance += movement
            }
            if world.track == nil {
                sprint.advance(world: world, from: old, to: routeDistance, at: elapsed, duration: slice)
                if routeDistance >= boundary && movement > 0 {
                    let crossing = elapsed + slice * (boundary-old) / movement
                    if timingLap { previousLap = crossing - lapStart }
                    lapStart = crossing
                }
            }
            if trafficActive {
                traffic.advance(slice, demo:source == .demo, moving:speed > 0.5 && watts > 0,
                                speed:speed, meters:movement, remaining:world.track == nil ? .infinity : toFinish-movement)
            }
            if roam == nil { ascent += max(0, world.elevation(at: routeDistance) - world.elevation(at: old)) }
            joules += Double(watts) * slice
            peak = max(peak, watts)
            // A sprint or a GPX finish may peak between one-second records.
            peakSpeed = max(peakSpeed, speed)
            elapsed += slice
            blockElapsed += slice
            if abs(elapsed - elapsed.rounded()) < 1e-8 {
                elapsed = elapsed.rounded()
                if points.count < Int(elapsed) {
                    record()
                    checkDrinkBreak()
                    if let goal = heartGoal {
                        pulse.sample(bpm: heart, goal: goal, ftp: rider.ftp, pedalling: watts > 0 && (rpm ?? 0) >= 55)
                    }
                }
            }
            if let block = current, blockElapsed + 1e-8 >= Double(block.seconds) {
                blockElapsed = 0
                index += 1
                if mode == .workout, index == blocks.count, !skipped {
                    workoutStats = WorkoutStats(duration: Int(elapsed), distance: distance, average: meanPower, peak: peak)
                    mode = .free
                    if source == .bluetooth { gear = 1 }
                }
            }
            dt -= slice
        }
    }

    var summary: RideSummary {
        RideSummary(fitDuration: elapsed, peakSpeed: peakSpeed, riderID: rider.id, title: title,
                    duration: Int(elapsed), distance: distance, ascent: ascent,
                    average: meanPower, peak: peak, kilojoules: Int((joules / 1000).rounded()), joules: joules,
                    ftp: estimate, input: source.rawValue,
                    mode: recordedMode.rawValue,
                    workoutCompleted: recordedMode == .workout && index >= blocks.count && !skipped,
                    workoutStats: workoutStats,
                    intensityChanges: intensityChanges.isEmpty ? nil : intensityChanges,
                    workoutID: workoutID, customWorkout: customWorkout, analytics: RideAnalytics(points: points, world: world, routeOffset: routeOffset),
                    routeID: world.track?.id, routeName: world.track?.name, routeLength: world.track?.length,
                    routeOffset: routeOffset > 0 ? routeOffset : nil,
                    freeRoam: roam == nil ? nil : true,
                    course: world.track == nil ? world : nil, bestSprint: sprint.best, assisted: assisted,
                    trafficReports: traffic.reports > 0 ? traffic.reports : nil)
    }
}

// Shifting calibration needs a stable baseline for its measurements.
struct SpinUp {
    private(set) var easing = true
    private var start: TimeInterval?
    private var lastPacket = -Double.infinity
    private var samples = 0

    mutating func update(now: TimeInterval, cadenceAt: TimeInterval, acknowledged: Bool,
                         power: Int?, rpm: Int?) -> Bool {
        guard power != nil, let rpm, rpm >= (easing ? 45 : 35), (0...2.2).contains(now - cadenceAt) else {
            self = SpinUp()
            return true
        }
        guard easing else { return false }
        guard acknowledged else { self = SpinUp(); return true }
        if cadenceAt > lastPacket {
            lastPacket = cadenceAt
            if start == nil { start = now }
            samples += 1
            if samples >= 3, cadenceAt - (start ?? now) >= 1.8 { easing = false }
        }
        return easing
    }
}

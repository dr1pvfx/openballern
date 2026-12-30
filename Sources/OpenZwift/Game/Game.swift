#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import UniformTypeIdentifiers

enum Panel: String, CaseIterable {
    case welcome = "Welcome", training = "Workouts", advanced = "Advanced options"
    case setup = "Ride setup", devices = "Devices", workouts = "Builder", riders = "Riders", friends = "Friends", history = "History"
    #if os(iOS)
    case coach = "Coach"
    #else
    case coach = "AI Trainer"
    #endif
    case speed = "Speed model"
    case career = "Career", worlds = "Worlds", online = "Online", realLife = "Real world"
    var icon: String {
        switch self {
        case .speed: return "speedometer"
        case .career: return "trophy.fill"
        case .friends: return "person.2.wave.2.fill"
        case .online: return "person.2.fill"
        case .worlds: return "globe.americas.fill"
        case .realLife: return "map.fill"
        case .welcome: return "person.crop.circle"
        case .setup: return "bicycle"
        case .training: return "chart.bar.fill"
        case .advanced: return "slider.horizontal.3"
        case .devices: return "antenna.radiowaves.left.and.right"
        case .workouts: return "slider.horizontal.3"
        case .riders: return "person.2.fill"
        case .history: return "clock.arrow.circlepath"
        case .coach: return "waveform"
        }
    }
}

@MainActor
final class Game: ObservableObject {
    let devices: BikeDevices
    let online: Multiplayer
    @Published var workoutSyncStatus = WorkoutSyncStatus.idle
    var workoutSyncTask: Task<Void, Never>?
    @Published var companionWorkouts: [Workout] = []
    @Published var customWorkoutError: String?
    @Published var customWorkoutTask: Task<Void, Never>?
    let roamControls = RoamControls()
    @Published var world: RideWorld = .azure
    private var trafficVisible: Bool { panel == nil && !desktopActive && !preview }
    let scenery = RealScenery()
    let conditions = LocalWeather()
    @Published var expandedMap = false
    // Opt in for this session. Restoring a local profile must never send a
    // saved route to online services on app launch.
    @Published var liveEarth = false {
        didSet {
            if !liveEarth {
                scenery.stop()
                scene?.scenery = nil
                expandedMap = false
            }
        }
    }

    // Map streaming and live weather have independent consent. Neither
    // setting is restored from a profile or copied to another rider.
    @Published var weatherSettings = RideWeatherSettings() {
        didSet {
            guard weatherSettings != oldValue else { return }
            stopWeather()
            if ride.world.track != nil { ride.weather = weatherSettings.manual }
        }
    }

    private func stopWeather() {
        conditions.stop()
        ride.weather = nil
        scene?.weather = nil
    }

    private func stopEarth() {
        stopWeather()
        scenery.stop()
        scene?.scenery = nil
        expandedMap = false
    }

    private func updateEarth() {
        guard !previewOnly, let track = ride.world.track, result == nil else { return }
        if !desktopActive || ride.roam != nil {
            scenery.update(track: track, distance: ride.routeDistance, online: liveEarth,
                            roam: ride.roam?.pose, server: online.mapServer)
        }
        if liveEarth { installStreets() }
        guard ride.roam?.ready != false else { return }
        switch weatherSettings.mode {
        case .off:
            ride.weather = nil
        case .manual:
            ride.weather = weatherSettings.manual
        case .live:
            conditions.update(track: track, distance: ride.routeDistance, location: ride.roam == nil ? nil : ride.location)
            ride.weather = conditions.current
        }
    }

    func installStreets() {
        guard ride.roam != nil else { return }
        let ready = ride.roam?.ready, status = ride.roam?.status
        ride.installScenery(scenery.snapshot)
        if ready != ride.roam?.ready || status != ride.roam?.status { objectWillChange.send() }
    }

    private var pack = RiderPack()
    private var sprintRecord: Double = .infinity
    var green: Bool {
        guard !preview, result == nil else { return false }
        if online.riding { return online.green }
        return ride.sprint.best.map { $0 < sprintRecord } ?? false
    }

    func forgetRoute(_ route: RealTrack) {
        guard preview else { return }
        for i in library.riders.indices where library.riders[i].preferredWorld?.track?.sourceRoute == route.sourceRoute {
            library.riders[i].preferredWorld = .azure
        }
        if world.track?.sourceRoute == route.sourceRoute {
            stopEarth()
            online.suggestMapImprovements = false
            previewRide()
        }
        save()
    }

    /// The start point is session-only. Roaming requires explicit consent
    /// in Real Life, and does not replace the rider's saved course.
    func chooseRoam(_ start: RoamStart) {
        guard preview, result == nil, let track = try? RealTrack(roam: start) else { return }
        online.discardPendingJoin()
        stopEarth()
        online.suggestMapImprovements = false
        liveEarth = true
        weatherSettings = RideWeatherSettings()
        // Keep the chosen session separate from the idle preview, just as
        // chooseWorld does for fixed routes and built-in loops.
        world = .real(track)
        ride = Ride(rider: library.rider, source: idleInput, mode: .free, world: world)
        pedalClock = PedalClock()
        panel = .setup
    }

    /// Individual imports default to a return trip. Scheduled rides and
    /// recovery already specify a precise course and use it unchanged.
    func chooseRoute(_ route: RealTrack, turnAround: Bool = true) {
        chooseWorld(.real(route.rideRoute(turnAround: turnAround)))
    }

    func chooseWorld(_ choice: RideWorld) {
        guard preview, choice.track?.isRoaming != true else { return }
        online.discardPendingJoin()
        if ride.roam != nil { liveEarth = false }
        if world != choice || choice.track != nil {
            stopEarth()
            if world.track?.sourceRoute != choice.track?.sourceRoute {
                liveEarth = false
                weatherSettings = RideWeatherSettings()
            }
            online.suggestMapImprovements = false
        }
        var rider = library.rider
        rider.preferredWorld = choice
        guard saveRider(rider) else { return }
        world = choice
        ride = Ride(rider: rider, source: idleInput, mode: .free, world: choice)
        pedalClock = PedalClock()
        if panel != .advanced { panel = .setup }
    }
    let strava = StravaLogin()
    let stravaUploads = StravaAutoUpload()
    let coach: Trainer
    let alerts: RideAlerts
    let hudSettings: RideHUDSettings
    var mappedKeysDown = Set<UInt16>()
    @Published var showSpeed = false
    @Published var computerEditor: ComputerSession? {
        didSet {
            oldValue?.stop()
            resetSteering()
            online.voice.release()
        }
    }
    #if os(macOS)
    let desktopSettings: DesktopSettings
    #endif
    @Published var startOnDesktop = false
    @Published var desktopActive = false {
        didSet { if desktopActive { horn.stop(); alerts.stop(); online.voice.stop() } }
    }
    private let horn = RideSound(wave: TrafficHorn.wave)
    var trafficEnabled: Bool { library.rider.trafficEnabled == true }
    var hornMuted: Bool { library.rider.hornMuted == true }

    func setTraffic(_ enabled: Bool) {
        guard trafficEnabled != enabled else { return }
        var rider = library.rider
        rider.trafficEnabled = enabled
        ride.rider.trafficEnabled = enabled
        if !enabled {
            horn.stop()
            ride.traffic.clear()
            scene?.traffic = nil
            scene?.parked = nil
        }
        saveRider(rider)
    }

    func toggleHorn() {
        var rider = library.rider
        rider.hornMuted = !hornMuted
        if rider.hornMuted == true { horn.stop() }
        saveRider(rider)
    }

    func interactWithTraffic(_ id: Int) {
        guard active, trafficVisible, trafficEnabled,
              ride.traffic.interact(id) else { return }
        objectWillChange.send()
    }

    func reportCar(_ id: Int) {
        guard active, trafficVisible, trafficEnabled,
              ride.traffic.report(id) else { return }
        objectWillChange.send()
    }
    var requestDesktop: (() -> Void)?
    @Published var exportRide: RideSummary?
    @Published private(set) var recoveredRides = [RideRecovery.Entry]()
    private let recoveryStore = RideRecovery.Store.local
    private var rideBackup: RideBackup?
    private var autosaveProblem: String?
    #if os(macOS)
    private var sleepObserver: NSObjectProtocol?
    private(set) var displayActivity: NSObjectProtocol?

    // Trainer input doesn't reset the Mac's idle timer. Keep the display on
    // across window and desktop HUD changes, only for a running ride.
    private func updateDisplayActivity() {
        if timer?.isValid == true && keepsDisplayAwake {
            guard displayActivity == nil else { return }
            displayActivity = ProcessInfo.processInfo.beginActivity(
                options: .idleDisplaySleepDisabled, reason: "Display live ride data")
        } else if let displayActivity {
            ProcessInfo.processInfo.endActivity(displayActivity)
            self.displayActivity = nil
        }
    }
    #endif
    private(set) var library: Library
    private(set) var ride: Ride
    var trainingPlans: [Workout] { customWorkouts + Workout.presets }
    @Published private(set) var choosingRider = false
    @Published var panel: Panel? {
        didSet {
            guard panel != oldValue else { return }
            if panel != nil {
                online.voice.stop()
                showSpeed = false
                if computerEditor != nil { computerEditor = nil }
            }
            resetSteering()
            alerts.stop()
            coach.stopPreview()
        }
    }
    @Published var careerTab = CareerTab.overview
    @Published var showBikes = false
    private(set) lazy var progress = Progression(rider: library.rider, history: library.history)
    private(set) var rewards: RideRewards?
    let previewOnly: Bool
    let allowsDemoRides: Bool
    private var idleInput: RideInput { allowsDemoRides ? .demo : .bluetooth }
    private(set) var milestones = RideMilestones()
    var ghost: LapGhost? {
        guard !preview, !ride.partialLap, ride.world.track == nil, ride.mode == .free, library.rider.showGhost == true else { return nil }
        return library.ghost(for: ride.world)
    }
    @Published var source: RideInput
    @Published var mode: Mode = .free
    @Published var rampProtocol: RampProtocol = .standard
    @Published var startFreeERG = false
    @Published private var chosenERG: Int?
    var freeERGStartWatts: Int {
        get { chosenERG ?? Ride.defaultERG(ftp: library.rider.ftp) }
        set { chosenERG = min(Ride.freeERGRange.upperBound, max(Ride.freeERGRange.lowerBound, newValue)) }
    }
    @Published var selected: Workout = .sweetSpot
    private var loadLimited = false
    var ergLimited: Bool { usesControl && loadLimited && ride.target != nil }
    private(set) var pedalClock = PedalClock()
    @Published var strength = 1.0
    @Published var paused = false {
        didSet {
            if paused { online.voice.stop() }
            #if os(macOS)
            updateDisplayActivity()
            #endif
        }
    }
    @Published var camera = 0
    @Published var minimal = false
    @Published var result: RideSummary?
    @Published var problem: String?
    @Published var clickStatus = "Press + or − to test"
    @Published var feedback: String?
    var updateInProgress: (() -> Bool)?
    private(set) var preview = true
    private(set) var usesControl = false
    private var lastTick = 0.0, lastHUD = 0.0, lastControl = 0.0
    private var clearFeedback = 0.0
    private var requestedAt: Double?
    private var timer: Timer?
    private var canWrite = true
    weak var scene: RideSceneView? {
        didSet { scene?.configure(kit: library.rider.kit ?? .standard, body: library.rider.body) }
    }

    init(previewOnly: Bool = false, previewLibrary: Library? = nil, previewDemo: Bool = true, previewOnline: Multiplayer? = nil) {
        self.previewOnly = previewOnly
        devices = BikeDevices(defaults: previewOnly ? nil : .standard)
        #if DEBUG
        let allowsDemoRides = !previewOnly || previewDemo
        #else
        // In-memory fixtures can still exercise simulated rides in release-mode tests.
        let allowsDemoRides = previewOnly && previewDemo
        #endif
        self.allowsDemoRides = allowsDemoRides
        let input: RideInput = allowsDemoRides ? .demo : .bluetooth
        source = input
        online = previewOnly ? (previewOnline ?? Multiplayer()) : Multiplayer(logins: LoginKeychain(defaults: .standard))
        coach = Trainer(speechAllowed: !previewOnly)
        alerts = RideAlerts(defaults: previewOnly ? nil : .standard)
        hudSettings = RideHUDSettings(defaults: previewOnly ? nil : .standard)
        #if os(macOS)
        desktopSettings = DesktopSettings(defaults: previewOnly ? nil : .standard)
        #endif
        canWrite = !previewOnly
        var error: String?
        do { library = previewOnly ? (previewLibrary ?? Library()) : try Library.load() }
        catch let issue {
            library = Library()
            canWrite = false
            error = "Library unavailable. Saves disabled to protect your files. \(issue.localizedDescription)"
        }
        let course = library.rider.preferredWorld ?? .azure
        world = course
        ride = Ride(rider: library.rider, source: input, mode: .free, world: course)
        problem = error
        choosingRider = library.riders.count > 1
        panel = previewOnly ? .setup : .welcome
        #if os(macOS)
        if previewOnly && allowsDemoRides { panel = nil }
        #endif
        online.selectProfile(library.active, defaults: previewOnly ? nil : .standard)
        online.loginNotice = { [weak self] in self?.problem = $0 }
        online.didSignOut = { [weak self] in
            self?.cancelWorkoutSync()
            self?.replaceCompanionWorkouts([])
        }
        online.didSignIn = { [weak self] in
            self?.syncWorkouts()
            guard let self, !self.previewOnly, !self.preview, self.result == nil else { return }
            self.online.start(ride: self.ride)
        }
        devices.onRideButton = { [weak self] button in
            self?.handleRideButton(button) ?? false
        }
        devices.talkEnabled = { [weak self] in self?.canTalk == true }
        devices.onTalk = { [weak self] down in
            guard let self, !down || self.canTalk else { return }
            self.online.voice.input(.click, down: down)
        }
        devices.onSteer = { [weak self] value in
            guard let self, self.canSteer else { return }
            self.roamControls.steerClick(value)
        }
        devices.onShift = { [weak self] direction in
            guard let self else { return }
            guard self.computerEditor == nil else { return }
            self.clickStatus = direction > 0 ? "+  Harder" : "−  Easier"
            if self.canSteer && self.roamControls.clickSteering {
                self.roamControls.click(direction)
                return
            }
            #if os(macOS) && arch(arm64)
            let now = ProcessInfo.processInfo.systemUptime
            if self.coach.takesClick(at: now) {
                if self.canAnswerCoach, let question = self.coach.question {
                    self.replyToCoach(question.id, right: direction > 0, now: now)
                }
                return
            }
            #endif
            guard self.ride.source == .bluetooth else { return }
            self.shift(direction)
        }
    }

    // Menus cover the controls, but a started ride still needs its clock,
    // trainer updates and interruption checks. Pre-ride setup stays idle.
    var active: Bool { result == nil && !paused && (!preview || (panel == nil && allowsDemoRides)) }
    var keepsDisplayAwake: Bool { !preview && active }
    private var controlsActive: Bool { active && panel == nil && computerEditor == nil }
    var canAnswerCoach: Bool {
        controlsActive && !preview && !minimal && !expandedMap && !desktopActive &&
            exportRide == nil && roamControls.focused && !ride.finished
    }

    private func coachCanAdjust(at now: Double) -> Bool {
        guard canAnswerCoach, ride.mode == .workout else { return false }
        if ride.source == .demo { return true }
        let reading = devices.rideSample
        #if os(macOS) && arch(arm64)
        if case .confirm(let offer) = coach.question?.stage, offer.direction > 0 {
            guard let watts = reading.watts, (reading.rpm ?? 0) >= 65,
                  abs(watts - offer.fromWatts) <= max(5, offer.fromWatts / 10) else { return false }
        }
        #endif
        return usesControl && devices.controlling && !ergLimited && devices.ergStatus == .normal &&
            (reading.watts ?? 0) > 0 && reading.permitsLoad(erg: true, at: now)
    }

    #if os(macOS) && arch(arm64)
    func replyToCoach(_ id: UUID, right: Bool, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard canAnswerCoach,
              let offer = coach.answer(id, right: right, ride: ride, now: now, canAdjust: coachCanAdjust(at: now))
        else { return }
        shift(offer.direction, source: .coach)
        coach.applied(ride)
    }
    #endif
    var canTalk: Bool {
        controlsActive && !preview && !desktopActive && exportRide == nil && roamControls.focused &&
        online.riding && online.blockCandidate == nil && online.voice.phase == .ready
    }
    var canSteer: Bool { controlsActive && !preview && ride.roam?.ready == true && !ride.finished }
    private func resetSteering() {
        roamControls.reset()
        ride.resetSteering()
    }
    private func sampleSteering() {
        guard canSteer else { return }
        let input = roamControls.sample()
        ride.steer(input.steer, brake: input.brake)
    }

    var canStart: Bool { inputReady && (ride.roam == nil || (liveEarth && ride.roam?.ready == true)) }
    var inputReady: Bool {
        switch source {
        case .bluetooth: return trainerReady
        case .demo: return allowsDemoRides
        }
    }

    private var trainerReady: Bool {
        devices.trainerName != nil && devices.canControl
    }
    var inputLabel: String {
        switch ride.source {
        case .demo: return "Demo"
        case .bluetooth: return ride.target == nil ? "Free shifting" : "ERG control"
        }
    }
    func advancePreview(seconds: Double) {
        guard allowsDemoRides, ride.source == .demo else { return }
        if ride.roam != nil {
            guard canSteer else { return }
            sampleSteering()
        }
        ride.advance(seconds: seconds, sample: SensorSample(), trafficVisible: trafficVisible)
    }

    func startClock() {
        guard timer == nil else { return }
        if !previewOnly {
            devices.reconnectSaved()
            if devices.remembered.pending.contains(.trainer) { source = .bluetooth }
            findRecoveredRides(onLaunch: true)
            #if os(macOS)
            sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.prepareForSleep() }
            }
            #endif
        }
        #if os(iOS)
        let fps = 30.0
        #else
        let fps = 60.0
        #endif
        let timer = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        #if os(macOS)
        updateDisplayActivity()
        #endif
    }

    func openCareer(_ tab: CareerTab = .overview, showBikes: Bool = false) {
        self.showBikes = showBikes
        careerTab = tab
        open(.career)
    }

    private func refreshProgress(now: Date = Date()) {
        progress = Progression(rider: library.rider, history: library.history, now: now)
    }

    func open(_ destination: Panel) {
        if destination == .career { refreshProgress() }
        if panel == nil {
            horn.stop()
            coach.suspend()
        }
        panel = destination
        checkpointRide(flush: true)
    }

    func showRiderPicker() {
        guard preview, result == nil else { return }
        if online.connecting || online.verificationEmail != nil { online.reset(keepLogin: true) }
        choosingRider = true
        open(.welcome)
    }

    func chooseRider(_ rider: Rider) {
        guard preview, panel == .welcome, choosingRider else { return }
        if rider.id != library.active, !saveRider(rider) { return }
        choosingRider = false
        if online.identity != nil { finishWelcome() }
    }

    func finishWelcome() {
        guard panel == .welcome else { return }
        choosingRider = false
        panel = recoveredRides.isEmpty ? .setup : .history
    }

    func close() {
        if panel == .welcome {
            // Escape and Continue offline also cancel any pending authentication.
            if !choosingRider { online.reset(keepLogin: true) }
            finishWelcome()
            return
        }
        devices.stopScan()
        if result != nil {
            panel = nil
            return
        }
        // Closing a pre-ride page returns to the ride card. Only the home
        // screen itself can dismiss setup to show a development demo.
        panel = preview && (!allowsDemoRides || (panel != nil && panel != .setup)) ? .setup : nil
        if preview { lastTick = 0 }
    }

    private func previewRide() {
        resetSteering()
        let course = library.rider.preferredWorld ?? .azure
        if ride.roam != nil || ride.world.track?.sourceRoute != course.track?.sourceRoute {
            stopEarth()
            liveEarth = false
            weatherSettings = RideWeatherSettings()
            online.suggestMapImprovements = false
        }
        preview = true
        rewards = nil
        paused = false
        result = nil
        usesControl = false
        world = course
        ride = Ride(rider: library.rider, source: idleInput, mode: .free, world: course)
    }

    /// Only start from an explicit confirmation on the Friends tab. A late
    /// network reply must never take over a ride or request trainer control.
    func start(join: RideJoin? = nil) {
        guard preview, inputReady, result == nil else { return }
        if updateInProgress?() == true {
            flash("Finish or close the update first")
            return
        }
        // A map update can arrive between rendering the start button and
        // pressing it. Recheck the surface before acquiring trainer control.
        if join == nil && ride.roam != nil {
            installStreets()
            guard liveEarth, canStart else { return }
        }
        if let join {
            guard panel == .friends, online.identity?.guest == false, !online.riding else { return }
            guard online.apply(join) else { return }
            if ride.roam != nil { liveEarth = false }
            stopEarth()
            weatherSettings = RideWeatherSettings()
            world = join.world
            if join.world.track?.isRoaming == true {
                // Location consent is confirmed on the friend detail page.
                // Wait in setup for a usable map. No network callback may
                // start a trainer or a ride in the background.
                liveEarth = true
                ride = Ride(rider: library.rider, source: idleInput, mode: .free, world: world)
                pedalClock = PedalClock()
                panel = .setup
                return
            }
        }
        let next = Ride(rider: library.rider, source: source, mode: mode, workout: selected, world: world,
                        routeOffset: join?.distance ?? 0, ramp: rampProtocol,
                        freeERG: startFreeERG ? freeERGStartWatts : nil)
        beginRide(next)
    }

    private func beginRide(_ next: Ride, recovered: RideRecovery? = nil) {
        devices.stopScan()
        preview = false
        pedalClock = PedalClock()
        milestones = RideMilestones()
        refreshProgress()
        ride = next
        #if os(macOS) && arch(arm64)
        coach.prepare(ride: next, library: library, before: recovered?.header.startedAt ?? Date(), excluding: recovered?.id)
        #endif
        if next.world.track != nil { ride.weather = weatherSettings.manual }
        world = next.world
        source = next.source
        mode = next.mode
        usesControl = next.source == .bluetooth
        rideBackup = recovered.map { RideBackup(store: recoveryStore, recovered: $0) }
        clearAutosaveProblem()
        if next.roam != nil {
            if recovered != nil { liveEarth = true }
            ride.installScenery(scenery.snapshot)
        }
        resetSteering()
        startFreeERG = false
        chosenERG = nil
        sprintRecord = source == .demo ? .infinity : library.history.filter {
            $0.riderID == library.active && $0.courseID == world.rawValue && $0.input == RideInput.bluetooth.rawValue
        }.compactMap(\.bestSprint).min() ?? .infinity
        pack = RiderPack()
        if !previewOnly && next.source == .bluetooth { stravaUploads.begin(online: online) }
        if !previewOnly && online.enabled && (recovered == nil || online.signedIn) { online.start(ride: ride) }
        requestedAt = nil
        lastTick = 0
        lastControl = 0
        feedback = nil
        result = nil
        panel = nil
        paused = recovered != nil
        minimal = false
        if usesControl {
            ride.gear = 1
            loadLimited = false
            devices.shiftStrength = strength
            if !paused {
                requestedAt = ProcessInfo.processInfo.systemUptime
                devices.requestControl()
            }
        }
        if recovered == nil && startOnDesktop { requestDesktop?() }
    }

    func pause() {
        guard result == nil, !preview || panel == nil else { return }
        if paused && rideBackup?.needsPause(ride) == true {
            flash("Waiting for the local ride backup")
            return
        }
        if paused && ride.roam?.ready == false { flash("Waiting for streets to load"); return }
        resetSteering()
        if paused && usesControl && !devices.controlling {
            if !devices.canControl { flash("Reconnect the trainer in Devices"); return }
            requestedAt = ProcessInfo.processInfo.systemUptime
            devices.requestControl()
        }
        paused.toggle()
        if paused {
            horn.stop()
            alerts.stop()
            coach.suspend()
            ride.invalidateInterruptedTest()
            if usesControl { devices.pause(); lastControl = 0 }
            checkpointRide(flush: true)
        }
        lastTick = 0
    }

    var canToggleFreeERG: Bool {
        !preview && controlsActive && ride.mode == .free && !ride.finished &&
            (!usesControl || devices.controlling)
    }

    func toggleFreeERG() {
        guard canToggleFreeERG else { return }
        #if os(macOS) && arch(arm64)
        coach.invalidateLocalCue()
        #endif
        ride.toggleFreeERG()
        // Let the next trainer tick recheck cadence and control before
        // issuing any new load. FTMS still limits the rate of increases.
        lastControl = 0
        if let target = ride.target { flash("ERG · \(target) W") }
        else { flash("Free shifting · Gear \(ride.gear)") }
    }

    func shift(_ direction: Int) {
        shift(direction, source: .manual)
    }

    private func shift(_ direction: Int, source: WorkoutIntensityChange.Source) {
        guard controlsActive else { return }
        #if os(macOS) && arch(arm64)
        coach.invalidateLocalCue()
        #endif
        let previous = ride.gear
        let before = RideCue.Before(ride)
        ride.shift(direction, source: source)
        notifyRideChange(before)
        if usesControl, devices.controlling, ride.gear != previous {
            updateTrainer(now: ProcessInfo.processInfo.systemUptime, shift: true)
        }
        if ride.mode.isTest && ride.target != nil { flash("Fixed test target") }
        lastControl = 0
        objectWillChange.send()
    }

    func adjustDemo(_ amount: Int) {
        guard controlsActive, ride.source == .demo, ride.target == nil else { return }
        ride.effort = min(600, max(-600, ride.effort + amount))
    }

    func nextCamera() {
        // Mode 3 is the Garage turntable.
        let modes = [0, 1, 2, 4]
        let next = ((modes.firstIndex(of: camera) ?? 0) + 1) % modes.count
        camera = modes[next]
        flash(["Chase", "Wide", "First person", "Drive side"][next])
    }

    func flash(_ text: String) {
        feedback = text
        clearFeedback = ProcessInfo.processInfo.systemUptime + 2.2
    }

    private func notifyRideChange(_ before: RideCue.Before) {
        guard controlsActive, !preview, !previewOnly, let cue = before.cue(after: ride) else { return }
        alerts.play(cue, desktop: desktopActive)
    }

    func skip() {
        #if os(macOS) && arch(arm64)
        coach.invalidateLocalCue()
        #endif
        let before = RideCue.Before(ride)
        ride.skip()
        notifyRideChange(before)
        if ride.finished { finish() }
    }

    func finish() {
        guard result == nil, !preview || allowsDemoRides else { return }
        if computerEditor != nil { computerEditor = nil }
        showSpeed = false
        resetSteering()
        horn.stop()
        alerts.stop()
        scene?.traffic = nil
        scene?.parked = nil
        expandedMap = false
        devices.stopScan()
        if usesControl { devices.stop() }
        coach.enabled = false
        usesControl = false
        requestedAt = nil
        feedback = nil
        let rodeOnline = online.riding && !previewOnly
        online.finish()
        let backup = backupForRide()
        let summary = backup?.journal.summary(for: ride) ?? ride.summary
        let replacingArchive = library.history.contains { $0.id == summary.id }
        var savedBackup = false
        var archived = false
        if let backup {
            do {
                try backup.journal.checkpoint(ride, finished: summary)
                savedBackup = true
                clearAutosaveProblem()
            } catch { showAutosaveProblem(error) }
        }
        if ride.source != .demo && !ride.points.isEmpty && (canWrite || previewOnly) {
            // Compare against the same calendar instant even when a ride spans midnight.
            refreshProgress(now: summary.date)
            let before = progress
            do {
                if previewOnly { library.appendRide(summary, points: ride.points) }
                else {
                    try library.record(summary, points: ride.points, track: ride.world.track, roam: ride.roamTrace)
                    archived = true
                    clearAutosaveProblem()
                }
            }
            catch {
                let message = savedBackup
                    ? "Ride backup saved. Retry saving the ride from History."
                    : "Couldn’t save the ride. Use Save FIT to choose another location."
                problem = message + " " + error.localizedDescription
            }
            // An archived workout might already have been shared. A local
            // continuation must not submit the same activity a second time.
            if archived || previewOnly {
                if !replacingArchive {
                    if archived && summary.riderID == library.active {
                        stravaUploads.finish(summary, online: online, login: strava)
                    }
                    if rodeOnline { online.uploadFinishedRide(summary) }
                }
                refreshProgress(now: summary.date)
                if progress.rides > before.rides {
                    rewards = RideRewards(before: before, after: progress, ride: summary, history: library.history)
                }
            }
        }
        if !canWrite, savedBackup { problem = "Ride backup saved. Open History to recover the FIT file." }
        rideBackup = nil
        if backup != nil && !archived && !previewOnly { findRecoveredRides() }
        result = summary
        panel = nil
        paused = true
    }

    func changeRide() {
        previewRide()
        open(.setup)
    }

    // Synthetic rides stay in memory unless a test supplies an isolated backup.
    func showPreviewRide(_ simulated: Ride, backup: RideBackup? = nil) {
        guard previewOnly else { return }
        ride = simulated
        #if os(macOS) && arch(arm64)
        coach.prepare(ride: simulated, library: library)
        #endif
        rideBackup = backup
        pedalClock = PedalClock()
        milestones = RideMilestones()
        preview = false
        result = nil
        panel = nil
        rewards = nil
        paused = false
    }

    @discardableResult
    func saveKit(_ kit: RiderKit, for profile: Rider? = nil) -> Bool {
        guard kit.isUnlocked(at: progress.level) else { return false }
        if let profile {
            guard profile.id == library.active, profile.valid,
                  profile.bodyProfile?.ready(weight: profile.weight) ?? true else { return false }
        }
        return updateGarage { rider in
            if let profile {
                rider.bodyProfile = profile.bodyProfile
                rider.weight = profile.weight
            }
            rider.kit = kit
        }
    }

    /// Keep a failed disk write from reporting a successful equip over MCP.
    @discardableResult
    func updateGarage(_ change: (inout Rider) -> Void) -> Bool {
        guard canWrite || previewOnly, let i = library.riders.firstIndex(where: { $0.id == library.active }) else {
            problem = "Local storage unavailable. Your design is still in the Garage."
            return false
        }
        var next = library
        change(&next.riders[i])
        if !previewOnly {
            do { try next.save() }
            catch { problem = "Couldn’t save design. " + error.localizedDescription; return false }
        }
        objectWillChange.send()
        library = next
        // Preserve the starting weight for the duration of a recorded ride.
        if preview { ride.updatePreviewRider(next.rider) }
        else {
            ride.rider.kit = next.rider.kit
            ride.rider.shareDesign = next.rider.shareDesign
        }
        scene?.configure(kit: next.rider.kit ?? .standard, body: next.rider.body)
        return true
    }

    @discardableResult
    func saveRider(_ rider: Rider, addingWorkouts workouts: [Workout] = []) -> Bool {
        guard rider.valid, preview || rider.id == library.active, workouts.allSatisfy(\.valid) else { return false }
        guard canWrite || previewOnly else {
            problem = "Local storage unavailable. Profile changes have not been saved."
            return false
        }
        var next = library
        // Applying a website setup only adds missing workouts. A different
        // local version is kept until the rider explicitly replaces it.
        var existing = Set(trainingPlans.map(\.id))
        next.workouts.insert(contentsOf: workouts.filter { existing.insert($0.id).inserted }, at: 0)
        if let index = next.riders.firstIndex(where: { $0.id == rider.id }) { next.riders[index] = rider }
        else { next.riders.append(rider) }
        next.active = rider.id
        if !previewOnly {
            do { try next.save() }
            catch { problem = "Couldn’t save your profile. " + error.localizedDescription; return false }
        }
        objectWillChange.send()
        if library.active != rider.id || library.rider.ftp != rider.ftp {
            chosenERG = nil
            startFreeERG = false
        }
        if library.active != rider.id {
            rampProtocol = .standard
            resetSteering()
            roamControls.clickSteering = false
            liveEarth = false
            weatherSettings = RideWeatherSettings()
            coach.enabled = false
            online.selectProfile(rider.id, defaults: previewOnly ? nil : .standard)
            pack = RiderPack()
            sprintRecord = .infinity
        }
        library = next
        if preview {
            if ride.roam == nil || ride.rider.id != rider.id { world = rider.preferredWorld ?? .azure }
            if ride.world == world { ride.updatePreviewRider(rider) }
            else { ride = Ride(rider: rider, source: idleInput, mode: .free, world: world) }
        }
        else { ride.rider.kit = rider.kit }
        scene?.configure(kit: rider.kit ?? .standard, body: rider.body)
        refreshProgress()
        return true
    }

    @discardableResult
    func setFTP(_ ftp: Int, for riderID: UUID) -> Bool {
        guard Rider.ftpRange.contains(ftp), library.active == riderID,
              var rider = library.riders.first(where: { $0.id == riderID }) else { return false }
        rider.ftp = ftp
        return saveRider(rider)
    }

    @discardableResult
    func applyFTP() -> Bool {
        guard let result, let ftp = result.ftp, result.riderID == ride.rider.id,
              ride.mode.isTest, ride.source == .bluetooth, result.input == RideInput.bluetooth.rawValue,
              ride.estimate == ftp, setFTP(ftp, for: result.riderID) else { return false }
        flash("FTP updated to \(ftp) W")
        return true
    }

    @discardableResult
    func setWorkoutSaved(_ id: UUID, saved: Bool) -> Bool {
        guard WorkoutLink.canSave(id) else { return false }
        if library.savedWorkoutIDs.contains(id) == saved { return true }
        var next = library
        if saved { next.savedWorkoutIDs.insert(id) }
        else { next.savedWorkoutIDs.remove(id) }
        next.workoutLink?.pending.insert(id)
        guard commitBookmarks(next) else { return false }
        syncWorkouts()
        return true
    }

    func commitBookmarks(_ next: Library) -> Bool {
        guard canWrite || previewOnly else {
            problem = "Local storage unavailable. My Workouts couldn’t be updated."
            return false
        }
        if !previewOnly {
            do { try next.save() }
            catch { problem = "Couldn’t update My Workouts. " + error.localizedDescription; return false }
        }
        objectWillChange.send()
        library = next
        return true
    }

    func saveWorkout(_ workout: Workout) {
        guard workout.valid else { return }
        if let i = library.workouts.firstIndex(where: { $0.id == workout.id }) { library.workouts[i] = workout }
        else { library.workouts.insert(workout, at: 0) }
        selected = workout
        mode = .workout
        save()
        panel = .setup
    }

    func garmin(_ item: RideSummary, kind: RideExportKind? = nil) {
        do {
            let url = try Library.exportFIT(item, kind:kind)
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            NSWorkspace.shared.open(URL(string: "https://connect.garmin.com/app/import-data")!)
            #else
            iPadFiles.share(url)
            #endif
        } catch { problem = error.localizedDescription }
    }

    private func findRecoveredRides(onLaunch: Bool = false) {
        do {
            let pending = try recoveryStore.pending(in: library, cleanArchived: onLaunch && canWrite)
            recoveredRides = pending.entries.filter { $0.id != rideBackup?.journal.id }
            if pending.unreadable > 0 {
                problem = "Some ride backups couldn’t be read. The original files are still in Ride Recovery."
            }
        } catch { problem = "Couldn’t open local ride backups. " + error.localizedDescription }
    }

    private func backupForRide() -> RideBackup? {
        guard !preview, result == nil, ride.source == .bluetooth, !ride.points.isEmpty else { return nil }
        if previewOnly { return rideBackup }
        if rideBackup == nil { rideBackup = RideBackup(store: recoveryStore, elapsed: ride.elapsed) }
        return rideBackup
    }

    private func checkpointRide(now: Double = ProcessInfo.processInfo.systemUptime, flush: Bool = false) {
        guard let backup = backupForRide() else { return }
        backup.checkpoint(ride, now: now, flush: flush) { [weak self, weak backup] status in
            guard let self, let backup, self.rideBackup === backup else { return }
            switch status {
            case .success: self.clearAutosaveProblem()
            case .failure(let error): self.showAutosaveProblem(error)
            }
        }
        if active && backup.needsPause(ride) {
            if autosaveProblem == nil {
                autosaveProblem = "Ride paused while the device finishes writing the local backup."
                problem = autosaveProblem
            }
            pause()
        }
    }

    #if os(iOS)
    func interruptRide() {
        online.voice.stop()
        coach.stopPreview()
        if active && !preview { pause() }
        checkpointRide(flush: true)
        devices.interruptControl()
        alerts.stop()
        horn.stop()
    }
    #endif

    private func prepareForSleep() {
        // Control can already be live before the first backup sample.
        if active && usesControl { pause() }
        _ = saveRideCheckpoint(includeState: false)
    }

    func saveRideCheckpoint(includeState: Bool = true) -> Bool {
        guard let backup = backupForRide() else { return true }
        do {
            try backup.flush(ride, includeState: includeState)
            clearAutosaveProblem()
            return true
        } catch {
            showAutosaveProblem(error)
            return false
        }
    }

    #if os(macOS)
    // Quit is an interruption. Only Finish should seal the journal, award
    // credit and start uploads. Stop the clock before waiting for the trainer.
    func prepareForQuit() -> Bool {
        guard !preview, result == nil, ride.source == .bluetooth else { return true }
        if !paused { pause() }
        guard saveRideCheckpoint() else { return false }
        devices.stopScan()
        if usesControl { devices.stop() }
        return true
    }
    #endif

    private func showAutosaveProblem(_ error: Error) {
        let note = "Ride autosave couldn’t write to this device. " + error.localizedDescription
        autosaveProblem = note
        problem = note
    }

    private func clearAutosaveProblem() {
        if let autosaveProblem, problem == autosaveProblem { problem = nil }
        autosaveProblem = nil
    }

    var resumableWorkout: ArchivedWorkout? {
        guard preview, result == nil, canWrite,
              !recoveredRides.contains(where: { $0.header.rider.id == library.active }),
              let workout = ArchivedWorkout(library: library, customWorkouts: customWorkouts),
              !stravaUploads.running.contains(workout.id) else { return nil }
        return workout
    }

    func resumeArchivedWorkout(_ workout: ArchivedWorkout) {
        guard let current = resumableWorkout, current.id == workout.id, current.plan == workout.plan else {
            problem = "The saved workout changed. Check History and try again."
            return
        }
        resumeRide { try current.reopen(in: library, store: recoveryStore) }
    }

    func resumeRecoveredRide(_ item: RideRecovery.Entry) {
        resumeRide { try recoveryStore.load(item.id) }
    }

    private func resumeRide(load: () throws -> RideRecovery) {
        guard preview, result == nil else { return }
        if updateInProgress?() == true {
            flash("Finish or close the update first")
            return
        }
        guard trainerReady else {
            open(.devices)
            problem = "Reconnect your trainer, then return to History to continue."
            return
        }
        do {
            let recovery = try load()
            guard recovery.state.finished == nil else {
                findRecoveredRides()
                return
            }
            let restored = try Ride(recovery: recovery)
            if restored.finished {
                saveRecoveredRide(recovery.id)
                return
            }
            if library.active != restored.rider.id {
                let profile = library.riders.first(where: { $0.id == restored.rider.id }) ?? restored.rider
                guard saveRider(profile) else { return }
            }
            stopEarth()
            liveEarth = false
            weatherSettings = RideWeatherSettings()
            online.suggestMapImprovements = false
            recoveredRides.removeAll { $0.id == recovery.id }
            beginRide(restored, recovered: recovery)
            flash("Ride recovered · Press Space to resume")
        } catch { problem = "Couldn’t continue the recovered ride. " + error.localizedDescription }
    }

    func saveRecoveredRide(_ id: UUID, share: Bool = false) {
        guard id != rideBackup?.journal.id else { return }
        guard canWrite else {
            problem = "The ride library is unavailable. Use Save FIT to export the recovery file."
            return
        }
        do {
            let recovery = try recoveryStore.load(id)
            let (restored, summary) = try recovery.restore()
            if recovery.state.finished == nil {
                let journal = RideAutosave(store: recoveryStore, startedAt: recovery.header.startedAt, recovered: recovery)
                try journal.checkpoint(restored, finished: summary)
            }
            var next = library
            if !next.riders.contains(where: { $0.id == restored.rider.id }) { next.riders.append(restored.rider) }
            try next.record(summary, points: restored.points, track: restored.world.track, roam: restored.roamTrace)
            library = next
            refreshProgress()
            recoveredRides.removeAll { $0.id == id }
            if share { exportRide = summary }
        } catch {
            findRecoveredRides()
            problem = "Couldn’t save the recovered ride to History. The local backup is still available. " + error.localizedDescription
        }
    }

    func exportRecoveredFIT(_ item: RideRecovery.Entry) {
        do {
            let (restored, summary) = try recoveryStore.load(item.id).restore()
            exportFIT(summary, from: restored)
        } catch { problem = "Couldn’t read the ride backup. " + error.localizedDescription }
    }

    func exportFIT(_ summary: RideSummary, from ride: Ride) {
        var data = Data()
        if summary.exportKind == .realLife {
            data = ActivityFIT.encode(summary: summary, points: ride.points,
                                      track: ride.roam == nil ? ride.world.track : nil, roam: ride.roamTrace)
        }
        if data.isEmpty { data = ActivityFIT.encode(summary: summary, points: ride.points) }
        guard !data.isEmpty else {
            problem = "Couldn’t create the FIT file."
            return
        }
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "fit") ?? .data]
        panel.nameFieldStringValue = "Recovered ride.fit"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) }
        catch { problem = "Couldn’t save the FIT file. " + error.localizedDescription }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Recovered-\(summary.id).fit")
        do {
            try data.write(to: url, options: .atomic)
            iPadFiles.share(url)
        }
        catch { problem = "Couldn’t save the FIT file. " + error.localizedDescription }
        #endif
    }

    private func save() {
        objectWillChange.send()
        guard canWrite else { return }
        do { try library.save() } catch { problem = "Couldn't save changes. \(error.localizedDescription)" }
    }

    func shutdown() {
        cancelWorkoutSync()
        customWorkoutTask?.cancel()
        #if os(macOS)
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        #endif
        prepareForSleep()
        stopEarth()
        horn.stop()
        alerts.stop()
        online.finish()
        coach.stop()
        timer?.invalidate()
        #if os(macOS)
        updateDisplayActivity()
        #endif
        devices.disconnectAll()
    }

    func tick(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        pollRideButtons()
        defer { checkpointRide(now: now) }
        let gap = lastTick == 0 ? 0 : now - lastTick
        lastTick = now
        if feedback != nil && now > clearFeedback { feedback = nil }
        if !preview && result == nil && online.enabled {
            let waitingForControl = usesControl && !devices.controlling
            online.tick(ride: ride, paused: !active || waitingForControl, voiceAllowed: !desktopActive && panel == nil)
        }
        updateEarth()
        if !active || (preview && ride.roam != nil) {
            updateScene(moving: false)
            return
        }
        if ride.roam?.ready == false {
            pause()
            flash("Map coverage lost · Resume when ready")
            updateScene(moving: false)
            return
        }
        sampleSteering()
        if gap > 2 && !preview { pause(); flash("Ride paused after interruption"); return }
        let dt = min(1, max(0, gap))
        var sample = SensorSample()
        switch ride.source {
        case .demo: break
        case .bluetooth:
            sample = SensorSample(watts: devices.watts, rpm: devices.cadence, bpm: devices.heartRate)
            if usesControl && devices.controlling && feedback == "Requesting trainer control" { feedback = nil }
            if usesControl && !devices.controlling {
                if let start = requestedAt, now - start < 8, devices.requestingControl {
                    flashIfNeeded("Requesting trainer control")
                    updateScene(moving: false)
                    return
                }
                requestedAt = nil
                stall("Control unavailable · \(devices.controlStatus)")
                return
            }
            if usesControl {
                requestedAt = nil
                if ride.inTest {
                    let reading = devices.rideSample
                    guard reading.hasFreshPower(at: now) else {
                        stall("Power interrupted · FTP test invalidated")
                        return
                    }
                    if !reading.hasDrivingCadence(at: now) {
                        if ride.shouldFinishRamp(sample: sample, now: now, cadenceAt: reading.cadenceAt,
                                                 powerAt: reading.powerAt) { finish(); return }
                        ride.invalidateInterruptedTest()
                    }
                }
            }
        }

        if sample.watts == nil && ride.source == .bluetooth {
            coach.suspend()
            stall("Power lost · Check Devices, then resume")
        } else {
            let together = !preview && online.riding && !ride.mode.isTest && ride.roam == nil
            let startDistance = ride.routeDistance
            var peers = nearbyRiders(now:now)
            let reduction = together && !online.banded
                ? peers.reduce(0.0) { max($0, $1.draftReduction(demo:ride.source == .demo)) } : 0
            let pace = together ? online.pace : 0
            let before = RideCue.Before(ride)
            let honks = ride.traffic.honks
            ride.advance(seconds: dt, sample: sample, groupPace: pace, draftReduction: reduction,
                         trafficVisible: trafficVisible)
            notifyRideChange(before)
            if ride.traffic.honks != honks && !hornMuted && !previewOnly && !ride.finished { horn.play() }
            if ride.finished {
                if preview { previewRide() } else { finish() }
                return
            }
            if usesControl { updateTrainer(now: now) }
            if panel == nil && !preview && coach.enabled {
                coach.tick(ride: ride, now: now, interactive: canAnswerCoach, canAdjust: coachCanAdjust(at: now))
            }
            // Draft against the gap at the start of the physics step, but draw
            // against the new camera position, even on an unusually long frame.
            let travel = Float(ride.routeDistance - startDistance)
            for i in peers.indices { peers[i].gap -= travel }
            updateScene(moving: true, peers:peers)
        }

        if now - lastHUD >= 0.125 {
            lastHUD = now
            if usesControl { milestones.update(ride: ride, progress: progress) }
            objectWillChange.send()
        }
    }

    // Limit only the command sent to the trainer. The clock, selected gear,
    // workout target and controls stay live through cadence dropouts.
    private func updateTrainer(now: TimeInterval, shift: Bool = false) {
        let target = ride.target
        let limited = !devices.rideSample.permitsLoad(erg: target != nil, at: now)
        guard shift || limited != loadLimited || now - lastControl >= 0.4 else { return }
        lastControl = now
        loadLimited = limited
        if limited { devices.ease() }
        else if let target { devices.setERG(watts: target) }
        else { devices.setSimulation(gradePercent: ride.simulationGrade, gear: ride.gear, shift: shift) }
    }

    private func flashIfNeeded(_ text: String) { if feedback != text { flash(text) } }

    private func stall(_ text: String) {
        pause()
        problem = text
    }

    private func nearbyRiders(now: Double) -> [PackPose] {
        pack.update(ride.roam == nil && online.enabled && !preview && result == nil ? online.riders : [],
                    distance: ride.routeDistance, world: ride.world, now: now)
    }

    func updateScene(moving: Bool, peers: [PackPose]? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        let live = ride.source == .bluetooth && !previewOnly
        pedalClock.update(now: now, rpm: live ? devices.animationRPM : ride.rpm.map(Double.init),
                          sampledAt: live ? devices.cadenceAt : now, moving: moving)
        guard !desktopActive, let scene else { return }
        scene.world = ride.world
        scene.roam = ride.roam?.pose
        scene.scenery = scenery.snapshot
        scene.weather = ride.weather
        let showTraffic = trafficVisible && result == nil && trafficEnabled
        scene.traffic = showTraffic ? ride.traffic.pass : nil
        scene.parked = showTraffic ? ride.traffic.parked : nil
        scene.cameraMode = camera
        scene.ghost = ghost?.pose(lap: ride.routeLap, elapsed: ride.lapElapsed)
        scene.green = green
        scene.update(distance: ride.routeDistance, speed: moving ? ride.speed : 0,
                     cadence: pedalClock.rpm, grade: ride.grade,
                     phase: pedalClock.phase, effort: Double(ride.watts) / Double(max(1, ride.rider.ftp)),
                     pack: peers ?? nearbyRiders(now:now))
    }
}

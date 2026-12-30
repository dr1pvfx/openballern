import MetalKit
import Observation
import simd

/// Only RiderTags observes this frame. The rest of the HUD stays on its
/// slower stats clock, even when the nearby riders change every tick.
@Observable
private final class RiderFrames {
    var riders = [RenderedRider]()
}

/// Metal is driven from the same clock as the ride. Pausing the ride stops
/// rendering as soon as the last changed frame reaches the display.
@MainActor
final class RideSceneView: MTKView, MTKViewDelegate {
    private var renderer: RideRenderer?
    private var frameState = RideCamera()
    private var lastTime: CFTimeInterval?
    var world: RideWorld = .azure {
        didSet {
            // Reimporting a route can improve its elevation without changing
            // the shared route ID. Refresh its geometry in that case too.
            guard world != oldValue || world.track !== oldValue.track else { return }
            if oldValue.track?.isRoaming == true { frameState.roam = nil }
            frameState.world = world
            frameState.slope = Float(world.grade(at:frameState.distance)/100)
            if !pack.isEmpty { refreshRiders() }
            needsDisplay = true
        }
    }
    var roam: RoamPose? {
        get { frameState.roam }
        set {
            if let p = newValue {
                guard length_squared(p.xy).isFinite, p.elevation.isFinite, p.bearing.isFinite,
                      p.grade.isFinite, p.curvature.isFinite else { return }
                if let old = frameState.roam, old.xy == p.xy, old.elevation == p.elevation,
                   old.bearing == p.bearing, old.grade == p.grade, old.curvature == p.curvature { return }
            } else if frameState.roam == nil { return }
            frameState.roam = newValue
            needsDisplay = true
        }
    }
    var scenery: RealScenerySnapshot? {
        didSet {
            guard oldValue?.revision != scenery?.revision || oldValue?.trackID != scenery?.trackID else { return }
            frameState.scenery = scenery
            needsDisplay = true
        }
    }
    var weather: RideWeather? {
        didSet {
            guard oldValue != weather else { return }
            frameState.weather = weather
            needsDisplay = true
        }
    }
    var green = false {
        didSet {
            guard oldValue != green else { return }
            frameState.green = green
            needsDisplay = true
        }
    }
    var traffic: TrafficPass? {
        didSet {
            guard traffic != oldValue else { return }
            frameState.traffic = traffic
            needsDisplay = true
        }
    }
    var parked: ParkedTraffic? {
        didSet {
            guard parked != oldValue else { return }
            frameState.parked = parked
            needsDisplay = true
        }
    }
    private var poses = [PackPose]()
    var pack: [PackPose] {
        get { poses }
        set {
            guard newValue != poses else { return }
            poses = newValue
            refreshRiders()
            needsDisplay = true
        }
    }

    private func refreshRiders() {
        let meters = frameState.meters
        frameState.pack.riders = poses.map {
            RenderedRider($0, world: world, meters: meters, time: frameState.time)
        }
    }

    func rideProjection(aspect: Float) -> simd_float4x4 {
        frameState.transforms(aspect, projectionOnly: true).0.projection
    }

    func riderOverlay(in size: CGSize, workout: Bool, videoIDs: Set<String>) -> RiderOverlay {
        let riders = frameState.pack.riders
        guard !frameState.isRoaming, !riders.isEmpty, size.width >= 620, size.height >= 400 else {
            return RiderOverlay()
        }
        let projection = rideProjection(aspect: Float(size.width / size.height))
        return RiderOverlay(riders: riders, projection: projection, size: size,
                            workout: workout, showNames: cameraMode != 4, videoIDs: videoIDs)
    }

    var ghost: LapGhostPose? {
        didSet {
            guard oldValue != ghost else { return }
            frameState.ghost = ghost
            needsDisplay = true
        }
    }
    private var equipped = RiderKit()
    var kit: RiderKit {
        get { equipped }
        set { configure(kit: newValue, body: frameState.body, bikeOnly: bikeOnly) }
    }
    var bikeOnly: Bool {
        get { frameState.bikeOnly }
        set { configure(kit: equipped, body: frameState.body, bikeOnly: newValue) }
    }
    var riderBody: RiderBody { frameState.body }

    // One rebuild per actual appearance change. Cadence only updates the
    // skeleton, including in the interactive Garage.
    func configure(kit: RiderKit, body: RiderBody, bikeOnly: Bool = false) {
        guard kit != equipped || body != frameState.body || bikeOnly != frameState.bikeOnly else { return }
        equipped = kit
        frameState.model = kit.model
        frameState.crankLength = kit.crankLength
        frameState.cosmetics = BikeCosmetics(kit: kit)
        frameState.ashTap = bikeOnly ? nil : AshTap(kit)
        frameState.body = body
        frameState.bikeOnly = bikeOnly
        renderer?.setKit(kit, bikeOnly: bikeOnly, body: body)
        needsDisplay = true
    }

    private var lastStudioFrame: CFTimeInterval?
    var studioRPM = 90
    var studioPlaying = false {
        didSet {
            guard oldValue != studioPlaying else { return }
            lastStudioFrame = nil
            isPaused = !studioPlaying
            enableSetNeedsDisplay = !studioPlaying
            needsDisplay = true
        }
    }

    func setStudioPhase(_ angle: Float, time: Float = 0) {
        frameState.time = time
        frameState.studioPhase = angle
        needsDisplay = true
    }

    var studioFocus = StudioFocus.full {
        didSet {
            guard oldValue != studioFocus else { return }
            frameState.focus = studioFocus
            needsDisplay = true
        }
    }
    var garageAzimuth: Double = 1.16 {
        didSet {
            guard oldValue != garageAzimuth else { return }
            frameState.azimuth = Float(garageAzimuth)
            needsDisplay = true
        }
    }
    var cameraMode: Int = 0 {
        didSet {
            if oldValue != cameraMode {
                frameState.mode = cameraMode
                needsDisplay = true
            }
        }
    }

    var aerialPreview: Bool {
        get { frameState.aerialPreview }
        set {
            guard newValue != frameState.aerialPreview else { return }
            frameState.aerialPreview = newValue
            needsDisplay = true
        }
    }

    #if os(iOS)
    private var needsDisplay: Bool {
        get { layer.needsDisplay() }
        set { if newValue { setNeedsDisplay() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Bound color/depth bandwidth on Retina displays. SwiftUI stays native.
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return }
        let scale = min(contentScaleFactor, 1600 / longest)
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if size != drawableSize { drawableSize = size }
    }
    #endif

    var graphics: RideGraphics {
        didSet {
            #if os(macOS)
            guard let device else { return }
            budget = RideFrameBudget()
            setUHD(graphics.requestsUHD(on: device))
            #endif
        }
    }

    #if os(macOS)
    private var budget = RideFrameBudget()
    var usingUHD: Bool { renderer?.maps.uhd == true }

    private func setUHD(_ enabled: Bool) {
        guard let renderer, renderer.maps.uhd != enabled else { return }
        renderer.setUHD(enabled)
        autoResizeDrawable = !usingUHD
        updateResolution()
        needsDisplay = true
    }

    private func updateResolution() {
        guard let window, bounds.width > 0, bounds.height > 0 else { return }
        let size = RideGraphics.drawableSize(points: bounds.size, backingScale: window.backingScaleFactor,
                                             uhd: usingUHD)
        if drawableSize != size { drawableSize = size }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if usingUHD { updateResolution() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if usingUHD { updateResolution() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if usingUHD { updateResolution() }
    }
    #endif

    init(frame: CGRect, graphics: RideGraphics = .standard) {
        self.graphics = graphics
        let gpu = MTLCreateSystemDefaultDevice()
        super.init(frame: frame, device: gpu)
        isPaused = true
        enableSetNeedsDisplay = true
        guard let gpu else { showError("A Metal-capable GPU is required."); return }
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        clearDepth = 0
        #if os(macOS)
        sampleCount = gpu.supportsTextureSampleCount(4) ? 4 : 1
        #else
        autoResizeDrawable = false
        sampleCount = 1
        preferredFramesPerSecond = 30
        #endif
        do {
            renderer = try RideRenderer(gpu: gpu, samples: sampleCount, uhd: graphics.requestsUHD(on: gpu))
            #if os(macOS)
            autoResizeDrawable = !usingUHD
            #endif
            delegate = self
        } catch { showError(error.localizedDescription) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func showError(_ message: String) {
        #if os(macOS)
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = bounds.insetBy(dx: 30,dy: 30)
        label.autoresizingMask = [.width,.height]
        #else
        let label = UILabel(frame: bounds.insetBy(dx: 30, dy: 30))
        label.text = message
        label.numberOfLines = 0
        label.textColor = .white
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        addSubview(label)
    }

    func update(distance: Double, speed: Double, cadence: Double, grade: Double,
                phase: Double = 0.92, effort: Double = 0.5, pack: [PackPose]? = nil) {
        let now = CACurrentMediaTime()
        defer { lastTime = now }
        if frameState.distance == distance, speed == 0, frameState.speed == 0, cadence == 0, frameState.cadence == 0 {
            // Remote riders continue to move while the local bike is stopped.
            if let pack { self.pack = pack }
            return
        }
        let dt = min(now - (lastTime ?? now), 0.1)
        frameState.phase = Float(phase)
        frameState.effort = Float(min(2, max(0, effort)))
        frameState.distance = distance
        frameState.speed = Float(speed)
        frameState.cadence = Float(cadence)
        frameState.time += Float(dt)
        frameState.slope = Float(grade / 100)
        if let pack { poses = pack }
        if !poses.isEmpty || !frameState.pack.riders.isEmpty { refreshRiders() }
        needsDisplay = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Also used by the offscreen ride benchmark, without presenting or reading back pixels.
    func encodeFrame(_ pass: MTLRenderPassDescriptor, size: CGSize) -> MTLCommandBuffer? {
        renderer?.draw(frameState, pass, size)
    }

    func draw(in view: MTKView) {
        if cameraMode == 3 && studioPlaying {
            let time = CACurrentMediaTime()
            let dt = min(0.1, time - (lastStudioFrame ?? time))
            lastStudioFrame = time
            frameState.time += Float(dt)
            frameState.studioPhase = PedalPreview.advance(phase: frameState.studioPhase, seconds: dt, rpm: studioRPM)
        }
        guard let pass = currentRenderPassDescriptor, let display = currentDrawable,
              let cmd = encodeFrame(pass, size: drawableSize) else { return }
        #if os(macOS)
        if graphics == .auto && usingUHD {
            cmd.addCompletedHandler { [weak self] buffer in
                let elapsed = buffer.gpuEndTime - buffer.gpuStartTime
                Task { @MainActor in
                    guard let self, self.graphics == .auto, self.usingUHD else { return }
                    if self.budget.overloaded(seconds: elapsed) { self.setUHD(false) }
                }
            }
        }
        #endif
        cmd.present(display)
        cmd.commit()
    }

    /// Synchronous offscreen frame, for previews and deterministic visual checks.
    func snapshot() -> NSImage {
        #if os(macOS)
        guard let image = renderer?.snapshot(frameState, size: bounds.size) else { return NSImage(size: bounds.size) }
        return image
        #else
        return renderer?.snapshot(frameState, size: bounds.size) ?? UIImage()
        #endif
    }
}

enum PedalPreview {
    static func advance(phase: Float, seconds: Double, rpm: Int) -> Float {
        let turn = 2 * Float.pi
        return (phase + Float(seconds * Double(rpm) / 60) * turn).truncatingRemainder(dividingBy: turn)
    }

    // All model ratios are whole numbers, so one crank revolution restores
    // both wheel orientations at the wrap point.
    static func roll(phase: Float, model: ClubBike) -> Float {
        0.42 + (phase - 1.84) * BikeRunningGear.ratio(model)
    }
}

enum RiderMotion {
    // The upper lid closes quickly and returns a little more slowly.
    static func blink(at time: Float) -> Float {
        let t = time.truncatingRemainder(dividingBy: 11.6)
        for start: Float in [1.32, 5.85, 8.67] where t >= start && t < start + 0.22 {
            let u = (t-start)
            let a = min(1, u / 0.076, (0.22-u) / 0.13)
            return a * a * (3 - 2*a)
        }
        return 0
    }
}

private struct RideCamera {
    var scenery: RealScenerySnapshot?
    var roam: RoamPose?
    var weather: RideWeather?
    var world: RideWorld = .azure
    let pack = RiderFrames()
    var traffic: TrafficPass?
    var parked: ParkedTraffic?
    var green = false
    var model: ClubBike = .terraRace
    var crankLength = ClubBike.terraRace.fit.crankLength
    var cosmetics = BikeCosmetics()
    var ashTap: AshTap?
    var body = RiderBody.standard
    var studioPhase: Float = 1.84
    var bikeOnly = false
    var effort: Float = 0.5
    var distance: Double = 0
    var phase: Float = 0.92
    var cadence: Float = 0
    var speed: Float = 0
    var slope: Float = Float(RideRoute.grade(at: 0) / 100)
    var time: Float = 0
    var mode: Int = 0
    var aerialPreview = false
    var ghost: LapGhostPose?
    var focus = StudioFocus.full
    var azimuth: Float = 1.16
    var isRoaming: Bool { world.track?.isRoaming == true }
    var meters: Float { Float(world.track == nil ? distance.truncatingRemainder(dividingBy: world.length) : distance) }
    private var underglow: SIMD4<Float> { cosmetics.glow?.uniform(at: model.fit.crank.z) ?? .zero }

    func ghostJoints() -> [simd_float4x4]? {
        guard mode != 3, !isRoaming, let ghost, ghost.phase.isFinite, ghost.cadence.isFinite,
              ghost.speed.isFinite else { return nil }
        let gap = ghost.distance - distance
        guard (-7...100).contains(gap) else { return nil }
        // Keep both models in the same scene coordinates while crossing a lap seam.
        let s = meters + Float(gap)
        let (r, bend) = world.riderTurn(at: s)
        let normal = normalize(cross(r.right, r.forward))
        let speed = Float(ghost.speed)
        let lean = world.riderLean(bend: bend, speed: speed)
        let ghostLane: Float = world == .glenmore ? Float(Drafting.lane) + 1.15 : -0.48
        let bike = pose(world.riderPosition(r, lane: ghostLane), x:r.right, y:normal, z:-r.forward) * spin(-lean,south)
        let crank = Float(ghost.phase.truncatingRemainder(dividingBy: 2 * .pi))
        let roll = Float((ghost.distance / Double(model.fit.wheelRadius)).truncatingRemainder(dividingBy: 2 * .pi))
        return Array(repeating: matrix_identity_float4x4, count: 4)
            + Cyclist.skeleton(bike, phase: crank, roll: roll, activity: min(1.6,max(0,Float(ghost.cadence)/90)), model: model,
                               crankLength: crankLength, body: body, ashTap: ashTap)
    }

    private func showroom(_ aspect: Float) -> (SceneFrame, [simd_float4x4]) {
        let bike = spin(-azimuth,up) * pose(south*0.045)
        let roll = PedalPreview.roll(phase:studioPhase, model:model)
        let skeleton = Cyclist.skeleton(bike, phase:studioPhase, roll:roll, activity:bikeOnly ? 0 : 0.67, model:model,
                                        crankLength:crankLength, body:body, time:time, ashTap:ashTap)
        let shot = focus.shot(bikeOnly:bikeOnly, fit:model.fit, skeleton:skeleton, angle:azimuth, cosmetics:cosmetics)
        let eye = shot.target + V3(0,sin(shot.pitch),cos(shot.pitch))*StudioFocus.eyeDistance
        let look = normalize(shot.target-eye)
        let above = cross(east,look)
        let view = pose(eye, x:east, y:above, z:-look).inverse
        let tangent = max(shot.halfHeight,shot.halfWidth/aspect)/StudioFocus.eyeDistance
        let projection = simd_float4x4(.init(1/(tangent*aspect),0,0,0), .init(0,1/tangent,0,0),
                                        .init(0,0,0,-1), .init(0,0,0.03,0))
        let sun = normalize(V3(-0.48,1,0.68))
        let lightX = normalize(cross(up,sun))
        let lightView = pose(up*0.68, x:lightX, y:cross(sun,lightX), z:sun).inverse
        let projectionLight = simd_float4x4(.init(0.55,0,0,0), .init(0,0.55,0,0),
                                            .init(0,0,0.13,0), .init(0,0,0.5,1))
        let frame = SceneFrame(projection: projection * view, light: matrix_identity_float4x4,
                               bikeLight: projectionLight * lightView, bike: bike.inverse,
                               eye: .init(eye,0), sun: .init(sun,time),
                               across: .init(east*(tangent*aspect),0), above: .init(above*tangent,RiderMotion.blink(at: time)),
                               forward: .init(look,0),
                               atmosphere: .init(0,0,model.fit.rear.z,model.fit.front.z), underglow: underglow)
        let joints = Array(repeating: matrix_identity_float4x4, count: 4)
            + skeleton
        return (frame,joints)
    }

    func transforms(_ aspect: Float, projectionOnly: Bool = false, uhd: Bool = false) -> (SceneFrame, [simd_float4x4]) {
        if mode == 3 { return showroom(aspect) }
        let steering = isRoaming ? roam : nil
        let r: RoadPoint, bend: Float
        if isRoaming {
            r = steering?.roadPoint ?? world.sample(meters)
            bend = Float(steering?.curvature ?? 0)
        } else {
            (r, bend) = world.riderTurn(at: meters)
        }
        let fwd = r.forward
        let rider = isRoaming ? r.p : world.riderPosition(r)
        let terrainUp = normalize(cross(r.right, fwd))
        let lean = world.riderLean(bend: bend, speed: speed)
        let bike = pose(rider, x:r.right, y:terrainUp, z:-fwd) * spin(-lean,south)
        let wide = mode == 1, cockpit = mode == 2, profile = mode == 4
        let back: Float = cockpit ? -0.61 : (wide ? 7.6 : 5.32)
        let height: Float = cockpit ? 1.56 : (wide ? 3.24 : 2.13)
        var eye: V3, look: V3
        if aerialPreview && world == .glenmore {
            let center = (world.sample(0).p + world.sample(200).p) * 0.5
            eye = center + V3(100,111,37)
            look = normalize(center - eye)
        } else if aerialPreview {
            // Look along the route from above the roofs. Keep the horizon
            // level on steep climbs and leave the live ride camera untouched.
            let heading = normalize(cross(up, r.right))
            eye = rider + up * 54 - heading * 30 - r.right * 12
            look = normalize(rider + heading * 12 - eye)
        } else if profile {
            let offset = r.right * Float(2.15) - fwd * Float(0.28)
            let rise: Float = world == .glenmore ? 2.15 * tan(Velodrome.bank(r)) : 0
            eye = rider + offset + terrainUp * (1.03 + rise)
            let target = rider + terrainUp * Float(0.94) + fwd * Float(0.12)
            look = normalize(target - eye)
        } else {
            // Chase follows the bike's smoothed heading. Turning the lens
            // farther into a bend would push the player off the centreline.
            let side: Float = wide ? -2.35 : 0
            eye = rider - fwd*back + r.right*side + terrainUp*height
            let h = normalize(cross(up,r.right))
            let pitch: Float = cockpit ? 0.044 : (wide ? 0.153 : 0.105)
            let incline = steering.map { Float($0.grade/100) } ?? slope
            let turn = isRoaming ? min(0.16,max(-0.16,bend*1.6)) : bend*1.6
            let yaw: Float = wide ? turn - side / 9 : (cockpit ? turn : 0)
            look = normalize(h + up*(incline - pitch) + r.right*yaw)
            if !cockpit, let gate = world.track?.outbound?.length {
                // Keep the chase camera inside the goalposts as it swings
                // through 180 degrees. Ease in and out over the last 8 m.
                let gap = max(gate - distance, distance - gate - RealTrack.turnLength)
                let t = Float(max(0, min(1, 1 - gap / 8)))
                let blend = t*t*(3 - 2*t)
                let offset = h * Float(2.85) + r.right * (wide ? Float(0.56) : 0)
                let close = rider - offset + up * Float(2.2)
                eye += (close - eye) * blend
                let focus = normalize(offset - up * Float(1.16))
                look = normalize(look + (focus - look) * blend)
            }
        }
        let surface = isRoaming && scenery?.trackID == world.track?.id ? scenery?.roamSurface : nil
        if let surface, !cockpit {
            // Pull in and lift the chase camera before a turn would put it
            // inside a building. The rider's true position never changes.
            let offset = eye-rider
            let count = max(1,Int(ceil(length(offset)/0.38)))
            for i in 1...count {
                let p = rider+offset*(Float(i)/Float(count))
                if surface.insideBuilding(SceneryPoint(Double(p.x),-Double(p.z))) {
                    let t = max(0,Float(i-1)/Float(count)-0.055)
                    eye = rider + offset*t + up*(3.25*(1-t))
                    look = normalize(rider + up*0.91 + fwd*0.25 - eye)
                    break
                }
            }
        }
        let right = normalize(cross(look,up))
        let above = cross(right,look)
        let view = pose(eye,x:right,y:above,z:-look).inverse
        let tangent: Float = profile ? 0.64 : (cockpit ? 0.6 : (wide ? 0.511 : 0.452))
        // Reversed infinite projection for stable details at the road surface.
        let projection = simd_float4x4(.init(1/(tangent*aspect),0,0,0), .init(0,1/tangent,0,0),
                                        .init(0,0,0,-1), .init(0,0,0.03,0))
        let sun: V3
        if let hour = weather?.manualHour, world.track != nil {
            // East at dawn, west at dusk. Keep a low fill light at night.
            let angle = Float(hour - 6) * .pi / 12
            sun = normalize(V3(cos(angle), max(0.18, sin(angle)), -0.53))
        } else if uhd && world.scenery == .azure {
            // Morning light from the water side of the coast.
            sun = normalize(V3(0.82,0.34,-1))
        } else if uhd && world.scenery == .ember {
            sun = normalize(V3(-0.56,0.32,-1))
        } else {
            sun = normalize(V3(-0.69,1,-0.53))
        }
        let target = rider + fwd*14
        let lightX = normalize(cross(up,sun))
        let lightY = cross(sun,lightX)
        let lightView = pose(target, x:lightX, y:lightY, z:sun).inverse
        let shadowScale: Float = 1 / (aerialPreview ? 54 : 35)
        let lightProjection = simd_float4x4(.init(shadowScale,0,0,0), .init(0,shadowScale,0,0),
                                            .init(0,0,1/142,0), .init(0,0,0.5,1))
        // A low sun can project the rider's shadow several metres back.
        let bikeLight = simd_float4x4(.init(0.47,0,0,0), .init(0,0.47,0,0),
                                        .init(0,0,uhd ? 0.045 : 0.13,0), .init(0,0,0.5,1))
        let bikeView = pose(rider+up*0.68, x:lightX, y:lightY, z:sun).inverse
        let frame = SceneFrame(projection: projection * view, light: lightProjection * lightView,
                               bikeLight: bikeLight * bikeView, bike: bike.inverse,
                               eye: .init(eye,1), sun: .init(sun,time),
                               across: .init(right*(tangent*aspect),0), above: .init(above*tangent,RiderMotion.blink(at: time)),
                               forward: .init(look,0), underglow: underglow)
        // Name labels only need the camera, so skip the second skeleton per frame.
        if projectionOnly { return (frame, []) }
        // The GPX horizon is 55 m below the route. An anchor has no minimum
        // elevation. Keep the floor under the wheels until the first map
        // arrives, then below even a steep valley or a below-sea-level ride.
        let horizonY: Float = isRoaming ? rider.y + (surface == nil ? 54.99 : -480) : 0
        let horizon = pose(.init(eye.x,horizonY,eye.z))
        var joints = [matrix_identity_float4x4, horizon, horizon, horizon]
        joints += Cyclist.skeleton(bike, phase: phase, roll: Float(distance / Double(model.fit.wheelRadius)),
                                   activity: min(1.6,cadence/90), model: model, crankLength: crankLength, effort: effort, body: body,
                                   time: time, gaze: -min(0.19,max(-0.19,bend*speed*0.7)), ashTap: ashTap,
                                   roadside:RoadsideGesture(parked))
        return (frame,joints)
    }
}

private struct SceneFrame {
    let projection: simd_float4x4
    var light, bikeLight: simd_float4x4
    let bike: simd_float4x4
    let eye, sun, across, above, forward: SIMD4<Float>
    var horizon = SIMD4<Float>(0.94,0.98,0.95,0)
    var zenith = SIMD4<Float>(0.03,0.60,0.97,0)
    var jersey = SIMD4<UInt32>.zero
    var atmosphere = SIMD4<Float>.zero
    var underglow = SIMD4<Float>.zero
    var uhd: UInt32 = 0

    mutating func lighting(_ world: RideWorld, weather: RideWeather?) {
        // Horizon alpha controls night ambience, zenith alpha controls sunset.
        switch world.scenery {
        case .real:
            guard let weather else { return }
            let clouds = Float(weather.clouds/100)
            let night: Float = weather.daylight ? 0 : 1
            if weather.daylight {
                horizon = .init(0.94-clouds*0.15,0.98-clouds*0.16,0.99-clouds*0.14,0)
                zenith = .init(0.06+clouds*0.42,0.59,0.97-clouds*0.29,0)
            } else {
                horizon = .init(0.24,0.30,0.46,night)
                zenith = .init(0.025,0.06,0.14,0)
            }
            if let hour = weather.manualHour {
                // Use the same dusk and night channels as the built-in worlds.
                let daylight = max(0, sin((Float(hour) - 6) * .pi / 12))
                let twilight = max(0, 1 - Float(min(abs(hour - 6), abs(hour - 18))) / 2.5)
                let warm = twilight * (1 - 0.65 * clouds)
                let dim = 1 - daylight
                horizon = .init(0.94 - 0.70 * dim + 0.71 * warm, 0.98 - 0.68 * dim + 0.19 * warm,
                                0.99 - 0.53 * dim, dim * (1 - 0.6 * twilight))
                zenith = .init(0.025 + 0.035 * daylight + 0.32 * warm + 0.38 * clouds * daylight,
                               0.06 + 0.53 * daylight, 0.14 + (0.83 - 0.29 * clouds) * daylight + 0.17 * warm, warm)
            }
            atmosphere = .init(clouds,horizon.w,Float(weather.precipitationIntensity),1)
        case .azure, .glenmore: break
        case .grandPrix:
            if world.circuit?.night == true {
                horizon = .init(0.33,0.28,0.46,1)
                zenith = .init(0.025,0.06,0.14,0)
            }
        case .dunes: horizon = .init(1,0.84,0.59,0); zenith = .init(0.16,0.64,0.86,0.18)
        case .fjord: horizon = .init(0.76,0.98,1,0); zenith = .init(0.10,0.37,0.64,0)
        case .alpine: horizon = .init(0.87,0.94,1,0); zenith = .init(0.12,0.34,0.82,0)
        case .blossom: horizon = .init(1,0.82,0.87,0); zenith = .init(0.40,0.59,0.99,0.12)
        case .canyon: horizon = .init(1,0.78,0.57,0); zenith = .init(0.36,0.56,0.91,0.36)
        case .ember: horizon = .init(1,0.37,0.18,0.31); zenith = .init(0.22,0.10,0.31,0.89)
        case .midnight: horizon = .init(0.37,0.21,0.58,1); zenith = .init(0.018,0.038,0.135,0)
        }
    }
}

private struct Batch {
    let buffer: MTLBuffer
    let count: Int
    let casterStart: Int

    init?(_ gpu: MTLDevice, _ mesh: WorldMesh, start: Int = 0) {
        count = mesh.vertices.count
        casterStart = start
        guard let upload = gpu.makeBuffer(bytes: mesh.vertices,
            length: count * MemoryLayout<WorldVertex>.stride, options:.storageModeShared) else { return nil }
        buffer = upload
    }

    func draw(_ encoder: MTLRenderCommandEncoder, shadow: Bool = false) {
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        let from = shadow ? casterStart : 0
        encoder.drawPrimitives(type:.triangle, vertexStart:from, vertexCount:count-from)
    }
}

private final class RideRenderer {
    private let gpu: MTLDevice
    private let queue: MTLCommandQueue
    private let opaque, sky, shadows: MTLRenderPipelineState
    private let ghostMask, ghostSurface, smoke: MTLRenderPipelineState
    private let depth, equalDepth, smokeDepth: MTLDepthStencilState
    private(set) var maps: RideShadowMaps
    private var backdrop: Batch
    private var world: RideWorld = .azure
    private var parkedMesh: (kind: ParkedTraffic.Kind, batch: Batch)?
    private var carMesh: (car: TrafficCar, batch: Batch)?
    private var clubMeshes = [ClubBike:Batch]()
    private var designs = [String:(RiderKit,Batch)]()
    private var cyclist: Batch
    private let samples: Int
    private var terrain: [Int: Batch] = [:]
    private var activeBlock: Int?
    private var circuitBlocks = [Int]()
    private var contextBatch: Batch?
    private var revision: Int?

    init(gpu: MTLDevice, samples: Int, uhd: Bool) throws {
        self.gpu = gpu
        self.samples = samples
        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .greater
        depthDesc.isDepthWriteEnabled = true
        guard let q = gpu.makeCommandQueue(), let depth = gpu.makeDepthStencilState(descriptor:depthDesc),
              let maps = RideShadowMaps(gpu: gpu, uhd: uhd) ?? (uhd ? RideShadowMaps(gpu: gpu, uhd: false) : nil),
              let backdrop = Batch(gpu,Coast.horizon()), let cyclist = Batch(gpu,Cyclist.mesh())
        else { throw CocoaError(.coderValueNotFound) }
        self.queue = q
        self.depth = depth
        depthDesc.isDepthWriteEnabled = false
        guard let smokeDepth = gpu.makeDepthStencilState(descriptor:depthDesc) else { throw CocoaError(.coderValueNotFound) }
        self.smokeDepth = smokeDepth
        depthDesc.depthCompareFunction = .equal
        guard let equalDepth = gpu.makeDepthStencilState(descriptor:depthDesc) else { throw CocoaError(.coderValueNotFound) }
        self.equalDepth = equalDepth
        self.maps = maps
        self.backdrop = backdrop
        self.cyclist = cyclist
        let library = try gpu.makeLibrary(source: RideShaders.source,options:nil)
        func pipeline(_ vertex: String, _ fragment: String? = nil, depthOnly: Bool = false,
                      blend: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name:vertex + "_vertex")
            descriptor.depthAttachmentPixelFormat = .depth32Float
            if !depthOnly {
                let color = descriptor.colorAttachments[0]!
                color.pixelFormat = .bgra8Unorm
                descriptor.rasterSampleCount = samples
                if let fragment {
                    descriptor.fragmentFunction = library.makeFunction(name:fragment + "_fragment")
                } else {
                    color.writeMask = []
                }
                if blend {
                    color.isBlendingEnabled = true
                    color.sourceRGBBlendFactor = .sourceAlpha
                    color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    color.sourceAlphaBlendFactor = .one
                    color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
            }
            return try gpu.makeRenderPipelineState(descriptor:descriptor)
        }
        sky = try pipeline("sky", "sky")
        opaque = try pipeline("scene", "scene")
        shadows = try pipeline("shadow",depthOnly:true)
        smoke = try pipeline("smoke", "smoke", blend:true)
        ghostMask = try pipeline("scene")
        ghostSurface = try pipeline("scene", "ghost", blend:true)
    }

    func setUHD(_ enabled: Bool) {
        if let next = RideShadowMaps(gpu: gpu, uhd: enabled) { maps = next }
    }

    func setKit(_ kit: RiderKit, bikeOnly: Bool, body: RiderBody) {
        var mesh = WorldMesh()
        if bikeOnly { BikeMesh.append(to: &mesh, kit: kit, body: body) }
        else { mesh = Cyclist.mesh(kit: kit, body: body) }
        if let model = Batch(gpu,mesh) { cyclist = model }
    }

    func draw(_ state: RideCamera, _ pass: MTLRenderPassDescriptor, _ size: CGSize) -> MTLCommandBuffer? {
        guard size.width > 0, size.height > 0, let cmd = queue.makeCommandBuffer() else { return nil }
        let drawWorld = state.mode != 3
        if drawWorld && (world != state.world || world.track !== state.world.track) {
            world = state.world
            activeBlock = nil
            terrain.removeAll()
            revision = nil
            contextBatch = nil
            if let next = Batch(gpu,Coast.horizon(world:world)) { backdrop = next }
        }
        let snapshot = state.scenery?.trackID == world.track?.id ? state.scenery : nil
        if drawWorld && revision != snapshot?.revision {
            if (revision == nil) != (snapshot == nil) {
                activeBlock = nil
                terrain.removeAll()
            }
            if let snapshot, !snapshot.context.vertices.isEmpty {
                contextBatch = Batch(gpu,snapshot.context,start:snapshot.shadowStart)
            } else {
                contextBatch = nil
            }
            revision = snapshot?.revision
        }
        // Cache a single road on an out-and-back. On return the visible
        // road lies at decreasing stations, including across block boundaries.
        let trip = world.track?.outbound == nil ? nil : world.track
        let station = trip?.roadDistance(at: state.distance) ?? Double(state.meters)
        let local = world.circuit == nil ? station : station.truncatingRemainder(dividingBy:world.length)
        let block = Int(floor(local / Double(Coast.block)))
        // The entire closed oval is visible across the infield. Draw each
        // section once, including shadows on both sides of the finish line.
        if let circuit = world.circuit, activeBlock != block {
            circuitBlocks = circuit.visibleBlocks(block)
        }
        let range = world.circuit != nil ? circuitBlocks : world == .glenmore
            ? Array(0..<(Int(world.length) / Coast.block))
            : Array((block - (trip == nil ? 1 : 5))...(block + 5))
        if drawWorld && !state.isRoaming && activeBlock != block {
            activeBlock = block
            terrain = terrain.filter { range.contains($0.key) }
            for i in range where terrain[i] == nil {
                let m: WorldMesh, start: Int
                if let track = world.track, let snapshot {
                    (m,start) = snapshot.segment(i,track:track)
                } else {
                    (m,start) = Coast.segment(i, world:world)
                }
                if !m.vertices.isEmpty { terrain[i] = Batch(gpu,m,start:start) }
            }
        }

        var (frame,joints) = state.transforms(Float(size.width / size.height), uhd: maps.uhd)
        if state.mode == 3 && state.focus != .full { frame.horizon.w = 1 }
        if drawWorld {
            frame.lighting(world,weather:state.weather)
            if maps.uhd {
                frame.uhd = 1
                // Lock static casters to the world grid as the camera moves.
                let halfSize = Float(maps.world.width) / 2
                frame.light.columns.3.x = (frame.light.columns.3.x * halfSize).rounded() / halfSize
                frame.light.columns.3.y = (frame.light.columns.3.y * halfSize).rounded() / halfSize
            }
            if state.green { frame.jersey.x = RiderPack.jersey | 0x01000000 }
        }
        func bind(_ encoder: MTLRenderCommandEncoder) {
            encoder.setVertexBytes(&frame,length:MemoryLayout<SceneFrame>.stride,index:1)
            joints.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
            }
        }
        var traffic = [(batch: Batch, bones: [simd_float4x4], gap: Double)]()
        func visible(_ gap: Double) -> Bool {
            drawWorld && !state.isRoaming && gap < 100 &&
                (world.track == nil || state.distance + gap < world.length)
        }
        if let pass = state.traffic, visible(pass.gap) {
            if carMesh?.car != pass.car {
                carMesh = Batch(gpu,pass.car.mesh()).map { (pass.car,$0) }
            }
            if let mesh = carMesh {
                let bones = pass.joints(world:state.world,meters:state.meters,distance:state.distance,speed:state.speed)
                traffic.append((mesh.batch,bones,pass.gap))
            }
        }
        if let object = state.parked, visible(object.gap) {
            if parkedMesh?.kind != object.kind {
                parkedMesh = Batch(gpu,object.kind.mesh()).map { (object.kind,$0) }
            }
            if let mesh = parkedMesh {
                traffic.append((mesh.batch,object.joints(world:world,meters:state.meters),object.gap))
            }
        }
        func drawTraffic(_ encoder: MTLRenderCommandEncoder, shadow: Bool = false) {
            for object in traffic where !shadow || object.gap < 60 {
                object.bones.withUnsafeBytes { bytes in
                    encoder.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
                }
                object.batch.draw(encoder)
            }
        }
        let riders = drawWorld && !state.isRoaming ? state.pack.riders : []
        if drawWorld {
            // Bound draw calls independently of the number of online users.
            // Discard departed riders and spread new custom mesh work across
            // frames. The first sight of a large pack still has a bounded cost.
            if !designs.isEmpty {
                var visibleDesigns = [String:RiderKit]()
                for rider in riders { visibleDesigns[rider.pose.id] = rider.pose.kit }
                designs = designs.filter { visibleDesigns[$0.key] == $0.value.0 }
            }
            var builtDesign = false
            for rendered in riders {
                let rider = rendered.pose
                if let kit = rider.kit, designs[rider.id] == nil, !builtDesign {
                    builtDesign = true
                    if let batch = Batch(gpu,Cyclist.mesh(kit:kit)) { designs[rider.id] = (kit,batch) }
                }
                let custom = designs[rider.id]?.1
                if custom == nil && clubMeshes[rider.model] == nil {
                    var stock = RiderKit.standard
                    stock.select(rider.model)
                    clubMeshes[rider.model] = Batch(gpu,Cyclist.mesh(kit:stock))
                }
            }
        }
        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = maps.world
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.clearDepth = 0
        shadowPass.depthAttachment.storeAction = .store
        if drawWorld {
            guard let map = cmd.makeRenderCommandEncoder(descriptor:shadowPass) else { return nil }
            map.setRenderPipelineState(shadows)
            map.setDepthStencilState(depth)
            bind(map)
            contextBatch?.draw(map,shadow:true)
            let shadowRange = world == .glenmore || world.circuit != nil ? range : Array((block-1)...(block+1))
            for i in shadowRange { terrain[i]?.draw(map,shadow:true) }
            if !traffic.isEmpty || (maps.uhd && !riders.isEmpty) {
                // Use the roadside projection for nearby articulated meshes.
                // Reuse the exact pose from the colour pass and rider labels.
                var caster = frame
                caster.bikeLight = frame.light
                map.setVertexBytes(&caster,length:MemoryLayout<SceneFrame>.stride,index:1)
                drawTraffic(map,shadow:true)
                if maps.uhd {
                    for rendered in riders where rendered.pose.gap < 60 {
                        let rider = rendered.pose
                        rendered.joints.withUnsafeBytes { bytes in
                            map.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
                        }
                        (designs[rider.id]?.1 ?? clubMeshes[rider.model])?.draw(map)
                    }
                }
            }
            map.endEncoding()
        }

        shadowPass.depthAttachment.texture = maps.bike
        guard let detail = cmd.makeRenderCommandEncoder(descriptor:shadowPass) else { return nil }
        detail.setRenderPipelineState(shadows)
        detail.setDepthStencilState(depth)
        bind(detail)
        cyclist.draw(detail)
        detail.endEncoding()

        guard let draw = cmd.makeRenderCommandEncoder(descriptor:pass) else { return nil }
        bind(draw)
        draw.setFragmentBytes(&frame,length:MemoryLayout<SceneFrame>.stride,index:1)
        draw.setFragmentTexture(maps.world,index:0)
        draw.setFragmentTexture(maps.bike,index:1)
        draw.setRenderPipelineState(sky)
        draw.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        draw.setRenderPipelineState(opaque)
        draw.setDepthStencilState(depth)
        var smokeSources = [RiderCigarette.SmokeSource]()
        if state.mode != 2 || state.aerialPreview {
            cyclist.draw(draw)
            if state.ashTap != nil { smokeSources.append(.init(joints: joints, speed: drawWorld ? state.speed : 0)) }
        }
        if drawWorld {
            for i in range { terrain[i]?.draw(draw) }
            contextBatch?.draw(draw)
            backdrop.draw(draw)
            if !traffic.isEmpty {
                drawTraffic(draw)
                bind(draw)
            }
            var peerFrame = frame
            for rendered in riders {
                let rider = rendered.pose
                let custom = designs[rider.id]?.1
                let bones = rendered.joints
                if custom != nil && rider.kit?.hasCigarette == true {
                    smokeSources.append(.init(joints: bones, speed: rider.speed))
                }
                peerFrame.jersey.x = custom == nil || rider.green ? rider.color | 0x01000000 : 0
                draw.setVertexBytes(&peerFrame, length:MemoryLayout<SceneFrame>.stride, index:1)
                bones.withUnsafeBytes { bytes in
                    draw.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
                }
                (custom ?? clubMeshes[rider.model])?.draw(draw)
            }
            if !riders.isEmpty { bind(draw) }
        }
        if drawWorld, let ghost = state.ghostJoints() {
            ghost.withUnsafeBytes { bytes in
                draw.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
            }
            // Resolve the nearest ghost surface before blending. This keeps
            // overlapped body parts translucent without showing interior faces.
            draw.setRenderPipelineState(ghostMask)
            cyclist.draw(draw)
            draw.setDepthStencilState(equalDepth)
            draw.setRenderPipelineState(ghostSurface)
            cyclist.draw(draw)
        }
        if !smokeSources.isEmpty {
            // One instanced draw for the visible riders. Test against the scene
            // depth without writing it, allowing overlapping wisps to blend.
            draw.setDepthStencilState(smokeDepth)
            draw.setRenderPipelineState(smoke)
            smokeSources.withUnsafeBytes { bytes in
                draw.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 0)
            }
            draw.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 2 * 32 * 6,
                                instanceCount: smokeSources.count)
        }
        draw.endEncoding()
        return cmd
    }

    func snapshot(_ state: RideCamera, size: CGSize) -> NSImage? {
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0 else { return nil }
        func texture(_ format: MTLPixelFormat, readable: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.usage = .renderTarget
            d.storageMode = readable ? .shared : .private
            if !readable && samples > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = samples
            }
            return gpu.makeTexture(descriptor:d)
        }
        let pass = MTLRenderPassDescriptor()
        guard let output = texture(.bgra8Unorm,readable:true), let depth = texture(.depth32Float),
              let color = pass.colorAttachments[0] else { return nil }
        if samples > 1 {
            guard let msaa = texture(.bgra8Unorm) else { return nil }
            color.texture = msaa
            color.resolveTexture = output
            color.storeAction = .multisampleResolve
        } else {
            color.texture = output
            color.storeAction = .store
        }
        color.loadAction = .clear
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 0
        guard let cmd = draw(state,pass,size) else { return nil }
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return nil }
        var pixels = Data(count:w*h*4)
        pixels.withUnsafeMutableBytes { raw in
            output.getBytes(raw.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data:pixels as CFData),
              let cg = CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                               space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:.init(rawValue:info),
                               provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
        else { return nil }
        #if os(macOS)
        return NSImage(cgImage:cg,size:size)
        #else
        return UIImage(cgImage: cg)
        #endif
    }
}

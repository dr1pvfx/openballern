import MetalKit
import simd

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
    var pack: [PackPose] = [] {
        didSet {
            guard oldValue != pack else { return }
            frameState.pack = pack
            needsDisplay = true
        }
    }
    struct Tag: Identifiable {
        let id, name: String
        let color: UInt32
        let point: CGPoint
    }

    /// Reuse the active camera projection, including the lap seam. Cull labels
    /// that would collide with the dashboard, the local rider or another name.
    func tags(in size: CGSize, workout: Bool) -> [Tag] {
        guard !frameState.isRoaming, !pack.isEmpty, cameraMode != 4, size.width >= 620, size.height >= 400 else { return [] }
        let projection = frameState.transforms(Float(size.width / size.height)).0.projection
        var tags = [Tag]()
        for rider in pack.sorted(by: { $0.gap < $1.gap }) where (0.5...38).contains(rider.gap) {
            let r = world.sample(frameState.meters + rider.gap)
            let p = projection * SIMD4<Float>(r.point(rider.lane,1.81),1)
            guard p.w > 0.1 else { continue }
            let point = CGPoint(x:CGFloat(1+p.x/p.w)*size.width/2, y:CGFloat(1-p.y/p.w)*size.height/2-12)
            guard (310...size.width-310).contains(point.x),
                  ((workout ? CGFloat(246) : 126)...size.height*0.68).contains(point.y),
                  !tags.contains(where: { abs($0.point.x-point.x)<130 && abs($0.point.y-point.y)<27 }) else { continue }
            tags.append(Tag(id:rider.id,name:rider.name,color:rider.color,point:point))
            if tags.count == 4 { break }
        }
        return tags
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
        frameState.body = body
        frameState.bikeOnly = bikeOnly
        renderer?.setKit(kit, bikeOnly: bikeOnly, body: body)
        needsDisplay = true
    }

    private var lastStudioFrame: CFTimeInterval?
    var studioCoastRPS = 0.0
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

    var mapYaw: Float? {
        get { frameState.mapYaw }
        set {
            guard newValue != frameState.mapYaw else { return }
            frameState.mapYaw = newValue
            needsDisplay = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        mapYaw == nil ? super.hitTest(point) : nil
    }

    init(frame: NSRect, mapSource: RideSceneView? = nil) {
        let gpu = mapSource?.device ?? MTLCreateSystemDefaultDevice()
        super.init(frame: frame, device: gpu)
        isPaused = true
        enableSetNeedsDisplay = true
        guard let gpu else { showError("A Metal-capable GPU is required."); return }
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        clearDepth = 0
        sampleCount = gpu.supportsTextureSampleCount(4) ? 4 : 1
        if let source = mapSource {
            // SwiftUI layers this view between MapKit and the HUD. Both
            // views use the same GPU resources, including the equipped kit.
            frameState.mapYaw = 0
            renderer = source.renderer
            equipped = source.kit
            frameState.model = equipped.model
            frameState.body = source.riderBody
            layer?.isOpaque = false
            clearColor = MTLClearColorMake(0, 0, 0, 0)
            delegate = self
            return
        }
        do {
            renderer = try RideRenderer(gpu: gpu, samples: sampleCount)
            delegate = self
        } catch { showError(error.localizedDescription) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func showError(_ message: String) {
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = bounds.insetBy(dx: 30,dy: 30)
        label.autoresizingMask = [.width,.height]
        addSubview(label)
    }

    func update(distance: Double, speed: Double, cadence: Double, grade: Double,
                phase: Double = 0.92, effort: Double = 0.5) {
        let now = CACurrentMediaTime()
        defer { lastTime = now }
        if frameState.distance == distance, speed == 0, frameState.speed == 0, cadence == 0, frameState.cadence == 0 { return }
        let dt = min(now - (lastTime ?? now), 0.1)
        frameState.phase = Float(phase)
        frameState.effort = Float(min(2, max(0, effort)))
        frameState.distance = distance
        frameState.speed = Float(speed)
        frameState.cadence = Float(cadence)
        frameState.time += Float(dt)
        frameState.slope = Float(grade / 100)
        needsDisplay = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        if cameraMode == 3 && studioPlaying {
            let time = CACurrentMediaTime()
            let dt = min(0.1, time - (lastStudioFrame ?? time))
            lastStudioFrame = time
            frameState.time += Float(dt)
            if studioCoastRPS > 0 {
                let angle = frameState.coastAngle + Float(dt * studioCoastRPS * 2 * .pi)
                frameState.coastAngle = angle.truncatingRemainder(dividingBy:2 * .pi)
            } else {
                frameState.studioPhase = PedalPreview.advance(phase: frameState.studioPhase, seconds: dt, rpm: studioRPM)
            }
        }
        guard let renderer, let pass = currentRenderPassDescriptor, let display = currentDrawable,
              let cmd = renderer.draw(frameState, pass, drawableSize) else { return }
        cmd.present(display)
        cmd.commit()
    }

    /// Synchronous offscreen frame, for previews and deterministic visual checks.
    func snapshot() -> NSImage {
        guard let image = renderer?.snapshot(frameState, size: bounds.size) else { return NSImage(size: bounds.size) }
        return image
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
    var mapYaw: Float?
    var scenery: RealScenerySnapshot?
    var roam: RoamPose?
    var weather: RideWeather?
    var world: RideWorld = .azure
    var pack = [PackPose]()
    var traffic: TrafficPass?
    var green = false
    var model: ClubBike = .terraRace
    var body = RiderBody.standard
    var studioPhase: Float = 1.84
    var coastAngle: Float = 0
    var bikeOnly = false
    var effort: Float = 0.5
    var distance: Double = 0
    var phase: Float = 0.92
    var cadence: Float = 0
    var speed: Float = 0
    var slope: Float = Float(RideRoute.grade(at: 0) / 100)
    var time: Float = 0
    var mode: Int = 0
    var ghost: LapGhostPose?
    var focus = StudioFocus.full
    var azimuth: Float = 1.16
    var isRoaming: Bool { world.track?.isRoaming == true }
    var meters: Float { Float(world.track == nil ? distance.truncatingRemainder(dividingBy: world.length) : distance) }

    func ghostJoints() -> [simd_float4x4]? {
        guard mode != 3, !isRoaming, let ghost, ghost.phase.isFinite, ghost.cadence.isFinite,
              ghost.speed.isFinite else { return nil }
        let gap = ghost.distance - distance
        guard (-7...100).contains(gap) else { return nil }
        // Keep both models in the same scene coordinates while crossing a lap seam.
        let s = meters + Float(gap)
        let r = world.sample(s)
        let normal = normalize(cross(r.right, r.forward))
        let bend = dot(world.sample(s+5).forward, r.right) / 5
        let speed = Float(ghost.speed)
        let lean = min(0.23,max(-0.23,bend * speed * speed / 9.81))
        let bike = pose(r.point(-0.48), x:r.right, y:normal, z:-r.forward) * spin(-lean,south)
        let crank = Float(ghost.phase.truncatingRemainder(dividingBy: 2 * .pi))
        let roll = Float((ghost.distance / Double(model.fit.wheelRadius)).truncatingRemainder(dividingBy: 2 * .pi))
        return Array(repeating: matrix_identity_float4x4, count: 4)
            + Cyclist.skeleton(bike, phase: crank, roll: roll, activity: min(1.6,max(0,Float(ghost.cadence)/90)), model: model, body: body)
    }

    private func showroom(_ aspect: Float) -> (SceneFrame, [simd_float4x4]) {
        let bike = spin(-azimuth,up) * pose(south*0.045)
        let roll = PedalPreview.roll(phase:studioPhase, model:model) + coastAngle
        let skeleton = Cyclist.skeleton(bike, phase:studioPhase, roll:roll, activity:bikeOnly ? 0 : 0.67, model:model, body:body, time:time)
        let shot = focus.shot(bikeOnly:bikeOnly, fit:model.fit, skeleton:skeleton, angle:azimuth)
        let eye = shot.target + V3(0,sin(shot.pitch),cos(shot.pitch))*4.3
        let look = normalize(shot.target-eye)
        let above = cross(east,look)
        let view = pose(eye, x:east, y:above, z:-look).inverse
        let tangent = max(shot.halfHeight,shot.halfWidth/aspect)/4.3
        let projection = simd_float4x4(.init(1/(tangent*aspect),0,0,0), .init(0,1/tangent,0,0),
                                        .init(0,0,0,-1), .init(0,0,0.03,0))
        let sun = normalize(V3(-0.48,1,0.68))
        let lightX = normalize(cross(up,sun))
        let lightView = pose(up*0.68, x:lightX, y:cross(sun,lightX), z:sun).inverse
        let projectionLight = simd_float4x4(.init(0.55,0,0,0), .init(0,0.55,0,0),
                                            .init(0,0,0.13,0), .init(0,0,0.5,1))
        let frame = SceneFrame(projection: projection * view, light: matrix_identity_float4x4,
                               bikeLight: projectionLight * lightView, bike: bike.inverse,
                               eye: .init(eye,0), sun: .init(sun,0),
                               across: .init(east*(tangent*aspect),0), above: .init(above*tangent,RiderMotion.blink(at: time)),
                               forward: .init(look,0),
                               atmosphere: .init(0,0,model.fit.rear.z,model.fit.front.z))
        let joints = Array(repeating: matrix_identity_float4x4, count: 4)
            + skeleton
        return (frame,joints)
    }

    func transforms(_ aspect: Float) -> (SceneFrame, [simd_float4x4]) {
        if mode == 3 { return showroom(aspect) }
        let steering = isRoaming ? roam : nil
        let r = steering?.roadPoint ?? world.sample(meters)
        let fwd = r.forward
        let rider = mapYaw == nil ? (isRoaming ? r.p : r.point(1.48)) : .zero
        let terrainUp = normalize(cross(r.right, fwd))
        let bend: Float
        if isRoaming { bend = Float(steering?.curvature ?? 0) }
        else { bend = dot(world.sample(meters+5).forward,r.right) / 5 }
        let load = bend * speed * speed / 9.81
        let lean = isRoaming ? min(0.43,max(-0.43,atan(load))) : min(0.23,max(-0.23,load))
        let basis = mapYaw.map { spin(-$0, up) } ?? pose(rider, x:r.right, y:terrainUp, z:-fwd)
        let bike = basis * spin(-lean,south)
        let wide = mode == 1, cockpit = mode == 2, profile = mode == 4
        let back: Float = cockpit ? -0.61 : (wide ? 7.6 : 5.32)
        let height: Float = cockpit ? 1.56 : (wide ? 3.24 : 2.13)
        let side: Float = wide ? -2.35 : (cockpit ? 0 : -0.72)
        // Stay just inside the road edge, away from guardrails and trees.
        var eye: V3, look: V3
        if mapYaw != nil {
            // MapKit's camera points down from the vertical. Use the same
            // eye and 30° vertical field of view, in rider-local metres.
            let tilt = RealMapCamera.Frame.pitchRadians
            eye = V3(0, RealMapCamera.Frame.height, RealMapCamera.Frame.setback)
            look = V3(0, -cos(tilt), -sin(tilt))
        } else if profile {
            let offset = r.right * Float(2.15) - fwd * Float(0.28)
            eye = rider + offset + terrainUp * Float(1.03)
            let target = rider + terrainUp * Float(0.94) + fwd * Float(0.12)
            look = normalize(target - eye)
        } else {
            eye = rider - fwd*back + r.right*side + terrainUp*height
            let h = normalize(cross(up,r.right))
            let pitch: Float = cockpit ? 0.044 : (wide ? 0.153 : 0.105)
            let incline = steering.map { Float($0.grade/100) } ?? slope
            let turn = isRoaming ? min(0.16,max(-0.16,bend*1.6)) : bend*1.6
            look = normalize(h + up*(incline - pitch) + r.right*(turn-side/(wide ? 9 : 5.5)))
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
        let gameTangent: Float = profile ? 0.64 : (cockpit ? 0.6 : (wide ? 0.511 : 0.452))
        let tangent = mapYaw == nil ? gameTangent : tan(Float.pi / 12)
        // Reversed infinite projection for stable details at the road surface.
        let projection = simd_float4x4(.init(1/(tangent*aspect),0,0,0), .init(0,1/tangent,0,0),
                                        .init(0,0,0,-1), .init(0,0,0.03,0))
        let sun = normalize(V3(-0.69,1,-0.53))
        let target = rider + fwd*14
        let lightX = normalize(cross(up,sun))
        let lightY = cross(sun,lightX)
        let lightView = pose(target, x:lightX, y:lightY, z:sun).inverse
        let lightProjection = simd_float4x4(.init(1/35,0,0,0), .init(0,1/35,0,0),
                                            .init(0,0,1/142,0), .init(0,0,0.5,1))
        let bikeLight = simd_float4x4(.init(0.47,0,0,0), .init(0,0.47,0,0),
                                        .init(0,0,0.13,0), .init(0,0,0.5,1))
        let bikeView = pose(rider+up*0.68, x:lightX, y:lightY, z:sun).inverse
        let frame = SceneFrame(projection: projection * view, light: lightProjection * lightView,
                               bikeLight: bikeLight * bikeView, bike: bike.inverse,
                               eye: .init(eye,mapYaw == nil ? 1 : -1), sun: .init(sun,time),
                               across: .init(right*(tangent*aspect),0), above: .init(above*tangent,RiderMotion.blink(at: time)),
                               forward: .init(look,0))
        // The GPX horizon is 55 m below the route. An anchor has no minimum
        // elevation. Keep the floor under the wheels until the first map
        // arrives, then below even a steep valley or a below-sea-level ride.
        let horizonY: Float = isRoaming ? rider.y + (surface == nil ? 54.99 : -480) : 0
        let horizon = pose(.init(eye.x,horizonY,eye.z))
        var joints = [matrix_identity_float4x4, horizon, horizon, horizon]
        joints += Cyclist.skeleton(bike, phase: phase, roll: Float(distance / Double(model.fit.wheelRadius)),
                                   activity: min(1.6,cadence/90), model: model, effort: effort, body: body,
                                   time: time, gaze: -min(0.19,max(-0.19,bend*speed*0.7)))
        return (frame,joints)
    }
}

private struct SceneFrame {
    let projection, light: simd_float4x4
    var bikeLight: simd_float4x4
    let bike: simd_float4x4
    let eye, sun, across, above, forward: SIMD4<Float>
    var horizon = SIMD4<Float>(0.94,0.98,0.95,0)
    var zenith = SIMD4<Float>(0.03,0.60,0.97,0)
    var jersey = SIMD4<UInt32>.zero
    var atmosphere = SIMD4<Float>.zero

    mutating func lighting(_ world: RideWorld, weather: RideWeather?) {
        // Horizon alpha controls night ambience, zenith alpha controls sunset.
        switch world {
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
            atmosphere = .init(clouds,night,Float(min(1,weather.precipitation)),1)
        case .azure: break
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
    private let ghostMask, ghostSurface: MTLRenderPipelineState
    private let depth, equalDepth: MTLDepthStencilState
    private let atlas, bikeAtlas: MTLTexture
    private var backdrop: Batch
    private var world: RideWorld = .azure
    private var carMesh: (car: TrafficCar, batch: Batch)?
    private var clubMeshes = [ClubBike:Batch]()
    private var designs = [String:(RiderKit,Batch)]()
    private var cyclist: Batch
    private let samples: Int
    private var terrain: [Int: Batch] = [:]
    private var activeBlock: Int?
    private var contextBatch: Batch?
    private var revision: Int?

    init(gpu: MTLDevice, samples: Int) throws {
        self.gpu = gpu
        self.samples = samples
        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .greater
        depthDesc.isDepthWriteEnabled = true
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,
                                width:2048,height:2048,mipmapped:false)
        texture.storageMode = .private
        texture.usage = [.renderTarget,.shaderRead]
        guard let q = gpu.makeCommandQueue(), let depth = gpu.makeDepthStencilState(descriptor:depthDesc),
              let atlas = gpu.makeTexture(descriptor:texture),
              let backdrop = Batch(gpu,Coast.horizon()), let cyclist = Batch(gpu,Cyclist.mesh())
        else { throw CocoaError(.coderValueNotFound) }
        self.queue = q
        self.depth = depth
        depthDesc.depthCompareFunction = .equal
        depthDesc.isDepthWriteEnabled = false
        guard let equalDepth = gpu.makeDepthStencilState(descriptor:depthDesc) else { throw CocoaError(.coderValueNotFound) }
        self.equalDepth = equalDepth
        self.atlas = atlas
        texture.width = 1280
        texture.height = 1280
        guard let bikeAtlas = gpu.makeTexture(descriptor:texture) else { throw CocoaError(.coderValueNotFound) }
        self.bikeAtlas = bikeAtlas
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
        ghostMask = try pipeline("scene")
        ghostSurface = try pipeline("scene", "ghost", blend:true)
    }

    func setKit(_ kit: RiderKit, bikeOnly: Bool, body: RiderBody) {
        var mesh = WorldMesh()
        if bikeOnly { BikeMesh.append(to: &mesh, kit: kit, body: body) }
        else { mesh = Cyclist.mesh(kit: kit, body: body) }
        if let model = Batch(gpu,mesh) { cyclist = model }
    }

    func draw(_ state: RideCamera, _ pass: MTLRenderPassDescriptor, _ size: CGSize) -> MTLCommandBuffer? {
        guard size.width > 0, size.height > 0, let cmd = queue.makeCommandBuffer() else { return nil }
        let drawWorld = state.mode != 3 && state.mapYaw == nil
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
            contextBatch = snapshot.flatMap { $0.context.vertices.isEmpty ? nil : Batch(gpu,$0.context,start:$0.shadowStart) }
            revision = snapshot?.revision
        }
        let block = Int(floor(state.meters / Float(Coast.block)))
        let range = (block-1)...(block+5)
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

        var (frame,joints) = state.transforms(Float(size.width / size.height))
        if state.mode == 3 && state.focus != .full { frame.horizon.w = 1 }
        if state.mode != 3 {
            if drawWorld { frame.lighting(world,weather:state.weather) }
            if state.green { frame.jersey.x = RiderPack.jersey | 0x01000000 }
        }
        func bind(_ encoder: MTLRenderCommandEncoder) {
            encoder.setVertexBytes(&frame,length:MemoryLayout<SceneFrame>.stride,index:1)
            joints.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
            }
        }
        var carBones = [simd_float4x4]()
        if drawWorld, !state.isRoaming, let pass = state.traffic {
            if carMesh?.car != pass.car {
                carMesh = Batch(gpu,pass.car.mesh()).map { (pass.car,$0) }
            }
            carBones = pass.joints(world:state.world,meters:state.meters,distance:state.distance,speed:state.speed)
        }
        func drawCar(_ encoder: MTLRenderCommandEncoder) {
            carBones.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
            }
            carMesh?.batch.draw(encoder)
        }
        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = atlas
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.clearDepth = 0
        shadowPass.depthAttachment.storeAction = .store
        if drawWorld {
            guard let map = cmd.makeRenderCommandEncoder(descriptor:shadowPass) else { return nil }
            map.setRenderPipelineState(shadows)
            map.setDepthStencilState(depth)
            bind(map)
            contextBatch?.draw(map,shadow:true)
            for i in (block-1)...(block+1) { terrain[i]?.draw(map,shadow:true) }
            if !carBones.isEmpty, let pass = state.traffic, pass.gap < 60 {
                // Articulated meshes normally use the rider's close-up light.
                // Project the whole car into the wider roadside shadow map.
                var carFrame = frame
                carFrame.bikeLight = frame.light
                map.setVertexBytes(&carFrame,length:MemoryLayout<SceneFrame>.stride,index:1)
                drawCar(map)
            }
            map.endEncoding()
        }

        shadowPass.depthAttachment.texture = bikeAtlas
        guard let detail = cmd.makeRenderCommandEncoder(descriptor:shadowPass) else { return nil }
        detail.setRenderPipelineState(shadows)
        detail.setDepthStencilState(depth)
        bind(detail)
        cyclist.draw(detail)
        detail.endEncoding()

        guard let draw = cmd.makeRenderCommandEncoder(descriptor:pass) else { return nil }
        bind(draw)
        draw.setFragmentBytes(&frame,length:MemoryLayout<SceneFrame>.stride,index:1)
        draw.setFragmentTexture(atlas,index:0)
        draw.setFragmentTexture(bikeAtlas,index:1)
        draw.setRenderPipelineState(sky)
        draw.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        draw.setRenderPipelineState(opaque)
        draw.setDepthStencilState(depth)
        if state.mode != 2 { cyclist.draw(draw) }
        if drawWorld {
            for i in range { terrain[i]?.draw(draw) }
            contextBatch?.draw(draw)
            backdrop.draw(draw)
            if !carBones.isEmpty {
                drawCar(draw)
                bind(draw)
            }
            // Bound draw calls independently of the number of online users.
            // Discard departed riders and spread new custom mesh work across
            // frames. The first sight of a large pack still has a bounded cost.
            designs = designs.filter { id, design in
                state.pack.contains { $0.id == id && $0.kit == design.0 }
            }
            var builtDesign = false
            var peerFrame = frame
            for rider in state.pack where !state.isRoaming {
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
                let bones = rider.joints(world:world, meters:state.meters)
                peerFrame.jersey.x = custom == nil || rider.green ? rider.color | 0x01000000 : 0
                draw.setVertexBytes(&peerFrame, length:MemoryLayout<SceneFrame>.stride, index:1)
                bones.withUnsafeBytes { bytes in
                    draw.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
                }
                (custom ?? clubMeshes[rider.model])?.draw(draw)
            }
            if !state.pack.isEmpty { bind(draw) }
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
        return NSImage(cgImage:cg,size:size)
    }
}

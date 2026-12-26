import MetalKit

enum RideGraphics: String, CaseIterable {
    case auto = "Auto", standard = "Standard", uhd = "UHD"

    #if os(macOS)
    static let key = "RideGraphics.quality"

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .auto
    }

    func requestsUHD(fastGPU: Bool, workingSet: UInt64, lowPower: Bool) -> Bool {
        switch self {
        case .standard: return false
        case .uhd: return true
        case .auto: return fastGPU && workingSet >= 3 * 1024 * 1024 * 1024 && !lowPower
        }
    }

    // Supersample 1× displays up to a 4K frame. Never reduce the native
    // pixel density on a larger Retina display. The HUD stays independent.
    static func drawableSize(points: CGSize, backingScale: CGFloat, uhd: Bool) -> CGSize {
        guard points.width > 0, points.height > 0 else { return .zero }
        let scale = uhd ? max(backingScale, min(2, 3840 / max(points.width, points.height),
                                               sqrt(3840 * 2160 / (points.width * points.height)))) : backingScale
        return CGSize(width: (scale * points.width).rounded(), height: (scale * points.height).rounded())
    }
    #endif

    func requestsUHD(on gpu: MTLDevice) -> Bool {
        #if os(macOS)
        // Apple silicon shares memory with the CPU. On Intel Macs, require
        // a discrete GPU with its own memory for automatic selection.
        let fast = gpu.supportsFamily(.apple7) || !gpu.hasUnifiedMemory
        return requestsUHD(fastGPU: fast && gpu.supportsTextureSampleCount(4),
                           workingSet: gpu.recommendedMaxWorkingSetSize,
                           lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        #else
        return false
        #endif
    }
}

#if os(macOS)
/// Use GPU work time, independent of display refresh, pauses and CPU load.
/// A few slow frames while entering a new section shouldn't change quality.
struct RideFrameBudget {
    private var slowFrames = 0

    mutating func overloaded(seconds: Double) -> Bool {
        guard seconds.isFinite, seconds > 0 else { return false }
        slowFrames = max(0, slowFrames + (seconds > 1.0 / 30 ? 1 : -2))
        return slowFrames >= 60
    }
}
#endif

/// Keep the two projections together so a failed allocation never leaves
/// the frame mixing resolutions. Metal retains the old maps for queued work.
struct RideShadowMaps {
    let world, bike: MTLTexture
    let uhd: Bool

    init?(gpu: MTLDevice, uhd: Bool) {
        #if os(iOS)
        let worldSize = 1024, bikeSize = 768
        #else
        let worldSize = uhd ? 4096 : 2048, bikeSize = uhd ? 2048 : 1280
        #endif
        func map(_ size: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: size, height: size, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            return gpu.makeTexture(descriptor: descriptor)
        }
        guard let world = map(worldSize), let bike = map(bikeSize) else { return nil }
        self.world = world
        self.bike = bike
        self.uhd = uhd
    }
}

import MetalKit
import SwiftUI

enum StudioFocus: String, CaseIterable {
    case full = "Full", jersey = "Jersey", head = "Face", frame = "Frame", drive = "Drive",
         crank = "Crank", cassette = "Cassette", hub = "Hub", bars = "Bars", front = "Front", rear = "Rear"
    static let eyeDistance: Float = 4.3

    struct Shot {
        let target: V3
        let halfWidth, halfHeight, pitch: Float
        init(_ target: V3, _ w: Float, _ h: Float, _ pitch: Float) {
            self.target = target
            self.halfWidth = w
            self.halfHeight = h
            self.pitch = pitch
        }
    }

    /// Use the actual articulated joints, so face and chest stay centred as
    /// the rider's lean and the bike's reach change between club frames.
    func shot(bikeOnly: Bool, fit: BikeFit, skeleton: [simd_float4x4], angle: Float,
              cosmetics: BikeCosmetics = BikeCosmetics()) -> Shot {
        func point(_ p: V3, joint: Int = 0) -> V3 {
            let v = skeleton[joint] * SIMD4<Float>(p,1)
            return V3(v.x,v.y,v.z)
        }
        switch self {
        case .full:
            let base: Shot
            if bikeOnly {
                base = Shot(up*0.51,1.02,0.64,0.13)
            } else {
                let center = max(0.76, (point(.zero, joint:11).y + 0.16)*0.5)
                base = Shot(up*center,1.03,center+0.20,0.17)
            }
            let accessories = cosmetics.previewPoints(fit).map { point($0) }
            guard !accessories.isEmpty else { return base }
            let above = V3(0,cos(base.pitch),-sin(base.pitch))
            let back = cross(east,above)
            let projectedY = dot(base.target, above)
            var left = -base.halfWidth, right = base.halfWidth
            var bottom = projectedY-base.halfHeight, top = projectedY+base.halfHeight
            for p in accessories {
                left = min(left, p.x-0.18)
                right = max(right, p.x+0.18)
                bottom = min(bottom, dot(p,above)-0.18)
                top = max(top, dot(p,above)+0.18)
            }
            let target = base.target + east*((left+right)*0.5) + above*((bottom+top)*0.5-projectedY)
            var width = (right-left)*0.5, height = (top-bottom)*0.5
            for p in accessories {
                let offset = p-target
                let scale = Self.eyeDistance/(Self.eyeDistance-dot(offset,back))
                width = max(width, abs(offset.x)*scale+0.18)
                height = max(height, abs(dot(offset,above))*scale+0.18)
            }
            return Shot(target,width,height,base.pitch)
        case .head: return Shot(point(up*0.025,joint:11),0.25,0.245,0.04)
        case .jersey: return Shot(point(up*0.385+south*0.04,joint:1),0.47,0.50,0.12+0.65*cos(angle))
        case .frame: return Shot(point((fit.crank+fit.head)*0.5+up*0.025),0.68,0.52,0.10)
        case .drive: return Shot(point(fit.crank+south*0.148),0.393,0.238,0.09)
        case .crank: return Shot(point(fit.crank+east*0.06),0.25,0.22,0.08)
        case .cassette: return Shot(point(fit.rear+east*0.07-up*0.058),0.19,0.17,0.15)
        case .hub: return Shot(point(fit.rear),0.20,0.17,0.14)
        case .bars: return Shot(point(fit.head+up*0.044-south*0.09),0.39,0.31,0.41)
        case .front: return Shot(point(fit.front),0.45,0.45,0.06)
        case .rear: return Shot(point(fit.rear),0.45,0.45,0.06)
        }
    }
}

@MainActor final class KitStudio: ObservableObject {
    private lazy var scene = RideSceneView(frame:.init(x:0,y:0,width:1050,height:1050))
    private var image: NSImage?

    func snapshot(kit: RiderKit, angle: Double, bikeOnly: Bool, focus: StudioFocus, aspect: CGFloat = 1, body: RiderBody = .standard) -> NSImage {
        let size = CGSize(width:1050,height:round(1050/aspect))
        if let image, image.size == size, scene.kit == kit, scene.garageAzimuth == angle,
           scene.riderBody == body, scene.bikeOnly == bikeOnly, scene.studioFocus == focus { return image }
        #if os(macOS)
        scene.setFrameSize(size)
        #else
        scene.frame.size = size
        #endif
        scene.configure(kit: kit, body: body, bikeOnly: bikeOnly)
        scene.garageAzimuth = angle
        scene.studioFocus = focus
        scene.cameraMode = 3
        let result = scene.snapshot()
        image = result
        return result
    }

    func preview(_ kit: RiderKit, _ view: String, body: RiderBody = .standard) -> Data? {
        let focus: StudioFocus = view == "jersey" ? .jersey : view == "rider" ? .head : .full
        let angle = view == "jersey" ? 0.08 : view == "rider" ? 2.58 : 1.52
        let image = snapshot(kit:kit, angle:angle, bikeOnly:view == "bike", focus:focus, body:body)
        #if os(macOS)
        guard let data = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:])
        #else
        return image.pngData()
        #endif
    }
}

/// The interactive editor draws straight to a Metal layer. Readback is only
/// needed for static exports and deterministic offscreen previews.
#if os(macOS)
typealias RideViewport = NSViewRepresentable
#endif

struct StudioViewport: RideViewport {
    let kit: RiderKit
    let riderBody: RiderBody
    let angle: Double
    let focus: StudioFocus
    let bikeOnly: Bool
    let playing: Bool
    let rpm: Int
    let coastRPS: Double

    func makeNSView(context: Context) -> RideSceneView {
        let scene = RideSceneView(frame: .init(x: 0, y: 0, width: 640, height: 540))
        scene.cameraMode = 3
        #if os(macOS)
        scene.preferredFramesPerSecond = 60
        #endif
        return scene
    }

    func updateNSView(_ scene: RideSceneView, context: Context) {
        scene.configure(kit: kit, body: riderBody, bikeOnly: bikeOnly)
        scene.studioFocus = focus
        scene.garageAzimuth = angle
        scene.studioRPM = rpm
        scene.studioCoastRPS = coastRPS
        scene.studioPlaying = playing || coastRPS > 0
    }

    static func dismantleNSView(_ scene: RideSceneView, coordinator: ()) {
        scene.studioPlaying = false
    }
}

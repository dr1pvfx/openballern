// Build with scripts/bike-paint.sh on a Mac with Metal and libwebp.
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import OpenZwift

@main @MainActor
enum BikePaint {
    static let width = 960, height = 560
    static let stride = width * 4
    static let size = height * stride
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let rgba = CGImageAlphaInfo.premultipliedLast.rawValue

    static func render(_ view: RideSceneView, _ bike: ClubBike, _ paint: String? = nil) throws -> [UInt8] {
        var kit = RiderKit.standard
        kit.select(bike)
        if let paint { kit = try DesignCatalog.applying(["frameColor":paint], to:kit) }
        view.kit = kit
        guard let image = view.snapshot().cgImage(forProposedRect:nil, context:nil, hints:nil),
              image.width == width, image.height == height else { throw CocoaError(.coderInvalidValue) }
        var result = [UInt8](repeating:0, count:size)
        try result.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data:raw.baseAddress, width:width, height:height, bitsPerComponent:8,
                                          bytesPerRow:stride, space:space, bitmapInfo:rgba) else {
                throw CocoaError(.coderInvalidValue)
            }
            context.draw(image, in:CGRect(x:0,y:0,width:width,height:height))
        }
        return result
    }

    static func write(_ data: [UInt8], to url: URL) throws {
        guard let provider = CGDataProvider(data:Data(data) as CFData),
              let image = CGImage(width:width, height:data.count / stride, bitsPerComponent:8, bitsPerPixel:32,
                                  bytesPerRow:stride, space:space, bitmapInfo:.init(rawValue:rgba), provider:provider,
                                  decode:nil, shouldInterpolate:false, intent:.defaultIntent),
              let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        let view = RideSceneView(frame:NSRect(x:0, y:0, width:width, height:height))
        view.cameraMode = 3
        view.garageAzimuth = 1.48
        view.bikeOnly = true
        for bike in ClubBike.allCases {
            try autoreleasepool {
                let stock = try render(view, bike)
                // Studio lighting is linear in pigment. The first two samples
                // measure its slope. The last crosses BikeMesh.contrast's
                // threshold and captures the lettering on a light frame.
                let samples = try ["#000000", "#7E7E7E", "#808080"].map { try render(view, bike, $0) }
                var mask = [UInt8](repeating:0, count:3 * size)
                var changed = 0
                for i in Swift.stride(from:0,to:size,by:4) {
                    let range = i..<(i+4)
                    guard samples.contains(where: { !$0[range].elementsEqual(stock[range]) }) else { continue }
                    changed += 1
                    for j in samples.indices {
                        let offset = i + size*j
                        mask[offset..<(offset+4)] = samples[j][range]
                    }
                }
                // Catch missing Metal rendering and camera or phase drift.
                guard (1000..<100000).contains(changed) else { throw CocoaError(.coderInvalidValue) }
                print("\(bike.id) · \(changed) painted pixels")
                try write(mask, to:dir.appendingPathComponent("paint-\(bike.id).png"))
            }
        }
    }
}

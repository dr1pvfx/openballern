import AppKit

// Compile with the same vector mark used by the app. No external icon files.
@main
enum AppIcon {
    static func main() throws {
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = base * scale
                let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                let context = NSGraphicsContext(bitmapImageRep: image)!
                NSGraphicsContext.current = context
                let cg = context.cgContext
                cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
                let badge = NSBezierPath(roundedRect: NSRect(x: 75, y: 75, width: 874, height: 874),
                                         xRadius: 202, yRadius: 202)
                NSGradient(starting: NSColor(srgbRed: 0.035, green: 0.06, blue: 0.126, alpha: 1),
                           ending: NSColor(srgbRed: 0.16, green: 0.27, blue: 0.42, alpha: 1))!.draw(in: badge, angle: 90)
                NSColor.white.withAlphaComponent(0.2).setStroke()
                badge.lineWidth = 5
                badge.stroke()
                cg.translateBy(x: 150, y: 912)
                cg.scaleBy(x: 1, y: -1)
                BallernMark.draw(in: cg, side: 800)
                NSGraphicsContext.restoreGraphicsState()
                let file = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
                try image.representation(using: .png, properties: [:])!.write(to: path.appendingPathComponent(file))
            }
        }
    }
}

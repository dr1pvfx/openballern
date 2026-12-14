// Offline reference renders. Run scripts/bikes.sh on a Mac with Metal.
import AppKit
@testable import OpenZwift

private func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, at point: CGPoint, color: NSColor = .white) {
    (text as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                       .foregroundColor: color])
}

private func save(_ image: NSImage, _ url: URL, jpeg: Bool = false) throws {
    guard let raw = image.tiffRepresentation, let rep = NSBitmapImageRep(data: raw),
          let data = rep.representation(using: jpeg ? .jpeg : .png, properties: [.compressionFactor: 0.96]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url)
}

@main @MainActor
enum BikePreviews {
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("--studio-motion") {
            try studioMotion(in: dir)
            return
        }
        let view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 960, height: 560))
        view.cameraMode = 3
        view.garageAzimuth = 1.48
        view.bikeOnly = true
        var kit = RiderKit.standard
        let pictures = try ClubBike.allCases.map { bike -> NSImage in
            kit.select(bike)
            view.kit = kit
            let image = view.snapshot()
            try save(image, dir.appendingPathComponent(bike.id + ".png"))
            return image
        }
        let sheet = NSImage(size: .init(width: 1464, height: 1646), flipped: false) { rect in
            NSColor(srgbRed: 0.022, green: 0.053, blue: 0.10, alpha: 1).setFill()
            rect.fill()
            let teal = NSColor(srgbRed: 0.34, green: 0.95, blue: 0.83, alpha: 1)
            label("openballern   /   GARAGE", 16, .bold, at: CGPoint(x: 48, y: 1535), color: teal)
            label("RSVE", 66, .heavy, at: CGPoint(x: 45, y: 1456))
            label("14 club bikes", 26, .medium, at: CGPoint(x: 48, y: 1418))
            for (i, bike) in ClubBike.allCases.enumerated() {
                let col = (i+1) % 3, row = (i+1) / 3
                let x = CGFloat(6 + col*486), y = CGFloat(6 + (4-row)*328)
                pictures[i].draw(in: .init(x: x, y: y+42, width: 480, height: 280))
                label(String(format:"%02d", i+1), 17, .heavy, at: .init(x: x+14, y: y+11), color: teal)
                label(bike.name, 18, .semibold, at: .init(x: x+52, y: y+10))
            }
            return true
        }
        try save(sheet, dir.appendingPathComponent("RSVE.png"))
        guard CommandLine.arguments.contains("--motion") else { return }
        view.bikeOnly = false
        view.kit = .standard
        view.cameraMode = 4
        view.setFrameSize(.init(width: 1280, height: 720))
        var clock = PedalClock()
        for i in 0..<240 {
            try autoreleasepool {
                let time = Double(i)/30
                let rpm = [60.0, 98.0, 0.0, 84.0][i/60]
                // Four sensor samples per second, independent of render rate.
                clock.update(now: time, rpm: rpm, sampledAt: floor(time * 4)/4, moving: true)
                let d = 5720 + time * 8
                view.update(distance: d, speed: 8, cadence: clock.rpm, grade: RideRoute.grade(at: d),
                            phase: clock.phase, effort: rpm / 103)
                let frame = view.snapshot()
                let composite = NSImage(size: frame.size, flipped: false) { rect in
                    frame.draw(in: rect)
                    NSColor.black.withAlphaComponent(0.75).setFill()
                    NSBezierPath(roundedRect: NSRect(x: 28,y: 600,width: 240,height: 92), xRadius: 16,yRadius: 16).fill()
                    label("SIMULATED CADENCE", 14, .bold, at: .init(x: 50,y: 655), color: .white)
                    label(rpm > 0 ? "\(Int(rpm)) RPM" : "Coasting", 32, .heavy, at: .init(x: 48,y: 611))
                    return true
                }
                try save(composite, dir.appendingPathComponent(String(format:"%04d.jpg",i)),jpeg:true)
            }
        }
    }

    private static func studioMotion(in dir: URL) throws {
        let view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
        let kit = try DesignCatalog.applying((DesignCatalog.presets["Aurora"] ?? [:]).merging([
            "frameName":"openballern", "topTubeName":"A. KIM", "tape":"Chevron", "sleeveLogo":KitDecal.openballern,
            "hubs":"Crownline 72", "computer":"Navirun Tour"
        ]) { _, last in last }, to:.standard)
        view.cameraMode = 3
        let shots: [(focus: StudioFocus, angle: Double, bikeOnly: Bool)] = [
            (.head, 2.64, false), (.jersey, 0.42, false), (.full, 1.94, false),
            (.bars, 2.04, true), (.drive, 1.33, true), (.hub, 0.62, true)
        ]
        let frameRate = 24, framesPerShot = 72
        for (index, shot) in shots.enumerated() {
            view.configure(kit:kit,body:.standard,bikeOnly:shot.bikeOnly)
            view.studioFocus = shot.focus
            for frame in 0..<framesPerShot {
                try autoreleasepool {
                    let elapsed = Float(frame) / Float(frameRate)
                    let number = index*framesPerShot + frame
                    view.garageAzimuth = shot.angle + Double(elapsed-1.5)*0.14
                    view.setStudioPhase(Float(number)*2*Float.pi*1.5/Float(frameRate),time:elapsed)
                    let image = view.snapshot()
                    if shot.focus == .drive && frame == framesPerShot / 2 {
                        try save(image, dir.appendingPathComponent("Rider-Studio.png"))
                    }
                    try save(image, dir.appendingPathComponent(String(format:"%04d.jpg",number)),jpeg:true)
                }
            }
        }
    }

}

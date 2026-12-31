import SwiftUI

/// Generate examples with our own offscreen scenery. Never reads the desktop,
/// orders a window on screen, registers shortcuts or accesses a real profile.
@MainActor
enum DesktopPreview {
    static func render(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let game = Game(previewOnly: true)
        let settings = game.desktopSettings
        game.mode = .workout
        game.start()
        game.advancePreview(seconds: 923)
        game.desktopActive = true
        let size = CGSize(width: 1440, height: 850)
        let scene = RideSceneView(frame: NSRect(origin: .zero, size: size))
        scene.cameraMode = 2
        scene.update(distance: 5730, speed: 9, cadence: 80, grade: RideRoute.grade(at: 5730))
        let coast = scene.snapshot()
        func output(_ image: NSImage, _ name: String) throws {
            guard let raw = image.tiffRepresentation, let rep = NSBitmapImageRep(data: raw),
                  let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appendingPathComponent("desktop-" + name + ".png"))
        }
        let hud = DesktopHUD(game: game, settings: settings, previewControls: true).frame(width: size.width, height: size.height)
        for preset in DesktopPreset.allCases {
            settings.preferences.preset = preset
            let picture = ZStack {
                Image(nsImage: coast).resizable().frame(width: size.width, height: size.height)
                VStack(spacing: 0) {
                    Color.black.frame(height: 106)
                    Spacer()
                    Color.black.frame(height: 106)
                }
                hud
            }.frame(width: size.width, height: size.height)
            guard let image = ImageRenderer(content: picture).nsImage else { throw CocoaError(.fileWriteUnknown) }
            try output(image, preset.rawValue.lowercased())
        }
        settings.preferences.corner = .bottomRight
        settings.preferences.scale = 0.8
        settings.preferences.opacity = 0.55
        settings.toggle(.terrain)
        settings.toggle(.heart)
        settings.toggle(.heartGraph)
        if let transparent = ImageRenderer(content: hud).nsImage { try output(transparent, "transparent") }
        settings.preferences = DesktopPreferences()
        game.showPreviewRide(Ride(rider: Rider(), source: .demo, mode: .free, world: .neonStraight, freeERG: 180))
        game.advancePreview(seconds: 120)
        let erg = ImageRenderer(content: hud.frame(width: 426, height: 396, alignment: .topLeading).clipped())
        erg.scale = 2
        if let image = erg.nsImage { try output(image, "erg") }
        let controls = DesktopControls(game: game, settings: settings, running: false, close: {}, switchMode: {})
        let host = NSHostingView(rootView: controls)
        let rect = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        host.layoutSubtreeIfNeeded()
        guard let pixels = host.bitmapImageRepForCachingDisplay(in: rect) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: rect, to: pixels)
        let result = NSImage(size: rect.size)
        result.addRepresentation(pixels)
        try output(result, "controls")
        window.contentView = nil
    }
}

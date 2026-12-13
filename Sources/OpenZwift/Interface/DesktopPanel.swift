import SwiftUI

/// A display-only overlay. The controller owns ordering and display selection.
/// No event taps, screen capture, or separate full-screen Space are involved.
@MainActor
final class DesktopPanel: NSPanel {
    private let hud: NSView

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(game: Game, settings: DesktopSettings, screen: NSScreen) {
        let host = NSHostingView(rootView: DesktopHUD(game: game, settings: settings)
            .environment(\.colorScheme, .dark)
            .ignoresSafeArea()
            .allowsHitTesting(false))
        host.sizingOptions = []
        hud = host

        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary,
                              .fullScreenDisallowsTiling, .transient, .ignoresCycle]
        animationBehavior = .none
        isMovable = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)

        let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        root.addSubview(host)
        contentView = root
        position(on: screen)
    }

    // Only the transparent window extends under system UI. Let its frame span
    // the entire display instead of accepting AppKit's normal title-bar limits.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func position(on screen: NSScreen) {
        setFrame(screen.frame, display: false)
        hud.frame = Self.hudFrame(screen: screen.frame, visible: screen.visibleFrame,
                                  safeArea: screen.safeAreaInsets)
        contentView?.needsDisplay = true
    }

    static func hudFrame(screen: NSRect, visible: NSRect, safeArea: NSEdgeInsets) -> NSRect {
        // AppKit screen coordinates are bottom-up. A menu bar and camera
        // housing may overlap, so intersect their bounds rather than adding.
        let bounds = NSRect(x: screen.minX + safeArea.left, y: screen.minY + safeArea.bottom,
                            width: screen.width - safeArea.left - safeArea.right,
                            height: screen.height - safeArea.top - safeArea.bottom)
        let usable = bounds.intersection(visible)
        return (usable.isEmpty ? bounds : usable).offsetBy(dx: -screen.minX, dy: -screen.minY)
    }
}

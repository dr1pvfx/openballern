import MapKit
import SwiftUI

enum GraphicsMode: String, CaseIterable {
    case game = "Game", real = "Real"
}

/// SwiftUI owns the lifetime of the map. The ride clock drives it independently
/// of the slower HUD refresh, even when the controls are hidden.
struct RealRideMap: NSViewRepresentable {
    let game: Game

    func makeNSView(context: Context) -> RealMapView {
        let view = RealMapView(game: game)
        game.realMap = view
        return view
    }

    func updateNSView(_ view: RealMapView, context: Context) {}

    static func dismantleNSView(_ view: RealMapView, coordinator: ()) {
        view.stop()
    }
}

private extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

@MainActor
final class RealMapView: NSView, MKMapViewDelegate {
    private weak var game: Game?
    private let map = MKMapView()
    private let trace = MapTrace()
    private var camera = RealMapCamera()
    private var lastFrame: RealMapCamera.Frame?
    private var lastHeading: Double?
    private var nextUpdate = 0.0
    private var loadingSince: TimeInterval?
    private(set) var ready = false

    init(game: Game) {
        self.game = game
        super.init(frame: .zero)
        alphaValue = 0
        map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
        map.showsZoomControls = false
        map.showsPitchControl = false
        map.showsCompass = false
        map.isScrollEnabled = false
        map.isRotateEnabled = false
        map.isZoomEnabled = false
        map.isPitchEnabled = false
        map.delegate = self
        addSubview(map)
        addSubview(trace)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        map.frame = bounds
        // Leave Apple's wordmark and legal link unobstructed.
        trace.frame = bounds.divided(atDistance: 28, from: .minYEdge).remainder
        lastFrame = nil
    }

    func stop() {
        map.delegate = nil
        if game?.realMap === self { game?.realMap = nil }
        game = nil
    }

    func follow(ride: Ride, angle: RealMapAngle, now: TimeInterval) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let loadingSince, now - loadingSince > 20 {
            fallBack()
            return
        }
        // Let the first view finish loading without moving the target. Metal
        // continues to show the ride until we have a complete map frame.
        guard ready || lastFrame == nil, now >= nextUpdate else { return }
        // Keep a steady 30 Hz cadence on the 60 Hz clock despite timer jitter.
        nextUpdate = max(now, nextUpdate + 1.0 / 30)
        guard let frame = camera.update(ride: ride, angle: angle, now: now) else { return }
        if frame != lastFrame {
            if !ready && loadingSince == nil { loadingSince = now }
            lastFrame = frame
            map.camera = MKMapCamera(lookingAtCenter: frame.center.coordinate, fromDistance: frame.distance,
                                     pitch: frame.pitch, heading: frame.heading)
        } else if lastHeading == ride.heading { return }
        // In North up the rider can steer in place while the map stays still.
        lastHeading = ride.heading
        trace.update(map: map, ride: ride, frame: frame)
    }

    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
        guard fullyRendered, lastFrame != nil else { return }
        loadingSince = nil
        guard !ready, let game, game.realMap === self, game.showsRealMap else { return }
        ready = true
        lastFrame = nil
        follow(ride: game.ride, angle: game.mapAngle, now: ProcessInfo.processInfo.systemUptime)
        alphaValue = 1
        game.objectWillChange.send()
    }

    func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
        guard (error as? URLError)?.code != .cancelled else { return }
        // A later successful render clears a transient tile error.
        if loadingSince == nil { loadingSince = ProcessInfo.processInfo.systemUptime }
    }

    private func fallBack() {
        guard let game, game.realMap === self, game.showsRealMap else { return }
        stop()
        game.setGraphics(.game)
        game.flash("Apple Maps unavailable · Back to Game")
    }
}

/// MapKit can flatten realistic terrain for custom MKOverlays. Project the
/// local route separately so the map keeps its textured buildings and relief.
@MainActor
private final class MapTrace: NSView {
    private let casing = CAShapeLayer()
    private let ridden = CAShapeLayer()
    private let ahead = CAShapeLayer()
    private let rider = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        for line in [casing, ridden, ahead, rider] {
            line.lineCap = .round
            line.lineJoin = .round
            line.fillColor = nil
            layer?.addSublayer(line)
        }
        casing.strokeColor = NSColor(Paint.ink).withAlphaComponent(0.78).cgColor
        casing.lineWidth = 7
        ridden.strokeColor = NSColor.white.withAlphaComponent(0.72).cgColor
        ridden.lineWidth = 3
        ahead.strokeColor = NSColor(Paint.mint).cgColor
        ahead.lineWidth = 4

        let arrow = CGMutablePath()
        arrow.addLines(between: [.init(x: 0, y: 18), .init(x: 13, y: -13),
                                 .init(x: 0, y: -8), .init(x: -13, y: -13)])
        arrow.closeSubpath()
        rider.path = arrow
        rider.fillColor = NSColor(Paint.orange).cgColor
        rider.strokeColor = NSColor.white.cgColor
        rider.lineWidth = 2.5
        rider.shadowOpacity = 0.75
        rider.shadowRadius = 4
        rider.shadowOffset = .init(width: 0, height: -2)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(map: MKMapView, ride: Ride, frame: RealMapCamera.Frame) {
        guard let track = ride.world.track, let fix = ride.location else { return }
        let here = map.convert(fix.coordinate, toPointTo: self)
        guard bounds.contains(here) else { isHidden = true; return }
        isHidden = false

        // Cap work per frame even for a 500 km route. Stop before points
        // behind the tilted camera can project across the viewport.
        func path(_ points: some Sequence<GeoPoint>) -> CGPath {
            let path = CGMutablePath()
            path.move(to: here)
            let limit = bounds.insetBy(dx: -bounds.width, dy: -bounds.height)
            for fix in points {
                let p = map.convert(fix.coordinate, toPointTo: self)
                guard limit.contains(p) else { break }
                path.addLine(to: p)
            }
            return path
        }

        let back: CGPath, front: CGPath?
        if let roam = ride.roam {
            back = path(roam.trail.suffix(180).reversed().lazy.map {
                track.map.unproject($0, elevation: 0)
            })
            front = nil
        } else {
            let s = ride.routeDistance
            let step = max(4, frame.distance / 75)
            func segment(to end: Double) -> CGPath {
                let count = max(1, Int(ceil(abs(end - s) / step)))
                return path((1...count).lazy.map { track.coordinate(at: s + (end - s) * Double($0) / Double(count)) })
            }
            back = segment(to: max(ride.routeOffset, s - frame.distance * 0.65))
            front = segment(to: min(track.length, s + frame.distance * 1.8))
        }
        let outline = CGMutablePath()
        outline.addPath(back)
        if let front { outline.addPath(front) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        casing.path = outline
        ridden.path = back
        ahead.path = front
        rider.position = here
        let yaw = ride.heading - frame.heading * .pi / 180
        rider.setAffineTransform(.init(rotationAngle: -atan2(sin(yaw), cos(yaw) * cos(frame.pitch * .pi / 180))))
        CATransaction.commit()
    }
}

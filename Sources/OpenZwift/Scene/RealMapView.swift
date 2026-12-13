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
    let cyclist: RideSceneView
    private var camera = RealMapCamera()
    private var lastFrame: RealMapCamera.Frame?
    private var nextUpdate = 0.0
    private var loadingSince: TimeInterval?
    private(set) var ready = false

    init(game: Game) {
        self.game = game
        cyclist = RideSceneView(frame: .zero, mapSource: game.scene)
        super.init(frame: .zero)
        alphaValue = 0
        map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
        // The default zoom limit can put the eye over 100 m from the
        // target, even when the requested camera is just behind the rider.
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 1)
        map.showsZoomControls = false
        map.showsPitchControl = false
        map.showsCompass = false
        map.isScrollEnabled = false
        map.isRotateEnabled = false
        map.isZoomEnabled = false
        map.isPitchEnabled = false
        map.delegate = self
        addSubview(map)
        addSubview(cyclist)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        map.frame = bounds
        cyclist.frame = bounds
        lastFrame = nil
    }

    func stop() {
        map.delegate = nil
        if game?.realMap === self { game?.realMap = nil }
        game = nil
    }

    func follow(ride: Ride, now: TimeInterval) {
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
        guard let frame = camera.update(ride: ride, now: now), frame != lastFrame else { return }
        if !ready && loadingSince == nil { loadingSince = now }
        lastFrame = frame
        cyclist.mapYaw = frame.riderYaw
        map.camera = MKMapCamera(lookingAtCenter: frame.center.coordinate,
                                 fromDistance: RealMapCamera.Frame.distance,
                                 pitch: RealMapCamera.Frame.pitch, heading: frame.heading)
    }

    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
        guard fullyRendered, lastFrame != nil else { return }
        loadingSince = nil
        guard !ready, let game, game.realMap === self, game.showsRealMap else { return }
        ready = true
        lastFrame = nil
        follow(ride: game.ride, now: ProcessInfo.processInfo.systemUptime)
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

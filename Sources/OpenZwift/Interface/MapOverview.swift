import SwiftUI

/// A local inspection of the same mesh the rider will see. Scrubbing
/// never moves the current ride or requests tiles from a server.
struct MapOverview: View {
    let track: RealTrack
    let style: RideMapLook?
    let refresh: Int
    var initialDistance: Double = 0

    private struct Position: Hashable {
        let style: RideMapLook?
        let meters: Int
        let refresh: Int
    }

    @State private var source = RealScenerySource()
    @State private var fraction = 0.0
    @State private var aerial = true
    @State private var revision = 0
    @State private var snapshot: RealScenerySnapshot?
    @State private var renderedDistance = 0.0
    @State private var loading = true

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Paint.ink
                if let snapshot {
                    MapInspection(track: track, snapshot: snapshot, distance: renderedDistance, aerial: aerial)
                        .allowsHitTesting(false)
                        .overlay(alignment: .topTrailing) {
                            Picker("Camera", selection: $aerial) {
                                Text("Aerial").tag(true)
                                Text("Road").tag(false)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 128)
                                .padding(4).background(Paint.ink.opacity(0.85), in: RoundedRectangle(cornerRadius: 9))
                                .padding(8)
                        }
                        .overlay(alignment: .bottomLeading) {
                            if !snapshot.context.photogrammetry.isEmpty, let credit = snapshot.mapCredits.first {
                                Text(credit).font(.system(size: 10)).foregroundStyle(.white)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(4).background(.black.opacity(0.7))
                            } else if snapshot.mapCredits.contains(where: { $0.contains(MapLibrary.satelliteCredit) }) {
                                Text(MapLibrary.satelliteCredit).font(.system(size: 10)).foregroundStyle(.white)
                                    .padding(4).background(.black.opacity(0.7))
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            if style == .realistic && snapshot.context.photogrammetry.isEmpty {
                                Text("Outside scan · Game").font(.system(size: 11, weight: .semibold))
                                    .padding(6).background(.black.opacity(0.7), in: Capsule()).padding(8)
                            }
                        }
                        .help(snapshot.mapCredits.joined(separator: "\n"))
                } else if !loading {
                    Text(style == .realistic ? "No local survey here. Open Local 3D maps to import one." :
                        "No offline scenery here yet. Download the map or import local tiles.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center).padding(12)
                }
                if loading { ProgressView().controlSize(.small).padding(10).glass(10) }
            }.clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 9) {
                Text("Preview").captionStyle()
                Slider(value: $fraction, in: 0...1).controlSize(.small)
                    .accessibilityLabel("Preview distance on route")
                Text(String(format: "%.2f km", fraction * track.length / 1000)).digits(12)
                    .frame(width: 76, alignment: .trailing)
            }
        }
        .onAppear { fraction = initialDistance / track.length }
        .onChange(of: initialDistance) { _, value in fraction = value / track.length }
        .task(id: Position(style: style, meters: Int(fraction * track.length), refresh: refresh)) {
            loading = true
            let distance = fraction * track.length
            do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
            revision &+= 1
            let scene = await source.load(track: track, distance: distance, revision: revision,
                                          online: false, look: style)
            guard !Task.isCancelled else { return }
            snapshot = scene
            renderedDistance = distance
            loading = false
        }
    }
}

private struct MapInspection: NSViewRepresentable {
    let track: RealTrack
    let snapshot: RealScenerySnapshot
    let distance: Double
    let aerial: Bool

    func makeNSView(context: Context) -> RideSceneView {
        let view = RideSceneView(frame: .zero)
        view.cameraMode = 1
        return view
    }

    func updateNSView(_ view: RideSceneView, context: Context) {
        view.aerialPreview = aerial
        guard view.scenery?.revision != snapshot.revision else { return }
        view.world = .real(track)
        view.scenery = snapshot
        view.update(distance: distance, speed: 9, cadence: 80, grade: track.grade(at: distance))
    }
}

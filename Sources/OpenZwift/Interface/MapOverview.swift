import SwiftUI

/// Scrubbing never moves the rider. Only an explicit live preview may
/// request the same nearby tile IDs as a ride.
struct MapOverview: View {
    let track: RealTrack
    let style: RideMapLook?
    let refresh: Int
    var initialDistance: Double = 0
    var previewWeather: RideWeather?
    var localServer: OnlineServer = .defaultMaps
    var liveServer: OnlineServer?

    private struct Position: Hashable {
        let style: RideMapLook?
        let server: URL?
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
                    MapInspection(track: track, snapshot: snapshot, distance: renderedDistance, aerial: aerial, weather: previewWeather)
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
                            if snapshot.description.hasPrefix("Live Atlas") {
                                Text("Live Atlas").font(.system(size: 11, weight: .semibold))
                                    .padding(6).background(.black.opacity(0.7), in: Capsule()).padding(8)
                            } else if style == .realistic && snapshot.context.photogrammetry.isEmpty {
                                Text("Outside scan · Game").font(.system(size: 11, weight: .semibold))
                                    .padding(6).background(.black.opacity(0.7), in: Capsule()).padding(8)
                            }
                        }
                        .help(snapshot.mapCredits.joined(separator: "\n"))
                } else if !loading, liveServer != nil {
                    Text("Waiting for map coverage. Retrying…").foregroundStyle(Paint.dim)
                } else if !loading {
                    Text(style == .realistic ? "No local survey here. Open Local 3D maps to import one." :
                        "Preload this route or allow streaming to see the map here.")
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
        .task(id: Position(style: style, server: liveServer?.url, meters: Int(fraction * track.length), refresh: refresh)) {
            loading = true
            let distance = fraction * track.length
            do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
            while !Task.isCancelled {
                revision &+= 1
                let scene = await source.load(track: track, distance: distance, revision: revision,
                                              online: liveServer != nil, look: style, server: liveServer ?? localServer)
                guard !Task.isCancelled else { return }
                snapshot = scene
                renderedDistance = distance
                loading = false
                guard let liveServer else { return }
                do {
                    if let scene {
                        guard !scene.pendingAtlas.isEmpty else { return }
                        repeat { try await Task.sleep(for:.seconds(30)) }
                        while !(await source.hasNewAtlas(scene.pendingAtlas, server:liveServer))
                    } else {
                        try await Task.sleep(for:.seconds(45))
                    }
                } catch { return }
            }
        }
    }
}

private struct MapInspection: RideViewport {
    let track: RealTrack
    let snapshot: RealScenerySnapshot
    let distance: Double
    let aerial: Bool
    let weather: RideWeather?

    func makeNSView(context: Context) -> RideSceneView {
        let view = RideSceneView(frame: .zero)
        view.cameraMode = 1
        return view
    }

    func updateNSView(_ view: RideSceneView, context: Context) {
        view.aerialPreview = aerial
        view.weather = weather
        guard view.scenery?.revision != snapshot.revision else { return }
        view.world = .real(track)
        view.scenery = snapshot
        view.update(distance: distance, speed: 9, cadence: 80, grade: track.grade(at: distance))
    }
}

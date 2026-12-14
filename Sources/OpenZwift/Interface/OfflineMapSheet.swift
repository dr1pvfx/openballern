import SwiftUI

struct OfflineMapButton: View {
    let track: RealTrack
    let refresh: Int
    let open: () -> Void
    @State private var status: OfflineMapStatus?

    var body: some View {
        Button(action: open) {
            if let status, status.complete && status.downloaded == 0 {
                Label("Included map", systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
            } else if status?.complete == true {
                Label("Saved map", systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
            } else {
                Label((status?.downloaded ?? 0) > 0 ? "Resume download" : "Download map", systemImage: "arrow.down.circle")
            }
        }
        .buttonStyle(Press(small: true))
        .task(id: refresh) {
            let current = await OfflineMaps.shared.status(for: track)
            if !Task.isCancelled { status = current }
        }
    }
}

/// The only action that starts a route-wide download. Inspecting a GPX or
/// a cached 3D preview must never implicitly contact a map provider.
struct OfflineMapSheet: View {
    let track: RealTrack
    var store: OfflineMaps = .shared
    let preview: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var status: OfflineMapStatus?
    @State private var work: Task<Void, Never>?
    @State private var removing = false
    @State private var confirmRemove = false
    @State private var notice: String?

    private var busy: Bool { work != nil }
    private var ready: Bool { status?.complete == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("Offline map", systemImage: "map.fill")
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(Press(small: true)).disabled(busy)
            }
            HStack(spacing: 14) {
                TrackMapView(track: track, distance: 0, overview: true).frame(width: 146, height: 94)
                VStack(alignment: .leading, spacing: 7) {
                    Text(track.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(RideWorld.real(track).distanceLabel + "  ·  ↑ \(track.ascent) m").digits(13)
                    if let status {
                        ProgressView(value: Double(status.saved), total: Double(max(1, status.total)))
                            .tint(Paint.mint).accessibilityLabel("Map download")
                        Text("\(status.saved) of \(status.total) tiles  ·  \(ByteCountFormatter.string(fromByteCount: Int64(status.bytes), countStyle: .file))")
                            .digits(12).foregroundStyle(ready ? Paint.mint : Paint.dim)
                    } else { ProgressView("Checking local maps…").controlSize(.small) }
                }
            }.padding(12).tile()
            Label("Low-poly scenery", systemImage: "tree.fill")
                .font(.system(size: 15, weight: .bold)).foregroundStyle(Paint.mint)
            Text("Save terrain, roads, water, buildings and green spaces along the course. The game places vegetation using the available map data. No AI assistant needed.")
            if !ready {
                Text("OpenFreeMap and Mapzen terrain on AWS receive tile numbers that reveal the route area. The GPX stays on this device. Live scenery and weather stay as you set them.")
                    .foregroundStyle(Paint.dim)
            }
            if let notice {
                Text(notice).foregroundStyle(Paint.gold)
            } else if status?.total == 0 {
                Text("This course is outside the available map area.").foregroundStyle(Paint.gold)
            } else if let status, ready && status.downloaded == 0 {
                Text("This area is included with the app. Both game quality levels work offline.").foregroundStyle(Paint.mint)
            } else if ready {
                Text("Ready offline in Game at Normal quality. Other routes use these tiles too.").foregroundStyle(Paint.mint)
            } else {
                Text("Up to 50 MB per download. You can stop and resume without losing saved tiles.").foregroundStyle(Paint.dim)
            }
            HStack {
                if busy {
                    ProgressView().controlSize(.small)
                    Text(removing ? "Removing tiles…" : "Saving map…")
                    Spacer()
                    if !removing {
                        Button("Stop") { work?.cancel() }.buttonStyle(Press(small: true))
                    }
                } else {
                    if let status, status.downloaded > 0 {
                        Button("Remove download") { confirmRemove = true }.buttonStyle(Press(small: true))
                    }
                    Spacer()
                    if ready {
                        Button("Preview in 3D") { preview(); dismiss() }.buttonStyle(Press(accent: true, small: true))
                    } else {
                        Button { start(removal: false) } label: {
                            Label((status?.downloaded ?? 0) > 0 ? "Resume download" : "Download map",
                                  systemImage: "arrow.down.circle.fill")
                        }.buttonStyle(Press(accent: true, small: true)).disabled((status?.total ?? 0) == 0)
                    }
                }
            }
        }
        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        .padding(22).frame(width: 528).background(Paint.ink).preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
        .task { status = await store.status(for: track) }
        .onDisappear { work?.cancel() }
        .alert("Remove downloaded tiles for this area?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { start(removal: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Other routes and profiles on this device might need to download these tiles again. Premade maps, imported AI tiles and GPX files are kept.")
        }
    }

    private func start(removal: Bool) {
        guard !busy else { return }
        removing = removal
        notice = nil
        work = Task {
            defer { work = nil }
            do {
                if removal {
                    try await store.remove(track)
                } else {
                    try await store.prepare(track) { update in
                        await MainActor.run { status = update }
                    }
                }
            } catch is CancellationError {
                notice = "Download stopped. You can resume here."
            } catch {
                notice = error.localizedDescription
            }
            status = await store.status(for: track)
        }
    }
}

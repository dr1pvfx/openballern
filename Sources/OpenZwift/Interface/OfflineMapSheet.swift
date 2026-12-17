import SwiftUI

/// The only action that starts a route-wide download. Inspecting a GPX or
/// a cached 3D preview must never implicitly contact a map provider.
struct OfflineMapSheet: View {
    let track: RealTrack
    var server: OnlineServer = .defaultMaps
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
                Label("Preload route map", systemImage: "map.fill")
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
            Label("Whole route", systemImage: "tree.fill")
                .font(.system(size: 15, weight: .bold)).foregroundStyle(Paint.mint)
            Text("Save streets, terrain and buildings for the entire route. Once complete, you can ride without streaming maps. Weather is a separate choice.")
            if ready, status?.basicAreas.isEmpty == false {
                Text("Check Atlas for more detailed scenery. Only area IDs are requested. Your saved map stays available.")
                    .foregroundStyle(Paint.dim)
            } else if !ready {
                Text("Atlas receives area IDs. Where Atlas has gaps, OpenFreeMap and Mapzen terrain on AWS receive area IDs too. Your GPX stays here.")
                    .foregroundStyle(Paint.dim)
            }
            if let status, status.installed > 0 {
                Text("Using \(status.installed) installed Atlas tiles (\(status.installedPro) PRO). Removing downloads keeps installed tiles.")
                    .foregroundStyle(Paint.mint)
            }
            if let notice {
                Text(notice).foregroundStyle(Paint.gold)
            } else if status?.total == 0 {
                Text("This course is outside the available map area.").foregroundStyle(Paint.gold)
            } else if let status, ready && status.downloaded == 0 && status.installed == 0 {
                Text("This map is included with the app.").foregroundStyle(Paint.mint)
            } else if ready {
                Text("Ready offline. Other routes use these tiles too.").foregroundStyle(Paint.mint)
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
                        if status?.basicAreas.isEmpty == false {
                            Button("Check Atlas") { start(removal: false) }.buttonStyle(Press(small: true))
                        }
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
        .task { status = await store.status(for: track, server: server) }
        .onDisappear { work?.cancel() }
        .alert("Remove downloaded tiles for this area?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { start(removal: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Other routes and profiles on this device might need to download these tiles again. Included maps and GPX files are kept.")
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
                    try await store.remove(track, server: server)
                } else if ready {
                    let updated = try await store.upgrade(track, server: server)
                    notice = updated == 0 ? "No new Atlas scenery available." : "Atlas scenery updated for both directions."
                } else {
                    try await store.prepare(track, server: server) { update in
                        await MainActor.run { status = update }
                    }
                }
            } catch is CancellationError {
                notice = "Download stopped. You can resume here."
            } catch {
                notice = error.localizedDescription
            }
            status = await store.status(for: track, server: server)
        }
    }
}

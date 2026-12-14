import SwiftUI

struct PhotoMapSheet: View {
    let track: RealTrack
    var store: PhotoMapLibrary = .shared
    let apply: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var area: MapRegion?
    @State private var packs = [PhotoMapPack]()
    @State private var first: Double?
    @State private var removal: PhotoMapPack?
    @State private var message: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Realistic", systemImage: "cube.transparent.fill")
                        .font(.system(size: 21, weight: .heavy, design: .rounded))
                    Text(track.name).foregroundStyle(Paint.dim).lineLimit(1)
                }
                Spacer()
                Label("Local only", systemImage: "lock.fill").foregroundStyle(Paint.mint)
                if work != nil {
                    Button("Cancel") { work?.cancel() }.buttonStyle(Press(small: true))
                } else {
                    Button("Done") { dismiss() }.buttonStyle(Press(small: true))
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Label("Build a map with your local AI", systemImage: "sparkles")
                    .font(.system(size: 15, weight: .bold))
                Text("Use a licensed 3D survey with photos on buildings and terrain. The builder includes a Hamburg data source. Other areas need a suitable survey.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { copyPrompt() } label: { Label("Copy prompt", systemImage: "doc.on.doc") }
                    Button { saveBuilder() } label: { Label("Save builder", systemImage: "folder.badge.plus") }
                }.buttonStyle(Press(small: true)).disabled(area?.ids.isEmpty != false)
                Text("Both include the general map area. The GPX file and ride details stay private.")
                    .font(.system(size: 12)).foregroundStyle(Paint.dim)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).tile(false).disabled(work != nil)
            HStack {
                Text("Maps on this Mac").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { pick() } label: {
                    Label("Import 3D map", systemImage: "square.and.arrow.down")
                }.buttonStyle(Press(small: true)).disabled(area == nil || work != nil)
            }
            if area == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if packs.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "map").font(.system(size: 24)).foregroundStyle(Paint.mint)
                    Text("No 3D survey for this route").bold()
                    Text("Import a folder with manifest.json, mesh files and JPEG textures.")
                        .foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(packs) { pack in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pack.name).bold()
                                    Text("\(pack.tileCount) tiles · \(ByteCountFormatter.string(fromByteCount: Int64(pack.bytes), countStyle: .file))")
                                        .foregroundStyle(Paint.mint)
                                    Text(pack.credit).font(.system(size: 12)).foregroundStyle(Paint.dim)
                                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                                Spacer()
                                IconButton(icon: "trash", label: "Remove \(pack.name)", size: 30) { removal = pack }
                                    .disabled(work != nil)
                            }
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                if work != nil { ProgressView().controlSize(.small) }
                Text(message ?? (first == nil ? "Photo maps stay on this Mac and can be used on nearby routes." :
                                 "Preview starts at the first scan. Gaps use offline game scenery where available."))
                    .foregroundStyle(message == nil ? Paint.dim : Paint.gold)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Preview Realistic") {
                    if let first { apply(first); dismiss() }
                }.buttonStyle(Press(accent: true, small: true)).disabled(first == nil || work != nil)
            }.frame(height: 48)
        }
        .font(.system(size: 13)).padding(22).frame(width: 615, height: 515)
        .background(Paint.ink).preferredColorScheme(.dark)
        .interactiveDismissDisabled(work != nil)
        .task {
            let region = await Task.detached { MapRegion(track: track) }.value
            await refresh()
            area = region
        }
        .onDisappear { work?.cancel() }
        .alert(item: $removal) { pack in
            Alert(title: Text("Remove \(pack.name)?"),
                  message: Text("All routes and profiles on this Mac will lose access to this copy. Your original folder stays intact."),
                  primaryButton: .destructive(Text("Remove")) { remove(pack) }, secondaryButton: .cancel())
        }
    }

    private func refresh() async {
        packs = await store.packs(for: track)
        first = await store.firstDistance(on: track)
    }

    private func copyPrompt() {
        guard let area else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(area.photoPrompt, forType: .string)
        message = "Paste the prompt into your local AI assistant, then import its output folder."
    }

    private func folder(_ prompt: String, message: String, create: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = create
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func saveBuilder() {
        guard let area, let parent = folder("Save here", message: "Choose where to save the local 3D builder, map areas and prompt.", create: true) else { return }
        do {
            let url = try area.savePhotoBuilder(in: parent)
            message = "Open \(url.lastPathComponent) in your local assistant and ask it to follow prompt.txt."
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { message = error.localizedDescription }
    }

    private func pick() {
        guard let url = folder("Import 3D map", message: "Choose the folder containing manifest.json. The app copies the map to local storage.", create: false) else { return }
        message = "Checking the mesh and textures…"
        work = Task {
            defer { work = nil }
            do {
                _ = try await store.install(url, for: track)
                await refresh()
                message = first == nil ? "The survey is nearby but misses the route." : nil
            } catch is CancellationError { message = "Import cancelled." }
            catch { message = error.localizedDescription }
        }
    }

    private func remove(_ pack: PhotoMapPack) {
        work = Task {
            defer { work = nil }
            do {
                try await store.remove(pack)
                await refresh()
                message = nil
            } catch { message = error.localizedDescription }
        }
    }
}

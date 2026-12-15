import SwiftUI
import UniformTypeIdentifiers

struct MapStudio: View {
    let track: RealTrack
    @ObservedObject var online: Multiplayer
    let premade: Bool
    let apply: (MapStyle?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State var style: MapStyle
    @State private var region: MapRegion?
    @State private var records = [MapRecord]()
    @State private var selected = Set<RealTileID>()
    @State private var managing = false
    @State private var message: String?
    @State private var work: Task<Void, Never>?
    @State private var confirmation: Action?
    private enum Action: String, Identifiable {
        case share, remove
        var id: String { rawValue }
    }

    private var chosen: [MapRecord] { records.filter { selected.contains($0.id) } }
    private var busy: Bool { work != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("AI generate map look", systemImage: "sparkles")
                        .font(.system(size: 21, weight: .heavy, design: .rounded))
                    Text(track.name).foregroundStyle(Paint.dim).lineLimit(1)
                }
                Spacer()
                if busy {
                    Button("Cancel") { work?.cancel() }.buttonStyle(Press(small: true))
                } else {
                    Button("Done") { dismiss() }.buttonStyle(Press(small: true))
                }
            }
            HStack(spacing: 10) {
                choice(.normal, icon: "cube.fill", caption: "Low-poly streets and buildings")
                choice(.high, icon: "mountain.2.fill", caption: "Aerial photos on 3D terrain")
            }.disabled(busy)
            if let region, !region.ids.isEmpty {
                HStack {
                    Picker("Map tools", selection: $managing) {
                        Text("Generate").tag(false)
                        Text("Local tiles · \(records.count)").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 248).disabled(busy)
                    Spacer()
                    Text(premade ? "Normal and High included · \(region.ids.count) areas" :
                         "\(records.count) of \(region.ids.count) tiles imported")
                        .foregroundStyle(premade ? Paint.mint : Paint.dim)
                }
                if managing { library } else { prompt(region) }
            } else if region == nil {
                ProgressView("Finding map areas…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("This route is outside the map’s latitude range.").frame(maxHeight: .infinity)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(message ?? "Approved maps fill gaps when live scenery is on. Local tiles work offline.")
                    .foregroundStyle(message == nil ? Paint.dim : Paint.gold)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }.frame(height: 37, alignment: .leading)
            HStack {
                Button("Use automatic look") { finish(nil) }.buttonStyle(Press(small: true))
                    .help("Prefer local tiles, then approved community maps in either style.")
                Spacer()
                Button("Use \(style.title)") { finish(style) }.buttonStyle(Press(accent: true, small: true))
                    .help("Use this look where map data is available.")
            }.disabled(busy)
        }
        .font(.system(size: 13)).padding(22).frame(width: 635, height: 553)
        .background(Paint.ink).preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
        .task(id: style) {
            let current = style
            let area: MapRegion
            if let region { area = region }
            else { area = await Task.detached { MapRegion(track: track) }.value }
            guard !Task.isCancelled else { return }
            region = area
            await refresh(area, style: current)
        }
        .onDisappear { work?.cancel() }
        .alert(item: $confirmation) { action in
            if action == .share {
                let host = online.mapSubmission?.server.url.host ?? "the server"
                return Alert(title: Text("Share \(chosen.count) tiles for public use?"),
                    message: Text("Your account will submit the selected map areas, elevations, objects, credits and any imagery to \(host). They can reveal where you ride. Confirm you have permission to publish them. Only approved tiles become public."),
                    primaryButton: .default(Text("Send for review")) { share() }, secondaryButton: .cancel())
            }
            return Alert(title: Text("Remove \(chosen.count) local tiles?"),
                message: Text("All rides on this device will lose these local improvements. Shared copies are unaffected."),
                primaryButton: .destructive(Text("Remove")) { remove() }, secondaryButton: .cancel())
        }
    }

    private func choice(_ option: MapStyle, icon: String, caption: String) -> some View {
        Button {
            guard style != option else { return }
            selected = []
            records = []
            message = nil
            style = option
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(style == option ? Paint.orange : Paint.mint)
                    .font(.system(size: 21))
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.title).font(.system(size: 15, weight: .bold))
                    Text(caption).foregroundStyle(Paint.dim).font(.system(size: 12))
                }
                Spacer()
                if style == option { Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.orange) }
            }.padding(13).frame(maxWidth: .infinity).tile(style == option)
        }.buttonStyle(.plain).accessibilityAddTraits(style == option ? .isSelected : [])
    }

    private func prompt(_ region: MapRegion) -> some View {
        let text = region.prompt(style)
        return VStack(alignment: .leading, spacing: 10) {
            Text(premade
                ? "Both game quality levels work offline. To refine them, paste this prompt into a local AI assistant with map access and import its JSON tiles."
                : "Paste this into a local AI assistant with map access and file tools. It sees the route area. Import the JSON tiles it creates to ride them in 3D.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(text).font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.frame(maxHeight: .infinity).tile()
            HStack {
                Button {
                    #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    #else
                    UIPasteboard.general.string = text
                    #endif
                    message = "Copied the prompt for \(region.ids.count) areas. Your GPX stays on this device."
                } label: { Label("Copy prompt", systemImage: "doc.on.doc") }
                    .buttonStyle(Press(small: true))
                #if os(macOS)
                Button { saveBuilder(region) } label: { Label("Save builder", systemImage: "folder.badge.plus") }
                    .buttonStyle(Press(small: true))
                    .help("Save the prompt, tile numbers and optional Python builder in a new folder for your assistant.")
                #endif
                Spacer()
                Button { pick(region) } label: { Label("Import tiles", systemImage: "square.and.arrow.down") }
                    .buttonStyle(Press(small: true))
            }.disabled(busy)
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 9) {
            if records.isEmpty {
                Text("No \(style.title) tiles here yet. Use Generate to copy your prompt and import the results.")
                    .foregroundStyle(Paint.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Button(selected.isEmpty ? "Select all" : "Clear selection") {
                        selected = selected.isEmpty ? Set(records.map(\.id)) : []
                    }.buttonStyle(.plain).foregroundStyle(Paint.mint)
                    Spacer()
                    Text("\(chosen.count) selected").foregroundStyle(Paint.dim)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(records) { record in
                            Toggle(isOn: Binding(get: { selected.contains(record.id) }, set: { value in
                                if value { selected.insert(record.id) } else { selected.remove(record.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("14 / \(record.id.x) / \(record.id.y)   ·   \(record.objectCount) objects").digits(12)
                                    Text(record.credit).foregroundStyle(Paint.dim).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            #if os(macOS)
                            .toggleStyle(.checkbox)
                            #endif
                            .padding(8).tile(selected.contains(record.id))
                        }
                    }
                }
                HStack {
                    Button("Remove") { confirmation = .remove }.buttonStyle(Press(small: true)).disabled(chosen.isEmpty)
                    Spacer()
                    if online.mapSubmission == nil {
                        Text("Sign in under Online to share.").foregroundStyle(Paint.dim)
                    }
                    Button("Share for review") { confirmation = .share }.buttonStyle(Press(small: true))
                        .disabled(chosen.isEmpty || online.mapSubmission == nil)
                }
            }
        }.disabled(busy)
    }

    private func finish(_ look: MapStyle?) {
        apply(look)
        dismiss()
    }

    #if os(macOS)
    private func saveBuilder(_ region: MapRegion) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save builder here"
        panel.message = "Choose where to create a folder for the local AI assistant. It contains the map area, prompt and Python builder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let folder = try region.saveBuilder(style, in: url)
            message = "Open \(folder.lastPathComponent) in your local assistant and ask it to follow prompt.txt."
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { message = error.localizedDescription }
    }

    #endif
    private func refresh(_ area: MapRegion, style current: MapStyle) async {
        let list = await MapLibrary.shared.records(in: area, style: current)
        guard !Task.isCancelled, style == current else { return }
        records = list
        selected = []
    }

    private func pick(_ area: MapRegion) {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Import tiles"
        panel.message = "Select up to 128 \(style.title) JSON tiles. Existing local tiles of this style in the same areas will be replaced."
        guard panel.runModal() == .OK else { return }
        install(panel.urls, area: area)
        #else
        iPadFiles.pick([.json], multiple: true) { install($0, area: area) }
        #endif
    }

    private func install(_ files: [URL], area: MapRegion) {
        message = "Checking map tiles…"
        work = Task {
            defer { work = nil }
            do {
                let count = try await MapLibrary.shared.install(files, in: area, style: style)
                message = "Installed \(count) local tiles. Choose Use \(style.title) to ride this look."
                managing = true
            } catch { message = error.localizedDescription }
            await refresh(area, style: style)
        }
    }

    private func remove() {
        guard let region else { return }
        work = Task {
            defer { work = nil }
            do {
                try await MapLibrary.shared.remove(chosen)
                message = "Removed selected local tiles."
            } catch { message = error.localizedDescription }
            await refresh(region, style: style)
        }
    }

    private func share() {
        guard let submission = online.mapSubmission else { return }
        let list = chosen
        work = Task {
            defer { work = nil }
            do {
                for (index, record) in list.enumerated() {
                    try Task.checkCancellation()
                    guard online.identity?.token == submission.identity.token else { throw OnlineError.expired }
                    message = "Sending tile \(index + 1) of \(list.count) for review…"
                    let tile = try await MapLibrary.shared.reviewedTile(record)
                    try await submission.send(tile)
                    selected.remove(record.id)
                    if index + 1 < list.count { try await Task.sleep(nanoseconds: 300_000_000) }
                }
                message = "Submitted \(list.count) tiles for review. Only approved maps are public."
            } catch { message = "Unsent tiles remain selected. " + error.localizedDescription }
        }
    }
}

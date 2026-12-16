import SwiftUI
import UniformTypeIdentifiers

enum RealResources {
    static func url(_ file: String, in directory: String? = nil) -> URL {
        if let bundled = Bundle.main.url(forResource:file,withExtension:nil,subdirectory:directory) {
            return bundled
        }
        // SwiftPM CLI and tests run without an app bundle. Keep source tree
        // locations out of distributed executables.
        #if DEBUG
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #else
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory:true)
        #endif
        return root.appendingPathComponent("Resources", isDirectory:true)
            .appendingPathComponent(directory ?? "", isDirectory:true).appendingPathComponent(file)
    }

    static func read(_ url: URL, online: Bool) async throws -> RealTrack {
        guard url.isFileURL, url.pathExtension.lowercased() == "gpx" else { throw RealTrackError.format }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 32*1024*1024 else { throw RealTrackError.limits }
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        return try await RealTrack.parse(data,name:url == self.url("Hamburg.gpx") ? "Hamburg · Außenalster" : url.deletingPathExtension().lastPathComponent,online:online)
    }
}

struct RealLifePane: View {
    @ObservedObject var game: Game
    let inputEnabled: Bool
    @State private var cursor: String?
    @State private var focusUse = false
    @State private var library = RouteCatalog()
    @State private var catalog = AtlasStream()
    @State private var catalogFailed = false
    @State private var catalogRefresh = 0
    @State private var download: RealTrack?
    @State private var inventory: (id: String, status: OfflineMapStatus)?
    @State private var allowStreaming = true
    @State private var inspecting = false
    @State private var refresh = 0
    @State private var selected: RealTrack?
    @State private var busy = false
    @State private var importing: Task<Void,Never>?
    @State private var message: String?
    @State private var confirm = false
    @State private var targeted = false
    @State private var roaming: Bool
    @State private var oneWay = Set<String>()

    init(game: Game, inputEnabled: Bool = true) {
        self.game = game
        self.inputEnabled = inputEnabled
        _roaming = State(initialValue: game.world.track?.isRoaming == true)
    }

    private var status: OfflineMapStatus? {
        guard let selected, inventory?.id == selected.id else { return nil }
        return inventory?.status
    }

    private var stream: Bool { allowStreaming && status?.complete == false }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Text("Real world").font(.system(size: 22, weight: .heavy, design: .rounded))
                    .modifier(RideMenuInput(game: game, panel: .realLife, enabled: inputEnabled && roaming,
                                            backOnly: true) { _ in game.panel = .setup })
                Picker("Navigation", selection: $roaming) {
                    Text("Routes").tag(false)
                    Text("Free roam").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 210).disabled(busy)
                    .help("Follow a fixed route automatically or steer through streets in free roam.")
                Spacer()
                if !roaming {
                    Button { pick() } label: { Label("Use own GPX", systemImage: "square.and.arrow.down") }
                        .buttonStyle(Press(small: true)).disabled(busy)
                        .help("Open a GPX file on this device or drop it here.")
                }
            }
            if roaming {
                RoamLaunch(game: game)
            } else {
                routes.modifier(RideMenuInput(game: game, panel: .realLife,
                                              enabled: inputEnabled && !busy && download == nil && !confirm,
                                              handle: navigate))
            }
            if !roaming, let message {
                Text(message).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.gold).lineLimit(2)
            } else {
                EarthCredits()
            }
        }
        .overlay(RoundedRectangle(cornerRadius:16).stroke(targeted ? Paint.mint : Color.clear,lineWidth:2))
        .dropDestination(for:URL.self) { urls,_ in
            guard let url = urls.first, !busy else { return false }
            roaming = false
            read(url); return true
        } isTargeted: { targeted = $0 }
        .task {
            let includeSaved = !game.previewOnly
            let local = await Task.detached {
                RouteCatalog(cities: RealTrack.cityRoutes(), rsve: RealTrack.rsveRoutes(),
                             saved: includeSaved ? RealTrack.saved() : [])
            }.value
            guard !Task.isCancelled else { return }
            library.cities = local.cities
            library.rsve = local.rsve
            let imported = Set(library.saved)
            library.saved += local.saved.filter { !imported.contains($0) }
            guard selected == nil else { return }
            if let course = game.world.track, !course.isRoaming {
                let route = course.sourceRoute
                if course.outbound == nil { oneWay.insert(RouteCatalog.key(route)) }
                if !library.bundled(route), !library.saved.contains(route) { library.saved.insert(route, at: 0) }
                selected = route
            } else {
                selected = library.first
            }
        }
        .onChange(of: selected?.id) { _, _ in
            inspecting = false
            if cursor != nil { cursor = nil; focusUse = true }
        }
        .onChange(of: roaming) { _, _ in cursor = nil; focusUse = false }
        .task(id: "\(selected?.id ?? "")-\(refresh)") {
            guard let route = selected else { return }
            let check = await OfflineMaps.shared.status(for: route, server: game.online.mapServer)
            guard !Task.isCancelled else { return }
            inventory = (route.id, check)
            if check.complete, game.preview, game.liveEarth, game.world.track?.sourceRoute == route {
                game.liveEarth = false
            }
        }
        .rideSheet(item: $download, onDismiss: {
            inventory = nil
            refresh &+= 1
        }) { route in
            OfflineMapSheet(track: route, server: game.online.mapServer) {
                inventory = nil
                inspecting = true
            }
        }
        .onDisappear { importing?.cancel() }
        .alert("Remove this route from this device?",isPresented:$confirm) {
            Button("Remove",role:.destructive) {
                guard let t = selected, !library.bundled(t), library.saved.contains(t) else { return }
                do {
                    if !game.previewOnly { try t.delete() }
                    game.forgetRoute(t)
                    library.saved.removeAll { $0 == t }
                    selected = library.saved.first ?? library.first
                    message = nil
                } catch { message = error.localizedDescription }
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Past ride summaries and FIT files stay on this device, including any route maps saved with those rides.") }
    }

    private var course: RealTrack? {
        selected.map { $0.rideRoute(turnAround: !oneWay.contains(RouteCatalog.key($0))) }
    }

    private func useRoute() {
        guard game.preview, game.panel == .realLife, let course, status != nil, !busy else { return }
        game.chooseRoute(course.sourceRoute, turnAround: course.outbound != nil)
        if game.world.track == course { game.liveEarth = stream }
    }

    // Moving the highlight never fetches a route. Confirm the row for its
    // preview, then confirm Use route separately after checking map coverage.
    private func navigate(_ action: RideMenuAction) {
        if action == .back { game.panel = .setup; return }
        guard !busy, !roaming else { return }
        let rows = library.sections.flatMap(\.entries)
        guard !rows.isEmpty else { return }
        let current = cursor ?? selected.map(RouteCatalog.key)
        let i = rows.firstIndex { $0.id == current } ?? 0
        if action == .confirm {
            if focusUse { useRoute() }
            else if rows[i].id == selected.map(RouteCatalog.key) {
                cursor = nil
                focusUse = true
            } else {
                cursor = rows[i].id
                choose(rows[i])
            }
        } else if action == .right && selected != nil {
            cursor = nil
            focusUse = true
        } else {
            let offset = action == .up ? -1 : action == .down ? 1 : 0
            cursor = rows[min(rows.count - 1, max(0, i + offset))].id
            focusUse = false
        }
    }

    private var routes: some View {
        return HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 8) {
                RouteLibrary(catalog: library, selected: course, cursor: cursor) { entry in
                    cursor = nil
                    focusUse = false
                    choose(entry)
                }.disabled(busy)
                if catalogFailed {
                    Button { catalogRefresh &+= 1 } label: {
                        Label("Atlas unavailable · Retry", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
                    }.buttonStyle(.plain)
                }
            }.frame(width: 290)
            if let course {
                details(course).disabled(busy)
            } else {
                Text("Choose a route or drop a GPX here.").foregroundStyle(Paint.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).tile(targeted)
            }
        }
        .frame(maxHeight: .infinity)
        .overlay {
            if busy { ProgressView("Loading route…").padding(20).glass() }
        }
        .task(id: catalogRefresh) {
            guard !game.previewOnly, library.classics.isEmpty else { return }
            catalogFailed = false
            do {
                let routes = try await catalog.routes(server: game.online.mapServer)
                guard !Task.isCancelled else { return }
                library.classics = routes
            } catch {
                if !Task.isCancelled { catalogFailed = true }
            }
        }
    }

    private func choose(_ entry: RouteCatalog.Entry) {
        switch entry {
        case .local(let track, _):
            message = nil
            selected = track.sourceRoute
        case .download(let route):
            let client = catalog, server = game.online.mapServer
            load { try await client.track(route, server: server) }
        }
    }

    private func actions(_ course: RealTrack) -> some View {
        let track = course.sourceRoute
        let key = RouteCatalog.key(track)
        let direction = track.isLoop ? "Loop" : course.outbound == nil ? "One way" : "Out & back"
        let removable = !library.bundled(track) && library.saved.contains(track)
        return Menu {
            if !track.isLoop {
                Toggle("Turn around", isOn: Binding(
                    get: { !oneWay.contains(key) },
                    set: { if $0 { oneWay.remove(key) } else { oneWay.insert(key) } }
                )).help("Turn at the checkered gate and ride back to the start.")
            }
            if removable {
                if !track.isLoop { Divider() }
                Button(role: .destructive) { confirm = true } label: {
                    Label("Remove local route", systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(direction)
                if !track.isLoop || removable { Image(systemName: "chevron.down").font(.caption.bold()) }
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.mint)
            .padding(.horizontal, 9).frame(height: 27)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(track.isLoop && !removable)
            .accessibilityLabel("Route actions").accessibilityValue(direction)
            .help("Choose a return trip or remove a local route.")
    }

    private func details(_ course: RealTrack) -> some View {
        let track = course.sourceRoute
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(track.routeTitle).font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.8).help(track.name)
                Spacer(minLength: 12)
                Toggle("Reverse", isOn: Binding(
                    get: { track.isReversed },
                    set: { setReversed($0, for: track) }
                )).toggleStyle(.switch).controlSize(.small).fixedSize()
                    .font(.system(size: 13, weight: .semibold))
                    .tint(Paint.mint).disabled(track.id == track.reverseID)
                    .help(track.isLoop ? "Ride the loop in the opposite direction." : "Swap the start and end of the route.")
                Picker("Preview", selection: $inspecting) {
                    Text("Map").tag(false)
                    Text("3D").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 105)
                    .help("See the route from above or preview the streets in 3D.")
            }.frame(height: 30)
            if inspecting {
                MapOverview(track: course, refresh: refresh, previewWeather: game.weatherSettings.manual,
                            localServer: game.online.mapServer,
                            liveServer: stream && !game.previewOnly ? game.online.mapServer : nil).id(course.id)
            } else {
                TrackMapView(track: course, distance: 0, overview: true)
            }
            HStack(spacing: 12) {
                Text(RideWorld.real(course).distanceLabel).digits(17)
                Label("\(course.ascent) m", systemImage: "mountain.2.fill").digits(15)
                actions(course)
                Spacer(minLength: 0)
                Text(track.elevationNote).foregroundStyle(Paint.dim).lineLimit(2).font(.system(size: 11))
            }
            ProfileGraph(distance: 0, world: .real(course), marker: false).frame(height: 44)
            HStack(spacing: 8) {
                mapOptions.font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if let status, !status.complete || status.downloaded > 0 {
                    Button { download = track } label: {
                        Text(status.complete ? "Manage download" : status.downloaded > 0 ? "Resume preload" : "Preload route")
                    }.buttonStyle(Press(small: true)).fixedSize()
                        .help("Save all missing map areas for this route before riding.")
                }
                Button("Use route", action: useRoute)
                    .buttonStyle(Press(accent: true)).fixedSize().disabled(status == nil)
                    .rideCursor(focusUse)
                    .help("Return to ride setup with this route.")
            }
        }
    }

    @ViewBuilder private var mapOptions: some View {
        if let status {
            if status.complete {
                Label(status.downloaded == 0 ? "Included offline" : "Preloaded · No streaming",
                      systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Stream missing areas", isOn: $allowStreaming)
                        .toggleStyle(.switch).controlSize(.small).help(MapHelp.maps)
                    Text(allowStreaming ? "3D and rides share area IDs with map providers." : "Only local maps will appear.")
                        .font(.system(size: 11)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            ProgressView("Checking map…").controlSize(.small)
        }
    }

    private func pick() {
        #if os(macOS)
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [UTType(filenameExtension:"gpx") ?? .xml]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Import route"
        if picker.runModal() == .OK, let url = picker.url { read(url) }
        #else
        iPadFiles.pick([UTType(filenameExtension: "gpx") ?? .xml]) { read($0[0]) }
        #endif
    }

    private func read(_ url: URL) {
        load { try await RealResources.read(url, online: false) }
    }

    private func setReversed(_ reversed: Bool, for track: RealTrack) {
        guard !busy, track.isReversed != reversed else { return }
        if let stored = library.storedDirection(reversed, of: track) {
            selected = stored
            message = nil
        } else {
            load { try track.reversed() }
        }
    }

    private func load(_ operation: @escaping @Sendable () async throws -> RealTrack) {
        guard !busy else { return }
        busy = true
        message = nil
        let persist = !game.previewOnly
        importing = Task {
            defer { busy = false }
            do {
                let task = Task.detached(priority:.userInitiated) {
                    let route = try await operation()
                    try Task.checkCancellation()
                    if persist && !RealTrack.premade().contains(where: { $0.covers(route) }) { try route.save() }
                    return route
                }
                let route = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                guard !Task.isCancelled else { return }
                if !library.bundled(route) {
                    library.saved.removeAll { $0 == route }
                    library.saved.insert(route, at: 0)
                }
                selected = route
                inspecting = false
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
}

struct EarthCredits: View {
    @Environment(\.openURL) private var openURL
    private func credit(_ title: String, _ url: String) -> some View {
        Button(title) { openURL(URL(string:url)!) }.buttonStyle(.plain)
    }

    var body: some View {
        HStack(spacing:8) {
            credit("OpenFreeMap","https://openfreemap.org/")
            credit("© OpenMapTiles","https://openmaptiles.org/")
            credit("© OpenStreetMap contributors · ODbL","https://www.openstreetmap.org/copyright")
            credit("Mapzen terrain","https://github.com/tilezen/joerd/blob/master/docs/attribution.md")
            credit("Open-Meteo","https://open-meteo.com/")
            credit("Copernicus","https://doi.org/10.5270/ESA-c5d3d65")
        }.font(.system(size:10,weight:.medium)).foregroundStyle(Paint.dim).lineLimit(1).minimumScaleFactor(0.75)
    }
}

struct EarthSettings: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    let track: RealTrack

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(track.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
            if track.isRoaming {
                HStack(spacing: 10) {
                    if let roam = game.ride.roam {
                        TrackMapView(track: track, distance: 0, streets: game.scenery.snapshot?.mapRoads ?? [], roam: roam)
                            .frame(width: 92, height: 52)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Streaming streets").fontWeight(.semibold).foregroundStyle(Paint.mint)
                        if let point = game.ride.location, let roam = game.ride.roam {
                            Text(String(format: "%.5f°, %.5f°  ·  ", point.latitude, point.longitude)
                                 + RoamCompass.label(roam.pose.bearing * 180 / .pi)).digits(12)
                        }
                    }
                }
                RoamControlsGuide(controls: game.roamControls)
                    .onChange(of: game.roamControls.clickSteering) { _, _ in game.objectWillChange.send() }
                WeatherPicker(settings: $game.weatherSettings)
            } else {
                HStack(spacing:15) {
                    TrackMapView(track:track,distance:0,overview:true).frame(width:171,height:84)
                    VStack(alignment:.leading,spacing:4) {
                        Text(game.world.distanceLabel+"  ·  ↑ \(track.ascent) m").digits(15)
                        ProfileGraph(distance:0,world:game.world,marker:false).frame(height:45)
                        if game.preview && !track.isLoop {
                            Toggle("Turn around at goal", isOn: Binding(
                                get: { track.outbound != nil },
                                set: { game.chooseRoute(track, turnAround: $0) }
                            )).toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .semibold))
                        } else {
                            Text(track.outbound == nil ? "Auto-steer to the finish" : "Out and back")
                                .foregroundStyle(Paint.dim).font(.system(size:12))
                        }
                    }
                }
                HStack {
                    Label(game.liveEarth ? "Streaming missing areas" : "Local maps only", systemImage: "map")
                        .foregroundStyle(Paint.mint).help(MapHelp.maps)
                    Spacer()
                    if game.liveEarth {
                        Button("Stop streaming") { game.liveEarth = false }
                            .buttonStyle(.plain).help("Keep using local maps and the selected weather.")
                    }
                }.font(.system(size: 12, weight: .semibold))
                WeatherPicker(settings: $game.weatherSettings)
            }
            if online.riding || (game.preview && online.enabled) {
                HStack {
                    Label("Sharing position · \(online.roomLabel)", systemImage: "person.2.fill")
                        .foregroundStyle(Paint.mint)
                        .help("Online Real Life rides share your virtual position automatically.")
                    if online.room.isEmpty, online.identity?.guest == false, game.source != .demo,
                       game.preview || online.state?.mapDemand == true {
                        Spacer()
                        Toggle("Share tile counts", isOn: $online.suggestMapImprovements)
                            .toggleStyle(.switch).controlSize(.small)
                            .help("Count visited map areas for this ride. The server saves only totals without route or rider IDs.")
                    }
                }.font(.system(size: 12, weight: .medium))
            }
        }.padding(16).tile()
    }
}

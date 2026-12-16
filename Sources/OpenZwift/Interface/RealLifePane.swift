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
    @State private var tracks = [RealTrack]()
    @State private var premade = [RealTrack]()
    @State private var browsingPremade = true
    @State private var download: RealTrack?
    @State private var weather = RideWeatherSettings()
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
    @State private var roaming = false
    @State private var strava = false
    @State private var oneWay = Set<String>()
    @State private var browseAtlas = false
    @State private var catalog = AtlasStream()

    private var status: OfflineMapStatus? {
        guard let selected, inventory?.id == selected.id else { return nil }
        return inventory?.status
    }

    private var stream: Bool { allowStreaming && status?.complete == false }

    private var atlas: OnlineServer? {
        !roaming && !game.previewOnly ? game.online.mapServer : nil
    }

    var body: some View {
        VStack(spacing:10) {
            HStack(spacing: 6) {
                Label("Real Life",systemImage:"map.fill").font(.system(size:22,weight:.heavy,design:.rounded))
                Picker("Navigation", selection: $roaming) {
                    Text("Route").tag(false)
                    Text("Free roam").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 180).disabled(busy)
                    .help("Follow a fixed route automatically or steer through streets in free roam.")
                Spacer()
                if !roaming {
                    Button("Atlas routes") { browseAtlas = true }
                        .buttonStyle(Press(small: true)).disabled(busy || atlas == nil)
                        .help("Browse featured routes from the game server.")
                        .popover(isPresented: $browseAtlas) {
                            if let atlas {
                                AtlasRouteList(server: atlas, catalog: catalog) { route in
                                    browseAtlas = false
                                    let client = catalog
                                    load { try await client.track(route, server: atlas) }
                                }
                            }
                        }
                    Button("Strava rides") { strava = true }
                        .buttonStyle(Press(small: true)).disabled(busy || game.previewOnly)
                    Button { pick() } label: { Label("Import GPX",systemImage:"square.and.arrow.down") }
                        .buttonStyle(Press(small:true)).disabled(busy)
                        .help("Open a GPX file on this device. Choose map and weather options before you ride.")
                }
            }
            if roaming {
                RoamLaunch(game: game, route: selected)
            } else {
                routes
            }
            if !roaming, let message {
                Text(message).font(.system(size:12,weight:.medium)).foregroundStyle(Paint.gold).lineLimit(2)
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
            roaming = game.world.track?.isRoaming == true
            weather = game.conditions.settings
            selected = roaming ? nil : game.world.track?.sourceRoute
            if let selected, game.world.track?.outbound == nil {
                oneWay.insert(min(selected.id, selected.reverseID))
            }
            let includeSaved = !game.previewOnly
            let (saved, builtIn) = await Task.detached {
                (includeSaved ? RealTrack.saved() : [], RealTrack.premade())
            }.value
            guard !Task.isCancelled else { return }
            for t in saved where !t.isRoaming && !tracks.contains(t) { tracks.append(t) }
            premade = builtIn
            if let t = selected {
                browsingPremade = isPremade(t)
                if !browsingPremade && !tracks.contains(t) { tracks.insert(t,at:0) }
            } else {
                selected = builtIn.first ?? tracks.first
                browsingPremade = !builtIn.isEmpty
            }
        }
        .onChange(of: selected?.id) { _, _ in inspecting = false }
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
        .sheet(isPresented: $strava) {
            let website = OnlineServer(game.online.address)?.url.appendingPathComponent("connections")
            StravaRidesPane(rider: game.library.active, login: game.strava, website: website) { route in
                load { route }
            }
        }
        .onDisappear { importing?.cancel() }
        .alert("Remove this route from this device?",isPresented:$confirm) {
            Button("Remove",role:.destructive) {
                guard let t = selected, !browsingPremade, tracks.contains(t) else { return }
                do {
                    if !game.previewOnly { try t.delete() }
                    game.forgetRoute(t)
                    tracks.removeAll { $0 == t }
                    selected = tracks.first ?? premade.first
                    browsingPremade = tracks.isEmpty
                    message = nil
                } catch { message = error.localizedDescription }
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Past ride summaries and FIT files stay on this device, including any route maps saved with those rides.") }
    }

    private func isPremade(_ route: RealTrack) -> Bool { premade.contains { $0.covers(route) } }

    @ViewBuilder private var mapOptions: some View {
        if let status {
            if status.complete {
                Label(status.downloaded == 0 ? "Included offline" : "Preloaded · No streaming",
                      systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
            } else {
                Toggle("Stream missing areas", isOn: $allowStreaming)
                    .toggleStyle(.switch).help(MapHelp.maps)
                Text(allowStreaming ? "3D preview and riding load missing streets and terrain from Atlas and map providers using area IDs." :
                        "Only saved areas appear in 3D. Preload the route for full coverage.")
                    .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ProgressView("Checking map…").controlSize(.small)
        }
    }

    private var routes: some View {
        HStack(alignment:.top,spacing:14) {
            VStack(alignment:.leading,spacing:8) {
                RouteLibrary(premade: premade, saved: tracks, busy: busy, browsingPremade: $browsingPremade,
                             selected: $selected, message: $message)
                if selected != nil {
                    Divider()
                    mapOptions.font(.system(size: 13, weight: .semibold)).disabled(busy)
                    WeatherPicker(settings: $weather).disabled(busy)
                }
            }.frame(width:263)
            if let t = selected {
                let key = min(t.id, t.reverseID)
                let course = t.rideRoute(turnAround: !oneWay.contains(key))
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(t.name).font(.system(size:17,weight:.bold)).lineLimit(1)
                        Spacer()
                        Picker("Preview", selection: $inspecting) {
                            Text("Route").tag(false)
                            Text("3D").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 110)
                            .help("See the route from above or preview the streets in 3D.")
                        Button { reverse(t) } label: {
                            Label(t.isLoop ? "Reverse loop" : "Reverse", systemImage: "arrow.left.arrow.right")
                        }.buttonStyle(Press(small:true)).disabled(busy)
                            .help(t.isLoop ? "Ride the loop in the opposite direction" : "Start at the other end")
                        if !browsingPremade && tracks.contains(t) && !busy {
                            IconButton(icon:"trash",label:"Remove local route",size:30) { confirm = true }
                        }
                    }
                    if inspecting {
                        MapOverview(track: t, style: nil, refresh: refresh, previewWeather: weather.manual,
                                    localServer: game.online.mapServer, liveServer: stream ? atlas : nil).id(t.id)
                    } else {
                        TrackMapView(track:course,distance:0,overview:true)
                    }
                    HStack {
                        Text(RideWorld.real(course).distanceLabel+"   ↑ \(course.ascent) m").digits(15)
                        if !t.isLoop {
                            Toggle("Turn around", isOn: Binding(
                                get: { !oneWay.contains(key) },
                                set: { if $0 { oneWay.remove(key) } else { oneWay.insert(key) } }
                            )).toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .semibold))
                                .disabled(busy).help("Turn at the checkered gate and ride back to the start")
                        }
                        Spacer()
                        Text(t.elevationNote).foregroundStyle(Paint.dim).lineLimit(2).font(.system(size:11))
                    }
                    ProfileGraph(distance:0,world:.real(course),marker:false).frame(height:44)
                    HStack {
                        if let status, !status.complete || status.downloaded > 0 {
                            Button { download = t } label: {
                                Label(status.complete ? "Manage download" : status.downloaded > 0 ? "Resume preload" : "Preload route",
                                      systemImage: "arrow.down.circle")
                            }.buttonStyle(Press(small: true)).disabled(busy)
                                .help("Save all missing map areas for this route before riding.")
                        }
                        Spacer()
                        Button("Use route") {
                            game.chooseRoute(t, turnAround: course.outbound != nil)
                            if game.world.track == course {
                                game.scenery.mapStyle = nil
                                game.liveEarth = stream
                                game.conditions.settings = weather
                            }
                        }.buttonStyle(Press(accent:true,small:true)).disabled(busy || status == nil)
                            .help("Return to ride setup with this route, map and weather.")
                    }
                }
            } else {
                VStack(spacing:12) {
                    EarthMap(markers:[])
                    Text("Bring your own route").font(.system(size:18,weight:.bold))
                    Text("Drop a GPX here and download the scenery, or choose a premade course to ride offline.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.padding(16).tile(targeted)
            }
        }.frame(maxHeight:.infinity)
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

    private func reverse(_ t: RealTrack) { load { try t.reversed() } }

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
                browsingPremade = isPremade(route)
                if !browsingPremade {
                    tracks.removeAll { $0.id == route.id }
                    tracks.insert(route,at:0)
                }
                selected = route
                inspecting = false
                message = browsingPremade ? nil : "Route ready. Choose your weather, then select Use route."
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
}

private struct AtlasRouteList: View {
    let server: OnlineServer
    let catalog: AtlasStream
    let select: (AtlasStream.Route) -> Void
    @State private var routes: [AtlasStream.Route]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Atlas routes").font(.headline)
            if let routes {
                if routes.isEmpty { Text("No featured routes yet.") }
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(routes) { route in
                            Button { select(route) } label: {
                                HStack {
                                    Text(route.name + " · " + route.country).lineLimit(2)
                                    Spacer()
                                    Text(String(format: "%.1f km", Double(route.metres) / 1000)).digits(13)
                                }.padding(10).tile()
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 300)
            } else if failed {
                Text("Couldn’t load Atlas. Check your connection and reopen this list.")
            } else {
                ProgressView("Loading routes…")
            }
        }.padding(16).frame(width: 370).preferredColorScheme(.dark)
            .task {
                do { routes = try await catalog.routes(server: server) }
                catch { failed = true }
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

struct RideConditionsPicker: View {
    @ObservedObject var conditions: LocalWeather

    var body: some View {
        WeatherPicker(settings: $conditions.settings)
    }
}

struct EarthSettings: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    let track: RealTrack

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(track.name).font(.system(size:17,weight:.bold)).lineLimit(1)
                Spacer()
                if game.preview {
                    Button(track.isRoaming ? "Change / GPX" : "Routes") { game.open(.realLife) }
                        .buttonStyle(Press(small:true))
                }
            }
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
                RideConditionsPicker(conditions: game.conditions)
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
                RideConditionsPicker(conditions: game.conditions)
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

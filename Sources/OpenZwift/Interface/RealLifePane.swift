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
    @State private var studio: RealTrack?
    @State private var mapStyle: RideMapLook?
    @State private var survey: RealTrack?
    @State private var coverage: (trackID: String, meters: Double)?
    @State private var lastQuality: MapStyle?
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
    @State private var gpxLive = false
    @State private var classics = [AtlasStream.Route]()
    @State private var catalog = AtlasStream()

    private var liveServer: OnlineServer? {
        gpxLive && !roaming && mapStyle != .realistic && !game.previewOnly ? game.online.mapServer : nil
    }

    var body: some View {
        VStack(spacing:10) {
            HStack(spacing: 6) {
                Label("Real Life",systemImage:"map.fill").font(.system(size:22,weight:.heavy,design:.rounded))
                Picker("Navigation", selection: $roaming) {
                    Text("Route").tag(false)
                    Text("Free roam").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 180).disabled(busy)
                Spacer()
                Button("Worlds") { game.panel = .worlds }.buttonStyle(Press(small:true))
                if !roaming {
                    if let hamburg = premade.first(where: { $0.name == "Hamburg · Außenalster" }) {
                        Button("Try Hamburg") {
                            browsingPremade = true
                            selected = hamburg
                            message = nil
                        }.buttonStyle(Press(small:true)).disabled(busy)
                    }
                    Button("Strava rides") { strava = true }
                        .buttonStyle(Press(small: true)).disabled(busy || game.previewOnly)
                    Button { pick() } label: { Label("Import GPX",systemImage:"square.and.arrow.down") }
                        .buttonStyle(Press(accent:true,small:true)).disabled(busy)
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
            if roaming { gpxLive = false }
            roaming = false
            read(url); return true
        } isTargeted: { targeted = $0 }
        .task {
            roaming = game.world.track?.isRoaming == true
            // Roaming consent does not grant permission to upload GPX elevation samples.
            gpxLive = !roaming && game.liveEarth
            mapStyle = game.scenery.mapStyle
            lastQuality = mapStyle?.quality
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
        .task(id: liveServer?.url) {
            classics = []
            guard let server = liveServer else { return }
            let routes = try? await catalog.routes(server:server)
            if !Task.isCancelled { classics = routes ?? [] }
        }
        .onChange(of: gpxLive) { _, allow in
            if !allow && game.ride.roam == nil { game.liveEarth = false }
        }
        #if os(macOS)
        .task(id: selected?.id) { await checkCoverage() }
        .rideSheet(item: $survey, onDismiss: {
            refresh &+= 1
            Task { await checkCoverage() }
        }) { route in
            PhotoMapSheet(track: route) { distance in
                coverage = (route.id, distance)
                mapStyle = .realistic
                inspecting = true
            }
        }
        #endif
        .rideSheet(item: $studio, onDismiss: { refresh &+= 1 }) { route in
            MapStudio(track: route, online: game.online, premade: isPremade(route), apply: { look in
                mapStyle = look.map(RideMapLook.game)
                inspecting = true
            }, style: mapStyle?.quality ?? .normal)
        }
        .rideSheet(item: $download, onDismiss: { refresh &+= 1 }) { route in
            OfflineMapSheet(track: route) {
                mapStyle = .game(.normal)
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

    private var scanStart: Double? {
        guard let coverage, coverage.trackID == selected?.id else { return nil }
        return coverage.meters
    }

    private func checkCoverage() async {
        guard let route = selected else { coverage = nil; return }
        let start = await PhotoMapLibrary.shared.firstDistance(on: route)
        guard !Task.isCancelled, selected == route else { return }
        coverage = start.map { (route.id, $0) }
    }

    private var lookPicker: some View {
        HStack(spacing: 7) {
            #if os(macOS)
            Picker("Map look", selection: Binding(get: { mapStyle == .realistic }, set: { realistic in
                if realistic {
                    lastQuality = mapStyle?.quality
                    mapStyle = .realistic
                    if scanStart == nil { survey = selected }
                    else { inspecting = true }
                } else {
                    mapStyle = lastQuality.map(RideMapLook.game)
                }
            })) {
                Text("Game").tag(false)
                Text("Realistic").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            #else
            Text("Game quality").font(.caption.bold())
            #endif
            if mapStyle == .realistic {
                Label("Local", systemImage: "lock.fill").foregroundStyle(Paint.mint)
                    .frame(width: 96)
            } else {
                Picker("Game quality", selection: $mapStyle) {
                    Text("Auto").tag(RideMapLook?.none)
                    Text("Normal").tag(RideMapLook?.some(.game(.normal)))
                    Text("High").tag(RideMapLook?.some(.game(.high)))
                }.labelsHidden().pickerStyle(.menu).frame(width: 96)
            }
        }.disabled(busy)
    }

    private var lookHint: String {
        if mapStyle == .realistic {
            return scanStart == nil ? "Import a survey in Local 3D maps." :
                "Local scan · Offline scenery fills gaps."
        }
        if liveServer != nil { return "Live Atlas loads nearby scenery as you ride. High adds imagery where available." }
        if selected.map(isPremade) == true { return "Normal and High are ready offline." }
        return mapStyle == .game(.high) ? "High uses satellite imagery where available." :
            "Turn on Live scenery for Atlas routes and automatic tile streaming."
    }

    private var routes: some View {
        HStack(alignment:.top,spacing:14) {
            VStack(alignment:.leading,spacing:8) {
                RouteLibrary(premade: premade, saved: tracks, busy: busy, browsingPremade: $browsingPremade,
                             selected: $selected, message: $message)
                if selected != nil { lookPicker }
                Text(lookHint)
                    .font(.system(size: 11.5)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                Toggle(mapStyle == .realistic ? "Live data" : (!gpxLive && game.useRealWeather ? "Live scenery & weather" : "Live scenery"),isOn:$gpxLive)
                    .toggleStyle(.switch).font(.system(size:14,weight:.bold)).disabled(busy)
                if let server = liveServer, !classics.isEmpty {
                    Menu {
                        ForEach(classics) { route in
                            Button("\(route.name) · \(route.country) · \(String(format:"%.1f", Double(route.metres)/1000)) km") {
                                let client = catalog
                                load { try await client.track(route, server:server) }
                            }
                        }
                    } label: {
                        Label("Atlas routes", systemImage:"globe.europe.africa")
                    }.disabled(busy).help("Save a featured GPX to this Mac. Live scenery streams nearby tiles as you ride.")
                }
                if gpxLive { RealWeatherToggle(game:game).disabled(busy) }
                Text(mapStyle == .realistic ?
                     "Live can send positions to Open-Meteo for weather and missing GPX heights. 3D surveys stay local." :
                     "Live previews and rides send nearby tile IDs to map services and the game server. Open-Meteo gets positions for weather and missing GPX heights.")
                    .font(.system(size:11.5)).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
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
                        Button { reverse(t) } label: {
                            Label(t.isLoop ? "Reverse loop" : "Reverse", systemImage: "arrow.left.arrow.right")
                        }.buttonStyle(Press(small:true)).disabled(busy)
                            .help(t.isLoop ? "Ride the loop in the opposite direction" : "Start at the other end")
                        if !browsingPremade && tracks.contains(t) && !busy {
                            IconButton(icon:"trash",label:"Remove local route",size:30) { confirm = true }
                        }
                    }
                    if inspecting {
                        MapOverview(track: t, style: mapStyle, refresh: refresh,
                                    initialDistance: mapStyle == .realistic ? scanStart ?? 0 : 0, liveServer:liveServer).id(t.id)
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
                        if mapStyle == .realistic {
                            Button { survey = t } label: {
                                Label("Local 3D maps", systemImage: "cube.transparent.fill")
                            }.buttonStyle(Press(accent: scanStart == nil, small: true)).disabled(busy)
                            if scanStart != nil {
                                Label("Installed", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Paint.mint).font(.system(size:12,weight:.semibold))
                            }
                        } else {
                            if isPremade(t) {
                                Label("Offline 3D", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Paint.mint).font(.system(size:12,weight:.semibold))
                            } else {
                                OfflineMapButton(track: t, refresh: refresh) { download = t }.id(t.id).disabled(busy)
                            }
                            Button { studio = t } label: {
                                Label("AI generate map look", systemImage: "sparkles")
                            }.buttonStyle(Press(small:true)).disabled(busy)
                        }
                        Spacer()
                        Button("Use route") {
                            game.chooseRoute(t, turnAround: course.outbound != nil)
                            if game.world.track == course {
                                game.scenery.mapStyle = mapStyle
                                game.liveEarth = gpxLive
                            }
                        }.buttonStyle(Press(accent:true,small:true)).disabled(busy || (mapStyle == .realistic && scanStart == nil))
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
        let live = gpxLive
        load { try await RealResources.read(url,online:live) }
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
                message = browsingPremade ? nil : (liveServer == nil ? "Route ready. Download the map for offline 3D or use live scenery." : "Route ready. Preview in 3D or choose Use route to ride.")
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

struct RealWeatherToggle: View {
    @ObservedObject var game: Game
    var live = true

    var body: some View {
        Toggle(live ? "Use real weather" : "Weather when live",isOn:$game.useRealWeather)
            .toggleStyle(.switch).fontWeight(.semibold)
            .help("With live scenery on, Open-Meteo receives your approximate virtual position. Wind affects speed. Rain slows the bike and reduces grip.")
    }
}

/// Show the preference before live requests can start. Choosing scenery
/// alone must be possible even when already previewing a mapped course.
struct LiveRideSettings: View {
    @ObservedObject var game: Game

    var body: some View {
        HStack {
            Toggle("Live scenery",isOn:$game.liveEarth)
                .help("Share nearby tile IDs with map providers and the game server.")
            Spacer()
            RealWeatherToggle(game:game,live:game.liveEarth)
        }.toggleStyle(.switch)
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
                        Text("Live map on").fontWeight(.semibold).foregroundStyle(Paint.mint)
                        if let point = game.ride.location, let roam = game.ride.roam {
                            Text(String(format: "%.5f°, %.5f°  ·  ", point.latitude, point.longitude)
                                 + RoamCompass.label(roam.pose.bearing * 180 / .pi)).digits(12)
                        }
                    }
                }
                RoamControlsGuide(controls: game.roamControls)
                    .onChange(of: game.roamControls.clickSteering) { _, _ in game.objectWillChange.send() }
                RealWeatherToggle(game:game)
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
                LiveRideSettings(game:game)
            }
            if online.riding || (game.preview && online.enabled) {
                Label("Live map · \(online.roomLabel)", systemImage: "person.2.fill")
                    .foregroundStyle(Paint.mint)
                    .help("Online Real Life rides share your virtual position automatically.")
                if online.room.isEmpty, online.identity?.guest == false, game.source != .demo,
                   game.preview || online.state?.mapDemand == true {
                    Toggle("Share tile counts for this ride", isOn: $online.suggestMapImprovements)
                        .toggleStyle(.switch).font(.system(size: 13, weight: .medium))
                        .help("Let this server count visited map tiles for scenery improvements. Only tile totals are saved. No route or rider ID is kept.")
                }
            } else if game.preview {
                Button { game.open(.online) } label: {
                    Label("Ride online to share your position", systemImage: "person.2.fill").foregroundStyle(Paint.mint)
                }.buttonStyle(.plain)
            }
        }.padding(16).tile()
    }
}

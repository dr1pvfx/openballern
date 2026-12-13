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
    @State private var studio: RealTrack?
    @State private var mapStyle: MapStyle?
    @State private var inspecting = false
    @State private var refresh = 0
    @State private var selected: RealTrack?
    @State private var busy = false
    @State private var importing: Task<Void,Never>?
    @State private var message: String?
    @State private var confirm = false
    @State private var targeted = false
    @State private var roaming = false
    @State private var gpxLive = false

    var body: some View {
        VStack(spacing:10) {
            HStack {
                Label("Real Life",systemImage:"map.fill").font(.system(size:22,weight:.heavy,design:.rounded))
                Picker("Navigation", selection: $roaming) {
                    Text("GPX route").tag(false)
                    Text("Free roam").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 223).disabled(busy)
                Spacer()
                Button("Worlds") { game.panel = .worlds }.buttonStyle(Press(small:true))
                if !roaming {
                    Button("Try Hamburg") { read(RealResources.url("Hamburg.gpx")) }.buttonStyle(Press(small:true)).disabled(busy)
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
            selected = roaming ? nil : game.world.track
            let includeSaved = !game.previewOnly
            let (saved, builtIn) = await Task.detached {
                (includeSaved ? RealTrack.saved() : [], RealTrack.premade())
            }.value
            guard !Task.isCancelled else { return }
            for t in saved where !t.isRoaming && !tracks.contains(t) { tracks.append(t) }
            premade = builtIn
            if let t = selected, !tracks.contains(t), !premade.contains(t) { tracks.insert(t,at:0) }
            if selected == nil { selected = tracks.first ?? premade.first }
        }
        .onChange(of: gpxLive) { _, allow in
            if !allow && game.ride.roam == nil { game.liveEarth = false }
        }
        .sheet(item: $studio, onDismiss: { refresh &+= 1 }) { route in
            MapStudio(track: route, online: game.online, premade: premade.contains(route), apply: { look in
                mapStyle = look
                inspecting = true
            }, style: mapStyle ?? .game)
        }
        .onDisappear { importing?.cancel() }
        .alert("Remove this route from this Mac?",isPresented:$confirm) {
            Button("Remove",role:.destructive) {
                guard let t = selected else { return }
                do {
                    if !game.previewOnly { try t.delete() }
                    game.forgetRoute(t)
                    tracks.removeAll { $0 == t }
                    selected = tracks.first ?? premade.first
                } catch { message = error.localizedDescription }
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Past ride summaries and FIT files stay on this Mac, including any route maps saved with those rides.") }
    }

    private func row(_ track: RealTrack) -> some View {
        Button { selected = track; message = nil } label: {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(track.name).fontWeight(.semibold).lineLimit(1)
                    Text(RideWorld.real(track).distanceLabel+"  ·  ↑ \(track.ascent) m")
                        .foregroundStyle(Paint.dim).digits(12)
                }
                Spacer()
                if selected == track { Image(systemName:"checkmark.circle.fill").foregroundStyle(Paint.orange) }
            }.padding(9).tile(selected == track)
        }.buttonStyle(.plain)
    }

    private var routes: some View {
        HStack(alignment:.top,spacing:14) {
            VStack(alignment:.leading,spacing:8) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing:5) {
                        if !tracks.isEmpty || busy {
                            HStack {
                                Text("ROUTES ON THIS MAC").captionStyle()
                                Spacer()
                                if busy { ProgressView().controlSize(.small) }
                            }
                            ForEach(tracks) { row($0) }
                        }
                        if !premade.isEmpty {
                            Text("PREMADE  ·  RSVE").captionStyle(Paint.mint).padding(.top, 4)
                            ForEach(premade.filter { !tracks.contains($0) }) { row($0) }
                        } else if tracks.isEmpty {
                            Text("Drop a GPX here, or try the Hamburg ride. Routes are saved locally for reuse.")
                                .font(.system(size:13)).foregroundStyle(Paint.dim).frame(maxWidth:.infinity,alignment:.leading).padding(10).tile()
                        }
                    }
                }
                if selected != nil {
                    Picker("Map look", selection: $mapStyle) {
                        Text("Auto").tag(MapStyle?.none)
                        Text("Game look").tag(MapStyle?.some(.game))
                        Text("Realistic").tag(MapStyle?.some(.realistic))
                    }.labelsHidden().pickerStyle(.segmented).disabled(busy)
                }
                Text(selected.map { premade.contains($0) } == true
                     ? "Both looks included offline. Live adds approved community maps."
                     : "Local tiles first. Live adds approved maps. Use AI to build missing areas.")
                    .font(.system(size: 11.5)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                Toggle(!gpxLive && game.useRealWeather ? "Live scenery & weather" : "Live scenery",isOn:$gpxLive)
                    .toggleStyle(.switch).font(.system(size:14,weight:.bold)).disabled(busy)
                if gpxLive { RealWeatherToggle(game:game).disabled(busy) }
                Text("Live shares tile IDs with map providers and the game server. Open-Meteo gets route samples for missing heights on import and approximate positions for live weather.")
                    .font(.system(size:11.5)).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
            }.frame(width:263)
            if let t = selected {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(t.name).font(.system(size:17,weight:.bold)).lineLimit(1)
                        Spacer()
                        Picker("Preview", selection: $inspecting) {
                            Text("Route").tag(false)
                            Text("3D").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 110)
                        Button("Reverse") { reverse(t) }.buttonStyle(Press(small:true))
                        if tracks.contains(t) {
                            IconButton(icon:"trash",label:"Remove local route",size:30) { confirm = true }
                        }
                    }
                    if inspecting {
                        MapOverview(track: t, style: mapStyle, refresh: refresh).id(t.id)
                    } else {
                        TrackMapView(track:t,distance:0,overview:true)
                    }
                    HStack {
                        Text(RideWorld.real(t).distanceLabel+"   ↑ \(t.ascent) m").digits(15)
                        Spacer()
                        Text(t.elevationNote).foregroundStyle(Paint.dim).lineLimit(2).font(.system(size:11))
                    }
                    ProfileGraph(distance:0,world:.real(t),marker:false).frame(height:44)
                    HStack {
                        Button { studio = t } label: {
                            Label("AI generate map look", systemImage: "sparkles")
                        }.buttonStyle(Press(small:true)).disabled(busy)
                        if premade.contains(t) {
                            Label("Offline 3D", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Paint.mint).font(.system(size:12,weight:.semibold))
                        }
                        Spacer()
                        Button("Use route") {
                            game.chooseWorld(.real(t))
                            if game.world.track == t {
                                game.scenery.mapStyle = mapStyle
                                game.liveEarth = gpxLive
                            }
                        }.buttonStyle(Press(accent:true,small:true)).disabled(busy)
                    }
                }
            } else {
                VStack(spacing:12) {
                    EarthMap(markers:[])
                    Text("Bring your own route").font(.system(size:18,weight:.bold))
                    Text("Import a GPX file or try the Hamburg route. Turn on live scenery to add terrain, buildings and weather.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.padding(16).tile(targeted)
            }
        }.frame(maxHeight:.infinity)
    }

    private func pick() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [UTType(filenameExtension:"gpx") ?? .xml]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Import route"
        if picker.runModal() == .OK, let url = picker.url { read(url) }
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
                    if persist { try route.save() }
                    return route
                }
                let route = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                guard !Task.isCancelled else { return }
                tracks.removeAll { $0.id == route.id }
                tracks.insert(route,at:0)
                selected = route
                inspecting = false
                message = "GPX ready. Choose AI generate map look to build 3D scenery with your local assistant."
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
                        Text("Auto-steer to the GPX finish").foregroundStyle(Paint.dim).font(.system(size:12))
                    }
                }
                LiveRideSettings(game:game)
            }
            if online.enabled && !online.room.isEmpty {
                Toggle("Share virtual position in \(online.roomLabel)",isOn:$online.shareLocation)
                    .toggleStyle(.switch).lineLimit(1).help("For this ride only. Maps your route position for other riders sharing in the same room.")
            } else {
                Button { game.open(.online) } label: {
                    Label("Join a private room to share positions",systemImage:"person.2.fill").foregroundStyle(Paint.mint)
                }.buttonStyle(.plain).disabled(!game.preview)
            }
        }.padding(16).tile()
    }
}

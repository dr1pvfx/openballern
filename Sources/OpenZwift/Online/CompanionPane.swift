import SwiftUI

struct CompanionPane: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @Binding var presented: Bool

    private enum Page: String, CaseIterable {
        case setup = "Setup", workouts = "Workouts", plans = "Plans", routes = "Routes", rides = "Rides"
    }
    @State private var page = Page.setup
    @State private var library: CompanionLibrary?
    @State private var status: String?
    @State private var busy = false
    @State private var withFiles = true
    @State private var reversedRoutes = Set<String>()
    @State private var confirmation: String?
    @State private var confirmed: (() -> Void)?
    @State private var transfer: Task<Void, Never>?
    private var rider: Rider { game.library.rider }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { presented = false } label: { Label("Lobby", systemImage: "chevron.left") }
                    .buttonStyle(Press(small:true))
                Picker("Companion", selection:$page) {
                    ForEach(Page.allCases, id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Spacer()
                IconButton(icon:"arrow.clockwise", label:"Refresh website data", size:33) {
                    if page == .workouts { game.syncWorkouts() }
                    run { _ in }
                }
                    .disabled(busy)
                if let client = online.companion {
                    Link(destination:client.server.url.appendingPathComponent("companion")) {
                        Label("Website", systemImage:"arrow.up.right.square")
                    }.foregroundStyle(Paint.mint)
                }
            }
            if let library {
                ScrollView {
                    LazyVStack(alignment:.leading, spacing:9) {
                        switch page {
                        case .setup: setup(library)
                        case .workouts: workouts(library)
                        case .plans: plans(library)
                        case .routes: routes(library)
                        case .rides: rides(library)
                        }
                    }.frame(maxWidth:.infinity, alignment:.leading)
                }.disabled(busy).id(page)
            } else {
                VStack(spacing:14) {
                    if busy { ProgressView() }
                    else { Button("Try again") { run { _ in } }.buttonStyle(Press(small:true)) }
                }.frame(maxWidth:.infinity, maxHeight:.infinity)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(busy ? "Connecting to your website…" : status ?? "Only the items you choose to send are uploaded.")
                    .foregroundStyle(status == nil ? Paint.dim : Paint.gold).lineLimit(2)
                Spacer()
                Text(online.companion?.server.url.host ?? "").foregroundStyle(Paint.dim).lineLimit(1)
            }.font(.system(size:12, weight:.medium))
        }.font(.system(size:14, weight:.medium))
        .onAppear { run { _ in } }
        .onChange(of: page) { _, page in
            if page == .workouts { game.syncWorkouts() }
        }
        .onDisappear { transfer?.cancel() }
        .alert("Confirm transfer", isPresented:Binding(get:{ confirmation != nil },set:{ if !$0 { confirmation = nil } })) {
            Button("Cancel", role:.cancel) { confirmed = nil }
            Button("Continue") { confirmed?(); confirmed = nil }
        } message: { Text(confirmation ?? "") }
    }

    private func confirm(_ prompt: String, action: @escaping () -> Void) {
        confirmation = prompt
        confirmed = action
    }

    /// Keep a transfer tied to the same account, local rider and screen. The
    /// request uses the authenticated origin, never an editable text field.
    private func run(refresh: Bool = true, success: String? = nil,
                     operation: @escaping @MainActor (CompanionClient) async throws -> Void) {
        guard !busy, let client = online.companion else { return }
        busy = true
        status = nil
        transfer = Task { @MainActor in
            defer { busy = false }
            do {
                try Task.checkCancellation()
                try await operation(client)
                if refresh {
                    let updated = try await client.fetch()
                    guard client.token == online.identity?.token, !Task.isCancelled else { return }
                    library = updated
                }
                status = success
            } catch {
                guard client.token == online.identity?.token, !Task.isCancelled else { return }
                if case OnlineError.expired = error { online.reset() }
                status = error.localizedDescription
            }
        }
    }

    @ViewBuilder private func setup(_ data: CompanionLibrary) -> some View {
        let local = CompanionProfile(rider)
        let websiteBike = data.garage.flatMap { try? DesignCatalog.applying($0, to:.standard) }
        let newCount = data.workouts.filter { workout in !game.trainingPlans.contains { $0.id == workout.id } }.count
        let available = data.profile != nil || data.garage != nil || newCount > 0
        HStack(spacing: 14) {
            VStack(alignment:.leading, spacing: 4) {
                Text("Website setup").font(.headline)
                Text(data.profile?.description ?? "No profile saved online").lineLimit(1)
                Text((websiteBike?.bikeName ?? "No bike saved online") + " · \(newCount) new workouts")
                    .foregroundStyle(Paint.dim).lineLimit(1)
            }
            Spacer()
            Button("Use website setup") {
                if rider == Rider(id:rider.id), !game.library.history.contains(where:{ $0.riderID == rider.id }) {
                    apply(data, profile:true, garage:true, workouts:true)
                } else {
                    confirm("Apply the website profile and kit to \(rider.name) on this device? This replaces matching settings and adds new workouts. Existing workouts, saved looks and history stay intact.") {
                        apply(data, profile:true, garage:true, workouts:true)
                    }
                }
            }.buttonStyle(Press(accent:true, small:true)).disabled(!available)
        }.padding(13).tile()
        HStack {
            VStack(alignment:.leading, spacing:3) {
                Text("On this device").font(.headline)
                Text(local.description).lineLimit(1)
                Text((rider.kit ?? .standard).bikeName).foregroundStyle(Paint.dim)
            }
            Spacer()
            VStack(alignment:.trailing, spacing:7) {
                HStack {
                    Button("Use web profile") {
                        confirm("Replace \(rider.name)’s measurements, FTP, display name, goal, world, traffic, ghost and speed settings (including calibration) on this device?") {
                            apply(data, profile:true, garage:false)
                        }
                    }.disabled(data.profile == nil)
                    Button("Send profile") {
                        let current = rider
                        confirm("Replace your website profile with \(local.description), traffic, preferred world, ghost and speed settings (including calibration)? The display name is public.") {
                            run(success:"Profile saved online.") { try await $0.saveProfile(current, library:data) }
                        }
                    }
                }
                HStack {
                    Button("Equip web kit") {
                        confirm("Replace \(rider.name)’s equipped kit on this device? Saved looks stay available in Garage.") {
                            apply(data, profile:false, garage:true)
                        }
                    }.disabled(data.garage == nil)
                    Button("Send kit") {
                        let kit = rider.kit ?? .standard
                        confirm("Replace the website kit with your current rider, bike and jersey, including printed text and logo masks?") {
                            run(success:"Kit saved online.") { try await $0.saveKit(kit, library:data) }
                        }
                    }
                }
            }.buttonStyle(Press(small:true))
        }.padding(13).tile()
        HStack {
            Text("Enter your measurements or estimate your FTP in Riders.").foregroundStyle(Paint.dim)
            Spacer()
            Button("Edit rider") { game.panel = .riders }.buttonStyle(Press(small:true))
        }
    }

    private func apply(_ data: CompanionLibrary, profile: Bool, garage: Bool, workouts: Bool = false) {
        guard game.preview else { return }
        do {
            let next = try data.setup(for:rider, level:game.progress.level, profile:profile, garage:garage)
            if game.saveRider(next, addingWorkouts:workouts ? data.workouts : []) {
                status = "Applied to \(next.name) on this device."
            }
        } catch { status = error.localizedDescription }
    }

    @ViewBuilder private func workouts(_ data: CompanionLibrary) -> some View {
        WorkoutSyncControls(game: game, online: online)
            .frame(maxWidth: .infinity, alignment: .leading).padding(13).tile()
        Text("CUSTOM WORKOUTS ONLINE").captionStyle()
        if data.workouts.isEmpty { Text("Create an interval workout online or send one from this device.").foregroundStyle(Paint.dim) }
        ForEach(data.workouts) { workout in
            workoutRow(workout) {
                Button("Use on device") { prepare(workout, data:data) }.buttonStyle(Press(accent:true, small:true))
            }
        }
        Text("CUSTOM WORKOUTS ON THIS DEVICE").captionStyle().padding(.top,5)
        if game.library.workouts.isEmpty { Text("Save a workout in Builder to send it to the website.").foregroundStyle(Paint.dim) }
        ForEach(game.library.workouts) { workout in
            let previous = data.workouts.first { $0.id == workout.id }
            workoutRow(workout) {
                Button(previous == workout ? "Saved" : "Send workout") {
                    let upload = {
                        run(success:"Workout saved online.") { try await $0.saveWorkout(workout, library:data) }
                    }
                    if previous != nil { confirm("Replace the website version of \(workout.name)?", action:upload) }
                    else { upload() }
                }.buttonStyle(Press(small:true)).disabled(previous == workout)
            }
        }
    }

    private func workoutRow<Content: View>(_ workout: Workout, @ViewBuilder action: () -> Content) -> some View {
        HStack(spacing:15) {
            BlockGraph(blocks:workout.blocks, ftp:rider.ftp).frame(width:115, height:35)
            Text(workout.name).fontWeight(.bold).lineLimit(1)
            Spacer()
            Text(durationText(workout.duration)).digits(14)
            action()
        }.padding(10).tile()
    }

    @ViewBuilder private func plans(_ data: CompanionLibrary) -> some View {
        if data.plans.isEmpty { Text("Create a workout plan on the website to see its sessions here.").foregroundStyle(Paint.dim) }
        ForEach(data.plans) { plan in
            Text(plan.name).font(.headline)
            let sessions = plan.sessions.sorted { $0.startsAt < $1.startsAt }
            ForEach(sessions.indices, id:\.self) { index in
                let session = sessions[index]
                if let workout = data.workouts.first(where:{ $0.id == session.workoutID }) {
                    let route = data.routes.first { "gpx-" + $0.id == session.world }
                    let name = route?.name ?? RideWorld(rawValue:session.world)?.name ?? ""
                    HStack {
                        Text(session.startsAt.formatted(date:.abbreviated, time:.shortened)).foregroundStyle(Paint.dim)
                        Text(workout.name).lineLimit(1).fontWeight(.bold)
                        Spacer()
                        Text(name).lineLimit(1)
                        Button("Set up") { prepare(workout, world:session.world, data:data) }
                            .buttonStyle(Press(accent:true, small:true))
                    }.padding(10).tile()
                }
            }
        }
        Button("Friends & scheduled rides") { game.panel = .friends }.buttonStyle(Press(small:true))
    }

    @ViewBuilder private func routes(_ data: CompanionLibrary) -> some View {
        Text("Use a website route to save its GPX geometry in Real Life, available to all local riders.").foregroundStyle(Paint.dim)
        if let client = online.companion {
            Link("Re-ride with Strava ↗", destination: client.server.url.appendingPathComponent("connections"))
                .foregroundStyle(Paint.mint)
        }
        if data.routes.isEmpty { Text("Save a Strava route or import GPX on the website, then refresh here.") }
        ForEach(data.routes) { route in
            HStack {
                Text(route.name).fontWeight(.bold).lineLimit(1)
                Spacer()
                Text(String(format:"%.2f km · %d m ↑", route.distance / 1000, route.ascent)).digits(14)
                Toggle("Reverse", isOn: Binding(
                    get: { reversedRoutes.contains(route.id) },
                    set: { if $0 { reversedRoutes.insert(route.id) } else { reversedRoutes.remove(route.id) } }
                )).toggleStyle(.switch).controlSize(.small).fixedSize()
                    .accessibilityLabel("Reverse " + route.name)
                Button("Use route") {
                    prepare(nil, world: "gpx-" + route.id, data: data, reverse: reversedRoutes.contains(route.id))
                }
                    .buttonStyle(Press(accent:true, small:true))
            }.padding(11).tile()
        }
    }

    private func prepare(_ workout: Workout?, world: String? = nil, data: CompanionLibrary, reverse: Bool = false) {
        let choose = {
            run(refresh:false) { client in
                var choice: RideWorld?
                if let world {
                    if let route = data.routes.first(where:{ "gpx-" + $0.id == world }) {
                        let track = try await client.track(route)
                        let directed = reverse ? try track.reversed() : track
                        choice = .real(directed.rideRoute(turnAround: workout == nil))
                    } else { choice = try RideJoin.resolve(world, tracks:[]) }
                }
                try Task.checkCancellation()
                guard client.token == online.identity?.token, game.preview, game.panel == .online else { return }
                if let choice {
                    if let track = choice.track, !game.previewOnly, RealTrack.load(id:track.sourceRoute.id) == nil { try track.save() }
                    game.chooseWorld(choice)
                    guard game.world == choice else { return }
                }
                if let workout { game.saveWorkout(workout) }
                else { game.mode = .free }
            }
        }
        if let workout, let local = game.library.workouts.first(where:{ $0.id == workout.id }), local != workout {
            confirm("Replace \(local.name) on this device with the website version?", action:choose)
        } else { choose() }
    }

    @ViewBuilder private func rides(_ data: CompanionLibrary) -> some View {
        Toggle("Upload new online trainer rides with FIT and CSV until sign-out", isOn:$online.uploadNewRides)
            .toggleStyle(.switch).controlSize(.small)
        Text("Files can include heart rate and GPS coordinates. Summaries include the course name.")
            .foregroundStyle(Paint.dim)
        if let status = online.uploadStatus { Text(status).foregroundStyle(Paint.gold) }
        Divider()
        Toggle("Include FIT and CSV when sending past rides", isOn:$withFiles)
        let local = game.library.history.filter { $0.riderID == rider.id }
        let saved = Set(data.rides.map(\.id))
        if local.isEmpty { Text("Finish a trainer ride to save it here.").foregroundStyle(Paint.dim) }
        ForEach(local) { ride in
            HStack {
                Text(ride.date.formatted(date:.abbreviated, time:.shortened)).foregroundStyle(Paint.dim)
                Text(ride.title).fontWeight(.bold).lineLimit(1)
                Spacer()
                Text(String(format:"%.2f km", ride.distance / 1000)).digits(14)
                Button(saved.contains(ride.id) ? "Saved" : withFiles ? "Send ride + files" : "Send summary") {
                    let files = withFiles
                    run(success:"Ride saved online.") { try await $0.saveRide(ride, withFiles:files) }
                }.buttonStyle(Press(small:true)).disabled(saved.contains(ride.id) || game.previewOnly)
            }.padding(10).tile()
        }
    }
}

struct WorkoutSyncControls: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    private var linked: Bool { game.library.workoutLink != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("My Workouts", systemImage: "bookmark.fill").font(.headline)
            Text(detail).font(.system(size: 13)).foregroundStyle(Paint.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if online.companion == nil {
                    Button("Open Online") { game.open(.online) }
                } else if !linked {
                    Button("Sync My Workouts") { game.setWorkoutSync(true) }
                        .buttonStyle(Press(accent: true, small: true))
                } else if game.workoutAccountMatches {
                    Button("Sync now") { game.syncWorkouts() }
                        .disabled(game.workoutSyncStatus == .syncing)
                }
                if linked {
                    Button("Turn off sync") { game.setWorkoutSync(false) }
                }
            }.buttonStyle(Press(small: true))
        }
    }

    private var detail: String {
        guard let client = online.companion, let identity = online.identity else {
            return linked ? "Sign back in to sync changes. Your bookmarks stay on this device." :
                "Sign in to sync saved library workouts across your devices."
        }
        let account = "\(identity.name) on \(client.server.url.host ?? "")"
        if !linked {
            return "Merge \(game.library.rider.name)’s bookmarks with \(account). Saves and removals will sync across devices."
        }
        guard game.workoutAccountMatches else {
            return "Sync paused. This rider is linked to a different Companion account or server."
        }
        switch game.workoutSyncStatus {
        case .idle: return "Sync is on for \(account)."
        case .syncing: return "Syncing with \(account)…"
        case .synced: return "Synced with \(account). Turning off sync keeps your bookmarks here and in Companion."
        case .failed(let reason): return "Saved on this device. \(reason)"
        }
    }
}

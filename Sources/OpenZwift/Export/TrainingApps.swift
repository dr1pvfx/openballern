import SwiftUI

struct TrainingAppsButton: View {
    let game: Game
    @State private var show = false

    var body: some View {
        Button { show = true } label: {
            Label("Connected apps", systemImage: "link")
        }.buttonStyle(Press(small: true))
            .help("Connect Strava and manage automatic uploads")
            .sheet(isPresented: $show) {
                VStack(spacing: 0) {
                    RideMenuControls(game: game)
                    TrainingApps(rider: game.library.rider, login: game.strava, online: game.online)
                        .id(game.library.active)
                }.background(Paint.panel)
            }
    }
}

struct TrainingApps: View {
    let rider: Rider
    let login: StravaLogin
    @ObservedObject var online: Multiplayer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var personal = false
    @State private var clientID = ""
    @State private var secret = ""
    @State private var linked = false
    @State private var write = false
    @State private var direct = false
    @State private var provider: ConnectedUpload.Provider?
    @State private var busy = false
    @State private var authorizing = false
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Connected apps").font(.system(size: 24, weight: .heavy, design: .rounded))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if authorizing {
                    Button("Cancel login") { login.cancel() }.buttonStyle(Press(small: true))
                } else {
                    IconButton(icon: "xmark", label: "Close", size: 33) { dismiss() }.disabled(busy || online.connecting)
                }
            }
            Picker("Connection", selection: $personal) {
                Text("openballern account").tag(false)
                Text("Personal Strava").tag(true)
            }.pickerStyle(.segmented).labelsHidden().disabled(busy || online.connecting)
            Group {
                if personal {
                    local
                } else if let client = online.connectedUpload {
                    hosted(client)
                } else if online.identity?.guest == true {
                    Text("Sign in to link Strava or choose Personal Strava for this device.")
                    Button("Leave guest session") { online.reset() }.buttonStyle(Press()).disabled(online.riding)
                } else {
                    Text("Sign in to connect Strava and manage automatic uploads. You can still ride solo.")
                    ServerOptions(online: online)
                    OnlineSignIn(online: online, membersOnly: true).frame(height: 350)
                }
            }.disabled(busy)
            if !issue.isEmpty {
                Text(issue).foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22).font(.system(size: 14)).frame(width: 520).background(Paint.panel)
        .foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        .interactiveDismissDisabled(busy || online.connecting)
        .task(id: online.identity?.id) { refresh() }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !personal && !busy { refresh() }
        }
        #else
        .onChange(of: phase) { _, value in
            if value == .active && !personal && !busy { refresh() }
        }
        #endif
        .onChange(of: personal) { _, _ in refresh() }
    }

    private func hosted(_ client: ConnectedUpload) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(client.identity.name + "  ·  " + (client.server.url.host ?? "")).foregroundStyle(Paint.dim)
                Spacer()
                Button("Refresh") { refresh() }.buttonStyle(Press(small: true))
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Strava").font(.title2.bold())
                    Spacer()
                    if let p = provider, p.connected {
                        Label("Athlete " + p.account, systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
                    }
                }
                if let p = provider, p.available {
                    if !p.connected {
                        Text("Use the same account in your browser. Select Connect beside Strava, approve access and return here.")
                        Link("Connect Strava ↗", destination: client.website).buttonStyle(Press(accent: true))
                    } else if p.importOnly == true {
                        Text("Ride import only. Disconnect and reconnect on the website to allow uploads.")
                    } else if let enabled = p.autoUpload {
                        autoToggle(enabled, hosted: true) { value in
                            run {
                                try await client.setAutoUpload(value, for: p)
                                guard online.identity?.token == client.identity.token else { return }
                                provider?.autoUpload = value
                            }
                        }
                    } else {
                        Text("This server needs an update to support automatic uploads.")
                    }
                } else if !busy && issue.isEmpty {
                    Text("This server needs Strava app credentials. You can also connect with your own Strava app on this device.")
                    Button("Use Personal Strava") { personal = true }.buttonStyle(Press(small: true))
                }
            }.padding(16).tile()
            Link("Manage connections and import rides ↗", destination: client.website)
        }
    }

    @ViewBuilder private var local: some View {
        Text("Strava  ·  " + rider.name).font(.headline)
        if linked {
            if write {
                autoToggle(direct, hosted: false) { value in
                    run {
                        try login.setAutoUpload(value, rider: rider.id)
                        direct = value
                    }
                }
            } else {
                Text("Your connection allows ride import. Allow uploads to use automatic sharing.")
                Button("Allow uploads") { authorize() }.buttonStyle(Press(accent: true))
            }
            Button("Forget this account") {
                run {
                    try login.forget(rider: rider.id)
                    linked = false
                    direct = false
                }
            }.buttonStyle(Press(small: true))
        } else {
            StravaCredentials(clientID: $clientID, secret: $secret, action: authorize)
        }
    }

    private func autoToggle(_ enabled: Bool, hosted: Bool, change: @escaping (Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Auto-upload to Strava", isOn: Binding(get: { enabled }, set: change))
                .toggleStyle(.switch).font(.headline).tint(Paint.orange)
            Text(hosted ? "Send new trainer rides after saving while signed in, including solo rides. Requests Only Me."
                 : "Send new trainer rides for this rider directly from this device. Your Strava privacy settings apply.")
            Text("Includes power, speed, cadence and recorded heart rate. No route map or past rides.")
                .foregroundStyle(Paint.dim)
            if direct || !hosted {
                Text("Personal auto-upload takes priority over the website setting on this device.").foregroundStyle(Paint.gold)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func authorize() {
        run {
            authorizing = true
            defer { authorizing = false; secret = "" }
            if linked {
                try await login.reconnect(rider: rider.id, adding: .write)
            } else {
                try await login.connect(rider: rider.id, clientID: clientID, secret: secret, access: [.read, .write])
            }
            linked = true
            write = true
            direct = false
        }
    }

    private func refresh() {
        provider = nil
        run {
            if personal {
                linked = login.connected(rider: rider.id)
                write = linked ? try login.access(rider: rider.id).contains(.write) : false
                direct = try login.autoUploadID(rider: rider.id) != nil
            } else if let client = online.connectedUpload {
                let list = try await client.fetch()
                guard client.identity.token == online.identity?.token else { return }
                provider = list.first { $0.id == "strava" }
                direct = try login.autoUploadID(rider: rider.id) != nil
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() }
            catch is CancellationError { issue = "Connection cancelled." }
            catch OnlineError.expired { online.reset(); issue = "Session expired. Sign in again." }
            catch { issue = error.localizedDescription }
        }
    }
}

struct StravaProgress: View {
    @ObservedObject var uploads: StravaAutoUpload
    let ride: RideSummary

    var body: some View {
        if let status = uploads.updates[ride.id] {
            HStack {
                if case .uploaded(let url?) = status {
                    Link("View activity on Strava ↗", destination: url)
                } else {
                    Text(status.message).foregroundStyle(status == .failed ? Paint.gold : Paint.mint)
                }
            }.font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

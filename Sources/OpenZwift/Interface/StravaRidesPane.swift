import SwiftUI

struct StravaRidesPane: View {
    let rider: UUID
    let login: StravaLogin
    let website: URL?
    let select: (RealTrack) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = ""
    @State private var secret = ""
    @State private var linked = false
    @State private var access = StravaAccess()
    @State private var includePrivate = false
    @State private var rides = [StravaRides.Ride]()
    @State private var nextPage: Int? = 1
    @State private var search = ""
    @State private var operation: Task<Void, Never>?
    @State private var issue = ""
    private let api = StravaRides()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Re-ride with Strava").font(.system(size: 23, weight: .heavy, design: .rounded))
                Spacer()
                if operation != nil { ProgressView().controlSize(.small) }
                IconButton(icon: "xmark", label: "Close", size: 33) { dismiss() }
            }
            Group {
                if access.contains(.read) {
                    browser
                } else {
                    if let website {
                        Link("Connect on the website ↗", destination: website)
                        Text("Save a ride on the website. Sign in with the same account under Online → Companion → Routes.")
                            .foregroundStyle(Paint.dim)
                    }
                    Text("ON THIS DEVICE").captionStyle()
                    Text("Read your Strava activities to find outdoor rides with GPS. Importing saves a route for all profiles on this device.")
                    Toggle("Include private activities and hidden map sections", isOn: $includePrivate)
                    if linked {
                        Button("Allow ride access") { connect() }.buttonStyle(Press(accent: true))
                    } else {
                        StravaCredentials(clientID: $clientID, secret: $secret, action: connect)
                    }
                }
                if linked {
                    HStack {
                        Button("Forget this account") {
                            run {
                                try login.forget(rider: rider)
                                linked = false
                                reset()
                            }
                        }.buttonStyle(Press(small: true))
                        Spacer()
                        if access.contains(.read), !access.contains(.readAll) {
                            Button("Private rides & hidden sections…") {
                                includePrivate = true
                                connect()
                            }.help("Also allows access to hidden map sections.").buttonStyle(Press(small: true))
                        }
                    }
                }
            }.disabled(operation != nil)
            if !issue.isEmpty {
                Text(issue).foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22).font(.system(size: 14)).frame(width: 550).background(Paint.panel)
        .foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        .onAppear {
            linked = login.connected(rider: rider)
            if linked {
                run {
                    access = try login.access(rider: rider)
                    if access.contains(.read) { try await fetch(1) }
                }
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private var browser: some View {
        let matches = rides.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.start_date_local.hasPrefix(search) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Import saves the route and elevation for all profiles on this device. Choose Use route after previewing the map.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Search loaded rides by name or date", text: $search).fieldStyle()
                Button("Refresh") { run { try await fetch(1) } }.buttonStyle(Press(small: true))
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    if matches.isEmpty && operation == nil {
                        Text(rides.isEmpty ? "No outdoor GPS rides found here (20 m to 500 km)." : "No matches in loaded rides.")
                            .foregroundStyle(Paint.dim).padding(.vertical, 16)
                    }
                    ForEach(matches) { ride in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ride.name).fontWeight(.semibold).lineLimit(1)
                                Text("\(ride.start_date_local.prefix(10))  ·  \(String(format: "%.1f km", ride.distance / 1000))")
                                    .foregroundStyle(Paint.dim)
                            }
                            Spacer()
                            Button("Import") {
                                run {
                                    let token = try await login.token(rider: rider, requiring: .read)
                                    let route = try await api.track(ride, token: token)
                                    try Task.checkCancellation()
                                    select(route)
                                    dismiss()
                                }
                            }.buttonStyle(Press(accent: true, small: true))
                        }.padding(12).tile()
                    }
                    if let nextPage, nextPage > 1 {
                        Button("Load older rides") { run { try await fetch(nextPage) } }.buttonStyle(Press(small: true))
                    }
                }
            }.frame(height: 252)
        }
    }

    private func reset() {
        rides = []
        nextPage = 1
        search = ""
        access = []
        includePrivate = false
    }

    private func connect() {
        run {
            let requested: StravaAccess = includePrivate ? .readAll : .read
            defer { secret = "" }
            if linked {
                try await login.reconnect(rider: rider, adding: requested)
            } else {
                try await login.connect(rider: rider, clientID: clientID, secret: secret, access: requested)
            }
            reset()
            linked = true
            access = try login.access(rider: rider)
            try await fetch(1)
        }
    }

    private func fetch(_ page: Int) async throws {
        let token = try await login.token(rider: rider, requiring: .read)
        let result = try await api.list(page: page, token: token)
        try Task.checkCancellation()
        if page == 1 { rides = [] }
        var seen = Set(rides.map(\.id))
        rides += result.rides.filter { seen.insert($0.id).inserted }
        nextPage = result.hasMore ? page + 1 : nil
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        issue = ""
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await action() }
            catch {
                guard !Task.isCancelled else { return }
                if error as? StravaRides.Failure == .access || error as? StravaLoginError == .rejected {
                    reset()
                }
                issue = error.localizedDescription
            }
        }
    }
}

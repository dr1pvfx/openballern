import SwiftUI

struct UploadReceipt: Codable {
    var upload: Int64
    var activity: Int64?
    // Older receipts always refer to a map-free trainer upload.
    var kind: RideExportKind? = nil

    static func url(_ id: UUID, directory: URL = Library.folder) -> URL {
        directory.appendingPathComponent(id.uuidString + ".strava.json")
    }
    static func load(_ id: UUID, directory: URL = Library.folder) -> Self? {
        guard let data = try? Data(contentsOf: url(id, directory: directory)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func save(_ id: UUID, directory: URL = Library.folder) throws {
        try JSONEncoder().encode(self).write(to: Self.url(id, directory: directory), options: .atomic)
    }
}

struct StravaCredentials: View {
    @Binding var clientID: String
    @Binding var secret: String
    var action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Link("Strava API settings ↗", destination: URL(string: "https://www.strava.com/settings/api")!)
            Text("Enter your personal Strava app credentials with localhost as the callback domain. This device stores them in Keychain for this rider. Connecting does not upload a ride.")
                .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Client ID", text: $clientID).fieldStyle().frame(width: 105)
                SecureField("Client secret", text: $secret).fieldStyle()
                Button("Connect to Strava", action: action)
                    .buttonStyle(Press(accent: true, small: true)).disabled(clientID.isEmpty || secret.isEmpty)
            }
        }.padding(16).tile()
    }
}

struct ManualStravaButton: View {
    let ride: RideSummary
    let kind: RideExportKind
    let report: (String) -> Void
    @Environment(\.openURL) private var openURL

    init(ride: RideSummary, kind: RideExportKind? = nil, report: @escaping (String) -> Void) {
        self.ride = ride
        self.kind = kind ?? ride.exportKind
        self.report = report
    }

    var body: some View {
        Button(action: save) {
            if kind == .realLife {
                Label("Save mapped FIT & open Strava ↗", systemImage: "map.fill")
            } else {
                Label("Save FIT & open Strava ↗", systemImage: "arrow.down.doc")
            }
        }
        .buttonStyle(Press(small: true))
        .contextMenu { copyDescription }
        .help(kind == .realLife
              ? "Save a Virtual Ride with the simulated route and elevation. Choose “Only You” on Strava."
              : "Save a Virtual Ride without a map and open Strava’s upload page.")
    }

    private var copyDescription: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            if !NSPasteboard.general.setString(StravaUpload.activityDescription, forType: .string) {
                report("Couldn’t copy the Strava description.")
            }
            #else
            UIPasteboard.general.string = StravaUpload.activityDescription
            #endif
        } label: {
            Label("Copy Strava description", systemImage: "doc.on.doc")
        }
    }

    func download(to folder: URL, files: ActivityFiles = .local) throws -> URL {
        try files.downloadFIT(ride, to: folder, kind: kind)
    }

    private func save() {
        do {
            #if os(macOS)
            let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let file = try download(to: downloads)
            NSWorkspace.shared.activateFileViewerSelecting([file])
            openUploadPage()
            #else
            let file = try download(to: FileManager.default.temporaryDirectory)
            try iPadFiles.saveTemporaryCopy(file, onSave: openUploadPage)
            #endif
        } catch { report("Couldn’t save the FIT file. " + error.localizedDescription) }
    }

    private func openUploadPage() {
        openURL(URL(string: "https://www.strava.com/upload/select")!) { opened in
            if !opened { report("FIT saved. Couldn’t open Strava. Choose Upload Activity → File on strava.com.") }
        }
    }
}

extension RideSummary {
    func stravaTitle(for kind: RideExportKind) -> String {
        // The default title must not disclose a hidden GPX or free-roam start.
        let prefix = kind == .virtual && routeID != nil ? AppIdentity.name : courseName
        return prefix + " · " + title
    }
}

struct StravaPane: View {
    let ride: RideSummary
    let login: StravaLogin
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = ""
    @State private var secret = ""
    @State private var connected = false
    @State private var needsUploadAccess = false
    @State private var busy = false
    @State private var waiting = false
    @State private var note = ""
    @State private var receipt: UploadReceipt?
    @State private var editedTitle: String?
    @State private var includeRoute = true
    private let api = StravaUpload()

    private var mapLabel: String {
        if ride.mappedCourse != nil { return "Include the simulated course map" }
        return ride.freeRoam == true ? "Include your steered path and elevation" : "Include the ridden GPX route and elevation"
    }

    private var title: String { editedTitle ?? ride.stravaTitle(for: kind) }

    private var kind: RideExportKind {
        if let receipt { return receipt.kind ?? .virtual }
        return includeRoute ? ride.exportKind : .virtual
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Share to Strava").font(.system(size: 24, weight: .heavy, design: .rounded))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if waiting {
                    Button("Cancel login") { login.cancel() }.buttonStyle(Press(small: true))
                } else {
                    IconButton(icon: "xmark", label: "Close", size: 33) { dismiss() }.disabled(busy)
                }
            }
            TextField("Activity name", text: Binding(get: { title }, set: { editedTitle = $0 }))
                .fieldStyle().disabled(receipt != nil || busy)
            Text("\(kind.label)  ·  \(durationText(ride.duration))  ·  \(String(format: "%.2f km", ride.distance / 1000))  ·  \(ride.average) W average")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Paint.mint)
            if ride.exportKind == .realLife && receipt == nil {
                Toggle(isOn:$includeRoute) {
                    Label(mapLabel, systemImage: "map.fill")
                        .font(.system(size:14,weight:.semibold))
                }
                .toggleStyle(.switch).disabled(busy)
                .onChange(of:includeRoute) { note = "" }
            }
            Text(kind == .realLife
                 ? "The map includes your simulated start and finish. Direct uploads request private visibility and identify the trainer effort. For manual uploads, choose “Only You” on Strava to keep these times off public leaderboards."
                 : "The FIT includes time, distance, speed, power, cadence and recorded heart rate without a route map. Your Strava privacy settings apply. Only upload this ride once.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Paint.dim)
            if let activity = receipt?.activity {
                Link("View activity on Strava", destination: URL(string: "https://www.strava.com/activities/\(activity)")!)
            } else if connected {
                HStack {
                    Button("Forget this account") {
                        do { try login.forget(rider: ride.riderID); connected = false; note = "Credentials removed from this device." }
                        catch { note = error.localizedDescription }
                    }.buttonStyle(Press(small: true))
                    Spacer()
                    if needsUploadAccess {
                        Button("Allow uploads") {
                            run {
                                waiting = true
                                defer { waiting = false }
                                try await login.reconnect(rider: ride.riderID, adding: .write)
                                needsUploadAccess = false
                            }
                        }.buttonStyle(Press(accent: true))
                    } else {
                        Button(receipt == nil ? "Upload to Strava" : "Check processing") {
                            run { try await submit() }
                        }.buttonStyle(Press(accent: true)).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.disabled(busy)
            } else {
                StravaCredentials(clientID: $clientID, secret: $secret) {
                    run {
                        waiting = true
                        defer { waiting = false; secret = "" }
                        try await login.connect(rider: ride.riderID, clientID: clientID, secret: secret)
                        connected = true
                        needsUploadAccess = false
                    }
                }.disabled(busy)
            }
            if !note.isEmpty { Text(note).lineLimit(4).foregroundStyle(Paint.mint) }
            Divider()
            HStack {
                Button("Export FIT file") { reveal() }.buttonStyle(Press(small: true))
                Spacer()
                ManualStravaButton(ride: ride, kind: kind) { note = $0 }
            }.disabled(busy)
        }.padding(24).font(.system(size: 14)).frame(width: 550).background(Paint.panel)
        .foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        .interactiveDismissDisabled(busy)
        .onAppear {
            receipt = UploadReceipt.load(ride.id)
            connected = login.connected(rider: ride.riderID)
            if connected, receipt?.activity == nil {
                needsUploadAccess = (try? login.access(rider: ride.riderID).contains(.write)) == false
            }
        }
    }

    private func reveal() {
        do {
            let url = try Library.exportFIT(ride,kind:kind)
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            #else
            iPadFiles.share(url)
            #endif
        } catch { note = error.localizedDescription }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        note = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() }
            catch is CancellationError { note = "Connection cancelled." }
            catch {
                note = error.localizedDescription
                if let failure = error as? StravaUpload.Failure, failure == .unauthorized { needsUploadAccess = true }
                if let failure = error as? StravaLoginError, failure == .rejected { needsUploadAccess = true }
                if error is URLError { note += " Check Strava before retrying." }
            }
        }
    }

    private func submit() async throws {
        let token = try await login.token(rider: ride.riderID)
        if receipt == nil {
            note = "Uploading FIT…"
            let data = try ActivityFiles.local.uploadData(ride, kind: kind)
            let status = try await api.upload(fit: data, name: String(title.prefix(200)),
                                              externalID: ride.id.uuidString + ".fit", accessToken: token, kind: kind)
            try accept(status)
            if status.activityID != nil || status.error != nil { return }
        }
        guard let id = receipt?.upload else { return }
        for _ in 0..<12 {
            note = "Strava is processing this activity…"
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let status = try await api.check(uploadID: id, accessToken: token)
            try accept(status)
            if status.activityID != nil || status.error != nil { return }
        }
        note = "Still processing. Check again later from History."
    }

    private func accept(_ status: StravaUpload.Status) throws {
        let entry = UploadReceipt(upload:status.uploadID, activity:status.activityID, kind:kind)
        receipt = entry
        try entry.save(ride.id)
        note = status.error ?? (status.activityID != nil ? "Activity uploaded." : status.status)
    }
}

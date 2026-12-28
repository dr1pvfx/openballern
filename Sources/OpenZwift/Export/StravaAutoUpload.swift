import Combine
import Foundation

/// Run only after a trainer ride is safely archived. Automatic sharing never
/// walks History, and never retries a POST after an ambiguous response.
@MainActor
final class StravaAutoUpload: ObservableObject {
    enum State: Equatable {
        case sending, processing, uploaded(URL?), failed, unavailable, noMap

        var message: String {
            switch self {
            case .sending: return "Uploading to Strava…"
            case .processing: return "Strava is processing this ride. Check status in Share."
            case .uploaded: return "Uploaded to Strava"
            case .noMap: return "Ride saved locally. No route map available for automatic Strava upload."
            case .unavailable: return "Ride saved locally. Couldn’t check Strava settings."
            case .failed: return "Ride saved locally. Check Strava before retrying in Share."
            }
        }
    }

    @Published private(set) var updates: [UUID: State] = [:]
    @Published private(set) var running: Set<UUID> = []
    private var sessionAtStart: String?
    private let files: ActivityFiles
    private let api: StravaUpload
    private let delay: Duration

    init(files: ActivityFiles = .local, api: StravaUpload = StravaUpload(), delay: Duration = .seconds(2)) {
        self.files = files
        self.api = api
        self.delay = delay
    }

    func begin(online: Multiplayer) {
        sessionAtStart = online.connectedUpload?.identity.token
    }

    func finish(_ ride: RideSummary, online: Multiplayer, login: StravaLogin) {
        let session = sessionAtStart
        sessionAtStart = nil
        let client = session != nil && session == online.identity?.token ? online.connectedUpload : nil
        Task {
            await send(ride, client: client, login: login) {
                online.identity?.token == session
            }
        }
    }

    func send(_ ride: RideSummary, client: ConnectedUpload?, login: StravaLogin,
              signedIn: () -> Bool) async {
        guard ride.input == RideInput.bluetooth.rawValue, updates[ride.id] == nil,
              running.insert(ride.id).inserted else { return }
        defer { running.remove(ride.id) }
        do {
            // Personal opt-in takes precedence. Never fall through to a
            // different athlete or account after a failed upload.
            if let consent = try login.autoUploadID(rider: ride.riderID) {
                guard ride.exportKind == .realLife else { updates[ride.id] = .noMap; return }
                updates[ride.id] = .sending
                try await personal(ride, login: login, consent: consent)
            } else if let client, signedIn() {
                let providers = try await client.fetch()
                guard signedIn(), let provider = providers.first(where: { $0.writableStrava && $0.autoUpload == true })
                    else { return }
                guard ride.exportKind == .realLife else { updates[ride.id] = .noMap; return }
                updates[ride.id] = .sending
                var receipt = try await client.submit(ride, provider: provider, name: "openballern · Virtual ride",
                                                      check: false, automatic: true)
                for _ in 0..<6 {
                    guard receipt.status == .processing else { break }
                    updates[ride.id] = .processing
                    try await Task.sleep(for: delay)
                    guard signedIn() else { return }
                    receipt = try await client.submit(ride, provider: provider, name: "", check: true)
                }
                if receipt.status != .processing {
                    updates[ride.id] = .uploaded(receipt.link(for: provider))
                }
            }
        } catch {
            updates[ride.id] = updates[ride.id] == nil ? .unavailable : .failed
        }
    }

    private func personal(_ ride: RideSummary, login: StravaLogin, consent: UUID) async throws {
        let rider = ride.riderID
        let token = try await login.token(rider: rider)
        guard try login.autoUploadID(rider: rider) == consent else { throw CancellationError() }
        var receipt: UploadReceipt
        if FileManager.default.fileExists(atPath: UploadReceipt.url(ride.id, directory: files.directory).path) {
            guard let saved = UploadReceipt.load(ride.id, directory: files.directory) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            receipt = saved
        } else {
            let kind = ride.exportKind
            let fit = try files.uploadData(ride, kind: kind)
            let status = try await api.upload(fit: fit, name: "openballern · Virtual ride",
                                              externalID: ride.id.uuidString + ".fit", accessToken: token, kind: kind)
            receipt = UploadReceipt(upload: status.uploadID, activity: status.activityID, kind: kind)
            try receipt.save(ride.id, directory: files.directory)
            if status.error != nil { throw StravaUpload.Failure.invalidResponse }
        }
        for _ in 0..<6 {
            guard receipt.activity == nil else { break }
            updates[ride.id] = .processing
            try await Task.sleep(for: delay)
            guard try login.autoUploadID(rider: rider) == consent else { return }
            let status = try await api.check(uploadID: receipt.upload, accessToken: token)
            if status.error != nil { throw StravaUpload.Failure.invalidResponse }
            if let activity = status.activityID {
                receipt.activity = activity
                try receipt.save(ride.id, directory: files.directory)
            }
        }
        if let id = receipt.activity {
            updates[ride.id] = .uploaded(URL(string: "https://www.strava.com/activities/\(id)"))
        }
    }
}

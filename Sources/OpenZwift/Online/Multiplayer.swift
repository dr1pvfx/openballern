import Combine
import Foundation

/// All membership is scoped to the current local rider. The socket exists
/// only while riding. A signed-in account always joins, including after restore.
@MainActor
final class Multiplayer: ObservableObject {
    let voice = VoiceChat()
    @Published private(set) var blocks = RiderBlocks()
    @Published var blockCandidate: BlockTarget?
    private var cheerRiderID: String?
    @Published var address = OnlineServer.suggested
    @Published var room = "" {
        didSet {
            if room.uppercased() != oldValue.uppercased() { suggestMapImprovements = false }
        }
    }
    @Published var banded = false
    @Published var guestOnline = false {
        didSet {
            if !guestOnline && identity?.guest == true { finish() }
        }
    }
    @Published var suggestMapImprovements = false
    var shareLocation: Bool { riding && mapWorld?.track != nil }
    @Published private(set) var locations: [RealLocation] = []
    @Published private(set) var courseLocations: [CourseLocation] = []
    @Published private(set) var identity: OnlineIdentity?
    @Published var rememberLogin = true
    @Published private(set) var restoring = false
    private let logins: LoginStore?
    private var profileID: UUID?
    var loginNotice: ((String) -> Void)?
    var didSignIn: (() -> Void)?
    var didSignOut: (() -> Void)?
    @Published private(set) var verificationEmail: String?
    @Published private(set) var codeResent = false
    @Published var uploadNewRides = false
    @Published private(set) var uploadStatus: String?
    private var rideUpload: Task<Void, Never>?
    @Published private(set) var connecting = false
    @Published private(set) var error: String?
    @Published private(set) var stats: OnlineStats?
    @Published private(set) var leaders: OnlineLeaders?
    @Published private(set) var refreshing = false
    @Published private(set) var riding = false
    @Published private(set) var state: OnlineState?
    @Published private(set) var pacerID: String?
    @Published private(set) var riders: [OnlineRider] = []
    @Published private(set) var cheerMessage: String?
    @Published private(set) var reconnecting = false
    @Published private(set) var social: OnlineSocial?
    @Published private(set) var socialBusy = false
    @Published private(set) var socialError: String?

    var signedIn: Bool { identity?.guest == false }
    var enabled: Bool { validRoom && (signedIn || (identity?.guest == true && guestOnline)) }
    var inScheduledRide: Bool {
        let code = riding ? mapRoom : room.uppercased()
        return code.utf8.count == 16 && code.hasPrefix("OZE") &&
            code.utf8.dropFirst(3).allSatisfy { (65...90).contains($0) || (50...55).contains($0) }
    }
    private var roaming = false
    private var friendAccess: Bool? {
        guard signedIn, !inScheduledRide else { return nil }
        guard roaming else { return true }
        // Never advertise a free-roam anchor as a fixed route to older servers.
        guard state?.roamJoin == true else { return nil }
        return state?.publicRide == true || (!mapRoom.isEmpty && state?.mapAvailable == true && !inactive)
    }
    var green: Bool { state?.green == true }
    private var allowsPacer = false
    var pacerOffer: OnlinePacer? {
        guard allowsPacer, !banded, !reconnecting, now - lastPacket < 2 else { return nil }
        return state?.pacer
    }
    var pace: Double {
        state?.groupPace(banded: banded, pacerID: allowsPacer ? pacerID : nil,
                         active: !inactive && !reconnecting, age: now - lastPacket) ?? 0
    }

    func togglePacer(_ id: String) {
        guard pacerOffer?.id == id else { return }
        pacerID = pacerID == id ? nil : id
    }

    var validRoom: Bool {
        room.utf8.count <= 16 && room.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
    var roomLabel: String { room.isEmpty ? "Public" : room.uppercased() }
    var status: String {
        if connecting { return "Joining…" }
        if reconnecting { return "Reconnecting…" }
        if identity != nil && !validRoom { return "Check room code" }
        guard enabled else { return "Offline" }
        return room.isEmpty ? "Online · Public" : "Room " + roomLabel
    }

    private var designSender = DesignSender()
    private let session: URLSession
    private var server: OnlineServer?
    private var generation = UUID()
    private var login: Task<AccessReply, Error>?
    private var verificationServer: OnlineServer?
    private var endpoint: URLRequest?
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var lastPacket = 0.0, lastSent = -Double.infinity, retryAt = 0.0, retryDelay = 1.0
    private var cheerUntil = 0.0, nextCheer = 0.0
    private var inactive = true, sending = false
    private var mapRoom = "", mapWorld: RideWorld?
    private var previousLobby: (room: String, banded: Bool)?
    private var lastMapPacket = 0.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(session: URLSession = .multiplayerSession(), logins: LoginStore? = nil) {
        self.session = session
        self.logins = logins
    }
    deinit { session.invalidateAndCancel() }

    func selectProfile(_ profile: UUID, defaults: UserDefaults?) {
        if let profileID, profileID != profile { reset(keepLogin: true) }
        profileID = profile
        voice.selectProfile(profile, defaults: defaults)
        blocks = RiderBlocks(profile: profile, defaults: defaults)
        blocks.connect(to: server)
    }

    func hasLogin(for rider: UUID) -> Bool { logins?.contains(rider) == true }
    var hasLogin: Bool { profileID.map(hasLogin(for:)) ?? false }

    func forgetLogin() {
        guard let profileID, let logins else { return }
        do { try logins.remove(profileID) }
        catch { loginNotice?("Automatic sign-in is off. Couldn’t remove the saved session from Keychain.") }
        objectWillChange.send()
    }

    /// Validate only the chosen profile's session with its issuing server.
    /// A valid session enables live rides. Companion uploads remain separate.
    func restoreLogin() async {
        guard let profileID, let logins, hasLogin, !connecting, identity == nil,
              verificationEmail == nil, !Task.isCancelled else { return }
        let current = generation
        connecting = true
        restoring = true
        error = nil
        defer {
            if generation == current {
                login = nil
                connecting = false
                restoring = false
            }
        }
        do {
            let saved = try await logins.read(profileID)
            guard current == generation, !Task.isCancelled else { return }
            guard let saved, let host = OnlineServer(saved.origin) else { throw OnlineError.expired }
            address = saved.origin
            let task = Task<AccessReply, Error> { [session] in
                .signedIn(try await saved.validate(on: host, session: session))
            }
            login = task
            let result = try await task.value
            guard current == generation, !Task.isCancelled, case .signedIn(let account) = result else { return }
            connect(account, to: host)
        } catch {
            guard current == generation, !Task.isCancelled else { return }
            if case OnlineError.expired = error { forgetLogin() }
            self.error = Self.reason(error)
        }
    }

    private func connect(_ account: OnlineIdentity, to host: OnlineServer) {
        verificationEmail = nil
        verificationServer = nil
        server = host
        blocks.connect(to: host)
        identity = account
        guestOnline = account.guest
        if !account.guest { didSignIn?() }
    }

    func requestBlock(_ id: String) {
        guard riding, id != identity?.id, blocks.allows(id),
              let name = riders.first(where: { $0.id == id })?.name ??
                locations.first(where: { $0.id == id })?.name ??
                courseLocations.first(where: { $0.id == id })?.name else { return }
        voice.release()
        blockCandidate = BlockTarget(id: id, name: name, session: generation)
    }

    @discardableResult
    func block(_ target: BlockTarget) -> Bool {
        guard riding, server != nil, target.session == generation, target.id != identity?.id else { return false }
        blockCandidate = nil
        blocks.block(target)
        if pacerID == target.id { pacerID = nil }
        voice.exclude(target.id)
        riders.removeAll { $0.id == target.id }
        locations.removeAll { $0.id == target.id }
        courseLocations.removeAll { $0.id == target.id }
        if var current = state {
            blocks.filter(&current)
            state = current
        }
        if !blocks.allows(cheerRiderID) { cheerMessage = nil }
        return true
    }

    func unblock(_ id: String) {
        guard blocks.names[id] != nil else { return }
        // Unblocking expands the audience. Never grant an already-held mic
        // to that rider. Rejoin with a fresh ticket and fresh track receivers.
        voice.stop()
        blocks.unblock(id)
    }

    // Pin both the website and authenticated requests to the server that
    // issued this session, even if the editable lobby address changes.
    var connectedUpload: ConnectedUpload? {
        guard let server, let identity, !identity.guest else { return nil }
        return ConnectedUpload(server: server, session: session, identity: identity)
    }

    var hardwareSupportUpload: HardwareSupportUpload? {
        guard let destination = server ?? OnlineServer(address) else { return nil }
        return HardwareSupportUpload(server: destination, session: session, token: identity?.token)
    }

    var mapServer: OnlineServer { server ?? .defaultMaps }

    var mapSubmission: MapSubmission? {
        guard let server, let identity, !identity.guest else { return nil }
        return MapSubmission(server: server, session: session, identity: identity)
    }

    var companion: CompanionClient? {
        guard let server, let identity, !identity.guest else { return nil }
        return CompanionClient(server:server, session:session, token:identity.token)
    }

    /// Only a trainer ride started online with this account is eligible.
    /// Upload is off by default and consent expires with the login.
    func uploadFinishedRide(_ ride: RideSummary) {
        guard uploadNewRides, let client = companion, ride.input == RideInput.bluetooth.rawValue else { return }
        let current = generation
        uploadStatus = "Uploading your latest ride…"
        rideUpload = Task { [weak self] in
            do {
                try await client.saveRide(ride, withFiles:true)
                guard self?.generation == current else { return }
                self?.uploadStatus = "Latest ride saved to your website."
            } catch {
                guard self?.generation == current else { return }
                self?.uploadStatus = "Upload failed. Your ride is on this device. Retry below."
            }
        }
    }

    func join(_ mode: OnlineAccess, email: String = "", username: String = "", password: String = "", name: String = "") async {
        guard identity == nil, !connecting, verificationEmail == nil else { return }
        guard let host = OnlineServer(address) else {
            error = "Use HTTPS for public servers. HTTP is limited to loopback and Tailscale addresses."
            return
        }
        await authenticate(host) {
            try mode.request(to: host, email: email, username: username, password: password, name: name)
        }
    }

    func cancelVerification() {
        guard !connecting else { return }
        verificationEmail = nil
        verificationServer = nil
        codeResent = false
        error = nil
    }

    func verify(_ input: String, password: String) async {
        guard let host = verificationServer, let email = verificationEmail, !connecting else { return }
        let code = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else {
            error = "Enter the six-digit code from your email."
            return
        }
        guard (8...128).contains(password.utf8.count) else {
            error = "Enter the password you chose for this account."
            return
        }
        await authenticate(host) {
            try host.accountRequest("verify", ["email":email, "code":code, "password":password])
        }
    }

    func resendCode() async {
        guard let host = verificationServer, let email = verificationEmail, !connecting else { return }
        await authenticate(host) { try host.accountRequest("resend", ["email":email]) }
    }

    private func authenticate(_ host: OnlineServer, makeRequest: () throws -> URLRequest) async {
        let current = generation
        error = nil
        codeResent = false
        connecting = true
        defer {
            if current == generation {
                connecting = false
                login = nil
            }
        }
        do {
            let request = try makeRequest()
            let task = Task<AccessReply, Error> { [session] in
                try await session.onlineResponse(to: request)
            }
            login = task
            let result = try await task.value
            guard current == generation else { return }
            switch result {
            case .signedIn(let account):
                guard account.valid else { throw OnlineError.badResponse }
                if !account.guest, let profileID, let logins {
                    if rememberLogin {
                        do { try logins.save(SavedLogin(server: host, account: account), for: profileID) }
                        catch { loginNotice?("Signed in for now. Couldn’t save this login in Keychain.") }
                    } else if hasLogin {
                        forgetLogin()
                    }
                }
                connect(account, to: host)
            case .verification(let email):
                verificationEmail = email
                verificationServer = host
            case .sent:
                guard verificationEmail != nil else { throw OnlineError.badResponse }
                codeResent = true
            }
        } catch {
            if current == generation { self.error = Self.reason(error) }
        }
    }

    func refresh(world: RideWorld) async {
        guard let server, let identity, !refreshing else { return }
        let current = generation
        refreshing = true
        error = nil
        defer { if current == generation { refreshing = false } }
        // GPX rides have no sprint board. Keep the track ID out of lobby queries.
        let query = world.track == nil ? [URLQueryItem(name: "world", value: world.rawValue)] : []
        do {
            let request = server.request("/v1/leaders", token: identity.token, query: query)
            let results: OnlineLeaders = try await session.onlineResponse(to: request)
            guard current == generation, !Task.isCancelled else { return }
            leaders = results
            if !identity.guest {
                let profile = server.request("/v1/me", token: identity.token, query: query)
                let totals: OnlineStats = try await session.onlineResponse(to: profile)
                if current == generation && !Task.isCancelled { stats = totals }
            }
        } catch {
            guard current == generation, !Task.isCancelled else { return }
            if case OnlineError.expired = error { reset() }
            self.error = Self.reason(error)
        }
    }

    private static func reason(_ error: Error) -> String {
        if let message = error as? OnlineError { return message.localizedDescription }
        return "Can’t reach the server. Check the address and your connection."
    }

    func start(ride: Ride) {
        guard !riding else { return }
        guard enabled, let server, let identity else { return }
        roaming = ride.roam != nil
        mapRoom = room.uppercased()
        mapWorld = ride.world
        endpoint = server.rideRequest(ride, token: identity.token, room: room, banded: banded)
        riding = true
        retryDelay = 1
        connect()
    }

    private func connect() {
        guard let endpoint else { return }
        // Roaming only becomes joinable with a current position and heading.
        // The server checks invitation membership separately for group rides.
        let channel = session.webSocketTask(with: endpoint.allowingFriendJoin(signedIn && !roaming))
        // A shared map snapshot can contain the server's full rider limit.
        channel.maximumMessageSize = 4 * 1024 * 1024
        socket = channel
        lastPacket = now
        lastSent = -.infinity
        channel.resume()
        receiver = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await channel.receive()
                    guard let self, channel === self.socket else { return }
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: continue
                    }
                    self.receive(try OnlineEvent.decode(data))
                }
            } catch {
                self?.lost(channel)
            }
        }
    }

    private func receive(_ event: OnlineEvent) {
        switch event {
        case .voice(let ticket):
            guard !inactive, state?.voiceAvailable == true, now - lastPacket < 3 else { return }
            voice.accept(ticket)
        case .cheer(let name, let id):
            guard blocks.allows(id) else { return }
            cheerRiderID = id
            cheerMessage = name + " cheered you!"
            cheerUntil = now + 3
        case .map(let snapshot):
            guard riding, enabled, state?.liveMap == true, let world = mapWorld else { return }
            lastMapPacket = now
            if world.track == nil {
                var seen = Set<String>()
                let visible = (snapshot.course ?? []).filter {
                    $0.id != identity?.id && (1...128).contains($0.id.utf8.count) &&
                    (1...30).contains($0.name.count) && (0..<world.length).contains($0.distance) &&
                    blocks.allows($0.id) && seen.insert($0.id).inserted
                }
                if courseLocations != visible { courseLocations = visible }
            } else {
                updateLocations(shareLocation ? snapshot.locations ?? [] : [])
            }
        case .state(var value):
            blocks.filter(&value)
            if let pacerID, value.pacer?.id != pacerID || now - lastPacket >= 2 {
                self.pacerID = nil
            }
            lastPacket = now
            retryDelay = 1
            if reconnecting { reconnecting = false }
            var ids = Set<String>()
            let previous = riders
            riders = (value.riders ?? []).prefix(12).compactMap { peer in
                guard peer.valid, peer.id != identity?.id, ids.insert(peer.id).inserted else { return nil }
                var next = peer
                next.resolveDesign(previous:previous.first { $0.id == peer.id }?.sharedKit)
                return next
            }
            if value.liveMap != true {
                lastMapPacket = now
                let markers = shareLocation && enabled && !inactive && mapWorld?.track != nil && value.mapAvailable == true
                    ? value.locations ?? [] : []
                updateLocations(markers)
            }
            value.locations = nil
            state = value
        }
    }

    private func updateLocations(_ markers: [RealLocation]) {
        var seen = Set<String>()
        let visible = markers.filter {
            $0.valid && $0.id != identity?.id && blocks.allows($0.id) && seen.insert($0.id).inserted
        }
        if locations != visible { locations = visible }
    }

    private func lost(_ channel: URLSessionWebSocketTask) {
        guard socket === channel else { return }
        let status = (channel.response as? HTTPURLResponse)?.statusCode
        if status == 401 {
            reset()
            error = OnlineError.expired.localizedDescription
            return
        }
        if status == 403 || status == 404 {
            // A cancelled or revoked invitation must not trigger an
            // endless reconnect or silently move the rider to a public room.
            close(finished: false)
            finish()
            socialError = "This room is no longer available. Your ride is continuing offline."
            error = socialError
            return
        }
        close(finished: false)
        retryAt = now + retryDelay
        retryDelay = min(retryDelay * 2, 20)
        reconnecting = true
    }

    func tick(ride: Ride, paused: Bool, voiceAllowed: Bool = true) {
        guard riding, enabled else { return }
        let time = now
        if cheerMessage != nil && time >= cheerUntil { cheerMessage = nil }
        guard let channel = socket else {
            if time >= retryAt { connect() }
            return
        }
        if time - lastPacket > 7 { lost(channel); return }
        let changed = inactive != paused
        inactive = paused
        allowsPacer = !paused && !ride.mode.isTest && !roaming && ride.world.track == nil && mapRoom.isEmpty
        if let pacerID, pacerOffer?.id != pacerID { self.pacerID = nil }
        let canChat = !paused && voiceAllowed && !roaming && voice.preferences.enabled &&
            state?.voiceAvailable == true && time - lastPacket < 3
        if !canChat { voice.stop() }
        if time - lastMapPacket >= 3 || (paused && state?.liveMap != true) {
            clearMap()
        }
        guard !sending, changed || time - lastSent >= 0.25 else { return }
        lastSent = time
        sending = true
        var tick = OnlineTick(ride:ride,paused:paused)
        tick.pacerID = pacerID
        if canChat { voice.prepare(&tick, ride: ride, riders: riders, now: time) }
        tick.friends = friendAccess
        if state?.designs == true { tick.design = designSender.update(ride.rider) }
        let liveMap = state?.liveMap == true
        if liveMap {
            tick.liveMap = true
            // Negotiate on each connection. Legacy servers reject unknown tick fields.
            if signedIn, !inScheduledRide, state?.publicRide == true { tick.publicRide = true }
        }
        if shareLocation, liveMap || (!paused && state?.mapAvailable == true),
           let track = ride.world.track, track.id == mapWorld?.track?.id, let point = ride.location,
           (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) {
            tick.latitude = point.latitude
            tick.longitude = point.longitude
            if suggestMapImprovements, state?.mapDemand == true, liveMap, !paused, ride.source != .demo,
               mapRoom.isEmpty, identity?.guest == false {
                tick.mapDemand = true
            }
            if tick.friends == true, let pose = ride.roam?.pose {
                let degrees = pose.bearing * 180 / .pi
                tick.roamBearing = (degrees + 360).truncatingRemainder(dividingBy: 360)
            } else if tick.publicRide == true, !roaming {
                // A friend without this GPX can start in free roam at this fix.
                let forward = track.sample(Float(ride.routeDistance)).forward
                let degrees = atan2(Double(forward.x), -Double(forward.z)) * 180 / .pi
                if degrees.isFinite { tick.routeBearing = (degrees + 360).truncatingRemainder(dividingBy: 360) }
            }
        }
        if roaming && tick.roamBearing == nil && tick.friends == true { tick.friends = false }
        send(tick, on: channel, tick: true, contributes: tick.mapDemand == true,
             containsLocation: tick.latitude != nil, sharesRide: tick.friends == true)
    }

    func cheer(_ peer: OnlineRider) {
        guard let channel = socket, now >= nextCheer, riders.contains(where: { $0.id == peer.id }) else { return }
        send(["type": "cheer", "id": peer.id], on: channel)
        nextCheer = now + 3
        cheerRiderID = peer.id
        cheerMessage = "Cheered " + peer.name
        cheerUntil = nextCheer
    }

    private func send<T: Encodable>(_ value: T, on channel: URLSessionWebSocketTask, tick: Bool = false,
                                    contributes: Bool = false, containsLocation: Bool = false, sharesRide: Bool = false) {
        guard let data = try? JSONEncoder().encode(value) else {
            if tick { sending = false }
            return
        }
        Task { [weak self] in
            guard self?.socket === channel else { return }
            if (contributes && self?.suggestMapImprovements != true) ||
                (tick && self?.enabled != true) || (containsLocation && self?.shareLocation != true) || (sharesRide && self?.friendAccess != true) {
                self?.sending = false
                return
            }
            do {
                try await channel.send(.string(String(decoding: data, as: UTF8.self)))
                if tick, self?.socket === channel { self?.sending = false }
            } catch { self?.lost(channel) }
        }
    }

    func finish() {
        if riding {
            riding = false
            reconnecting = false
            endpoint = nil
            cheerMessage = nil
            nextCheer = 0
            close(finished: true)
        }
        mapRoom = ""
        roaming = false
        mapWorld = nil
        suggestMapImprovements = false
        if let previous = previousLobby {
            previousLobby = nil
            room = previous.room
            banded = previous.banded
        }
    }

    private func close(finished: Bool) {
        blockCandidate = nil
        pacerID = nil
        allowsPacer = false
        voice.stop()
        let channel = socket
        let reader = receiver
        socket = nil
        receiver = nil
        state = nil
        clearMap()
        designSender = DesignSender()
        riders = []
        inactive = true
        sending = false
        guard let channel else { return }
        if finished {
            // Cancelling a pending receive can close the socket. Queue the
            // final message first, with a bounded wait if the network is down.
            closing = Task {
                let timeout = Task {
                    try await Task.sleep(for: .seconds(2))
                    channel.cancel(with: .goingAway, reason: nil)
                }
                try? await channel.send(.string(#"{"type":"finish"}"#))
                timeout.cancel()
                channel.cancel(with: .normalClosure, reason: nil)
                reader?.cancel()
            }
        } else {
            channel.cancel(with: .goingAway, reason: nil)
            reader?.cancel()
        }
    }

    private func clearMap() {
        if !locations.isEmpty { locations = [] }
        if !courseLocations.isEmpty { courseLocations = [] }
        lastMapPacket = 0
    }

    func reset(keepLogin: Bool = false) {
        let retainSession = keepLogin && hasLogin && identity?.guest == false
        if !keepLogin, identity?.guest == false, hasLogin { forgetLogin() }
        generation = UUID()
        login?.cancel()
        login = nil
        restoring = false
        rememberLogin = true
        rideUpload?.cancel()
        rideUpload = nil
        uploadNewRides = false
        uploadStatus = nil
        finish()
        if !retainSession, let server, let identity {
            var request = server.request("/v1/logout", token: identity.token)
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            Task { [closing] in
                await closing?.value
                _ = try? await session.data(for: request)
                // A profile switch may release the last outside reference.
                // Keep the session owner alive through the logout request.
                withExtendedLifetime(self) {}
            }
        }
        closing = nil
        server = nil
        blocks.connect(to: nil)
        identity = nil
        didSignOut?()
        address = OnlineServer.suggested
        guestOnline = false
        room = ""
        banded = false
        stats = nil
        leaders = nil
        social = nil
        socialBusy = false
        socialError = nil
        connecting = false
        cancelVerification()
        refreshing = false
        error = nil
    }
}

extension Multiplayer {
    /// Each operation is scoped to the signed-in profile. A late reply from
    /// a previous account cannot change the roster, room or error message.
    private func socialRequest<T>(_ operation: (SocialClient) async throws -> T) async -> T? {
        guard !socialBusy, !Task.isCancelled else { return nil }
        guard let server, let identity, !identity.guest else {
            socialError = "Sign in to ride with friends."
            return nil
        }
        let current = generation
        socialBusy = true
        defer { if current == generation { socialBusy = false } }
        do {
            let client = SocialClient(server: server, session: session, token: identity.token)
            let result = try await operation(client)
            guard current == generation, !Task.isCancelled else { return nil }
            socialError = nil
            return result
        } catch {
            guard current == generation, !Task.isCancelled else { return nil }
            if case OnlineError.expired = error {
                reset()
                self.error = Self.reason(error)
            } else {
                socialError = Self.reason(error)
            }
            return nil
        }
    }

    func refreshSocial() async {
        if let value = await socialRequest({ try await $0.fetch() }) {
            if value != social { social = value }
        }
    }

    private func changeSocial(_ operation: (SocialClient) async throws -> Void) async -> Bool {
        guard await socialRequest({ client in
            try await operation(client)
            return true
        }) == true else { return false }
        // An acknowledged change succeeded even if a subsequent refresh
        // fails. In particular, never retry creating a ride implicitly.
        await refreshSocial()
        return true
    }

    @discardableResult
    func requestFriend(_ username: String) async -> Bool {
        await changeSocial { try await $0.friendship("request", user: username) }
    }

    @discardableResult
    func acceptFriend(_ username: String) async -> Bool {
        await changeSocial { try await $0.friendship("accept", user: username) }
    }

    @discardableResult
    func declineFriend(_ username: String) async -> Bool {
        await changeSocial { try await $0.friendship("decline", user: username) }
    }

    @discardableResult
    func removeFriend(_ username: String) async -> Bool {
        await changeSocial { try await $0.friendship("remove", user: username) }
    }

    @discardableResult
    func scheduleRide(title: String, world: RideWorld, routeName: String = "", startsAt: Date,
                      band: Bool, invitees: [String]) async -> Bool {
        await changeSocial {
            try await $0.schedule(title: title, world: world, routeName: routeName, startsAt: startsAt,
                                  band: band, invitees: invitees)
        }
    }

    @discardableResult
    func rsvp(_ ride: ScheduledRide, going: Bool) async -> Bool {
        await changeSocial { try await $0.respond(ride, going: going) }
    }

    @discardableResult
    func cancelRide(_ ride: ScheduledRide) async -> Bool {
        await changeSocial { try await $0.cancel(ride) }
    }

    func joinFriend(_ username: String, tracks: [RealTrack]? = nil, routeFallback: Bool = false) async -> RideJoin? {
        await resolveJoin(user: username, ride: nil, tracks: tracks, routeFallback: routeFallback)
    }

    func joinScheduled(_ ride: ScheduledRide, tracks: [RealTrack]? = nil) async -> RideJoin? {
        await resolveJoin(user: nil, ride: ride, tracks: tracks)
    }

    private func resolveJoin(user: String?, ride: ScheduledRide?, tracks: [RealTrack]?,
                             routeFallback: Bool = false) async -> RideJoin? {
        guard !riding else {
            socialError = "Finish your current ride before joining another."
            return nil
        }
        var result = await socialRequest {
            try await $0.destination(user: user, ride: ride, tracks: tracks, routeFallback: routeFallback)
        }
        guard !riding else { return nil }
        result?.generation = generation
        return result
    }

    // A roaming join waits in Setup for the map to load and the rider
    // to confirm their input. Leaving that course restores the old lobby.
    func discardPendingJoin() {
        if !riding && previousLobby != nil { finish() }
    }

    /// Apply a join only when the game is ready to start. A private room
    /// granted for one ride is cleared on finish.
    @discardableResult
    func apply(_ join: RideJoin) -> Bool {
        guard !riding, identity?.guest == false, join.generation == generation else { return false }
        if previousLobby == nil { previousLobby = (room, banded) }
        suggestMapImprovements = false
        room = join.room
        banded = join.band
        return true
    }
}

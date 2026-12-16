import SwiftUI
import UniformTypeIdentifiers

/// Keep invitations discoverable while the signed-in rider is in Setup.
/// This view is absent during a ride, on the Friends page and in the HUD.
struct FriendsBadge: View {
    @ObservedObject var online: Multiplayer
    @State private var clubInvitations = false
    private var account: String? {
        guard online.participate, let user = online.identity, !user.guest else { return nil }
        return user.id
    }

    var body: some View {
        ZStack {
            if account != nil {
                let data = online.social
                if clubInvitations || data?.friends.contains(where: { $0.status == "incoming" }) == true ||
                    data?.rides.contains(where: { $0.rsvp == "pending" }) == true {
                    Circle().fill(Paint.gold).help("Pending requests or invitations")
                } else if online.socialError == nil, let data, (data.friends.contains(where: \.ridingNow) ||
                            data.rides.contains(where: { $0.canJoin && $0.rsvp != "declined" })) {
                    Circle().fill(Paint.mint).help("A ride is available")
                }
            }
        }.frame(width: 7, height: 7)
            .task(id: account) {
                clubInvitations = false
                guard account != nil else { return }
                while !Task.isCancelled {
                    await online.refreshSocial()
                    if let clubs = try? await online.clubRequest({ try await $0.clubs() }), !Task.isCancelled {
                        clubInvitations = !clubs.invitations.isEmpty
                    }
                    try? await Task.sleep(for: .seconds(45))
                }
            }
    }
}

enum SocialPage: Equatable {
    case overview, plan(String?), friend(String), event(String)
}

struct FriendsPane: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @State private var page = SocialPage.overview
    @State private var tracks = [RealTrack]()
    @State private var now = Date()
    @State private var showClubs = false
    @State private var hasClubInvites = false

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                section("Friends & rides", icon: "person.2", clubs: false)
                section("Clubs", icon: "flag.2.crossed", clubs: true)
                Spacer(minLength: 0)
            }
            if online.identity?.guest != false {
                signIn
            } else if showClubs {
                ClubsPane(online: online).id(online.identity?.id)
            } else {
                VStack(spacing: 8) {
                    if let data = online.social {
                        content(data)
                    } else if online.socialBusy {
                        ProgressView().frame(maxHeight: .infinity)
                    } else {
                        VStack(spacing: 14) {
                            Text("Friends unavailable").font(.headline)
                            Button("Try again") { Task { await online.refreshSocial() } }
                                .buttonStyle(Press(small: true))
                        }.frame(maxHeight: .infinity)
                    }
                    if let message = online.socialError {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Paint.gold).lineLimit(2).font(.system(size: 12, weight: .semibold))
                    }
                }
                .task(id: online.identity?.id) {
                    while online.socialBusy && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    while !Task.isCancelled {
                        now = Date()
                        await online.refreshSocial()
                        try? await Task.sleep(for: .seconds(5))
                    }
                }
                .task {
                    let preview = game.previewOnly
                    let saved = await Task.detached { () -> [RealTrack] in
                        (preview ? [] : RealTrack.saved()) + RealTrack.premade()
                    }.value
                    guard !Task.isCancelled else { return }
                    for t in [game.world.track].compactMap({ $0 }) + saved where !t.isRoaming && !tracks.contains(t) {
                        tracks.append(t)
                    }
                }
            }
        }.frame(width: 780, height: 365)
            .font(.system(size: 14, weight: .medium))
            .onChange(of: online.identity?.id) { _, _ in page = .overview }
            .task(id: showClubs ? nil : online.identity?.id) {
                hasClubInvites = false
                guard !showClubs, online.identity?.guest == false else { return }
                while !Task.isCancelled {
                    if let clubs = try? await online.clubRequest({ try await $0.clubs() }), !Task.isCancelled {
                        hasClubInvites = !clubs.invitations.isEmpty
                    }
                    try? await Task.sleep(for: .seconds(45))
                }
            }
    }

    private func section(_ title: String, icon: String, clubs: Bool) -> some View {
        Button { showClubs = clubs } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .bold)).padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(showClubs == clubs ? Color.white : Paint.dim).tile(showClubs == clubs)
                .overlay(alignment: .topTrailing) {
                    if clubs && hasClubInvites {
                        Circle().fill(Paint.gold).frame(width: 6, height: 6).padding(5)
                    }
                }
        }.buttonStyle(.plain)
            .accessibilityHint(clubs && hasClubInvites ? "Pending club invitations" : "")
    }

    @ViewBuilder private func content(_ data: OnlineSocial) -> some View {
        switch page {
        case .overview:
            HStack(spacing: 18) {
                FriendsList(game: game, online: online, data: data, tracks: tracks, page: $page)
                    .frame(width: 374)
                RideCalendar(rides: data.rides, tracks: tracks, now: now, page: $page)
            }
        case .plan(let username):
            RidePlanner(online: online, friends: data.friends.filter { $0.status == "friend" },
                        initial: game.ride.roam == nil ? game.world : .azure, username: username, tracks: $tracks,
                        preview: game.previewOnly, page: $page)
        case .friend(let username):
            if let friend = data.friends.first(where: { $0.username == username && $0.status == "friend" }) {
                SocialRideDetail(game: game, online: online, target: .friend(friend), tracks: $tracks, page: $page)
            } else { unavailable }
        case .event(let id):
            if let event = data.rides.first(where: { $0.id == id }) {
                SocialRideDetail(game: game, online: online, target: .event(event), tracks: $tracks, page: $page)
            } else { unavailable }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 15) {
            Text("This friend or invitation is no longer available.")
            Button("Back to friends") { page = .overview }.buttonStyle(Press())
        }.frame(maxHeight: .infinity)
    }

    private var signIn: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 15) {
                Image(systemName: showClubs ? "flag.2.crossed.fill" : "person.2.wave.2.fill")
                    .font(.system(size: 37)).foregroundStyle(Paint.mint)
                Text(showClubs ? "Ride as a club" : "Ride with friends")
                    .font(.system(size: 25, weight: .heavy, design: .rounded))
                Text(showClubs ? "Create a club, invite riders or sign in to accept a club invitation."
                     : "Add friends by username. Join them on the road or invite them to a private ride in any world or on a GPX route.")
                    .foregroundStyle(Paint.dim).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Text("Sign in on the same server to find each other. Open Multiplayer → Companion to use your website setup.")
                    .foregroundStyle(Paint.dim).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if online.identity == nil { ServerOptions(online: online) }
                    Spacer()
                    Button("Multiplayer") { game.panel = .online }.buttonStyle(Press(small: true))
                }
            }.frame(width: 354)
            if let account = online.identity, account.guest {
                VStack(spacing: 14) {
                    Text("Riding as a guest").font(.title2.bold())
                    Text("Leave this guest session to sign in or create an account.").foregroundStyle(Paint.dim)
                        .multilineTextAlignment(.center)
                    Button("Leave guest session") { online.reset() }.buttonStyle(Press(accent: true))
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                OnlineSignIn(online: online, membersOnly: true)
            }
        }
    }
}

struct SocialRoute {
    static func find(_ id: String, tracks: [RealTrack]) -> RideWorld? {
        try? RideJoin.resolve(id, tracks: tracks)
    }

    static func name(_ id: String, tracks: [RealTrack], label: String = "") -> String {
        if let route = find(id, tracks: tracks) { return route.name }
        return label.isEmpty ? "Real Life · GPX" : label
    }

    static func matching(_ track: RealTrack, id: String?) throws -> RealTrack {
        if let id, id == "gpx-" + track.reverseID { return try track.reversed() }
        if let id, !track.isLoop, !track.isRoaming {
            let trip = track.rideRoute()
            if id == "gpx-" + trip.id { return trip }
            if id == "gpx-" + trip.reverseID { return try trip.reversed() }
        }
        guard id == nil || id == "gpx-" + track.id else {
            throw OnlineError.message("Different route. Ask for the original GPX and try again.")
        }
        return track
    }
}

/// A GPX is resolved on this device. Only save the imported file after verifying
/// its directional fingerprint against the invitation.
struct ImportSocialRoute: View {
    var expectedID: String?
    let preview: Bool
    var onImport: (RealTrack) -> Void
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Button {
            #if os(macOS)
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "gpx") ?? .xml]
            panel.prompt = "Import GPX"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            importRoute(url)
            #else
            iPadFiles.pick([UTType(filenameExtension: "gpx") ?? .xml]) { importRoute($0[0]) }
            #endif
        } label: {
            Label(busy ? "Loading…" : "Import GPX", systemImage: "square.and.arrow.down")
        }.buttonStyle(Press(small: true)).disabled(busy)
            .alert("Can’t use this route", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
    }

    private func importRoute(_ url: URL) {
        busy = true
        let expected = expectedID, persist = !preview
        Task {
            defer { busy = false }
            do {
                let track = try await Task.detached(priority: .userInitiated) {
                    let decoded = try await RealResources.read(url, online: false)
                    let route = try SocialRoute.matching(decoded, id: expected)
                    if persist { try route.save() }
                    return route
                }.value
                onImport(track)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct FriendsList: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    let data: OnlineSocial
    let tracks: [RealTrack]
    @Binding var page: SocialPage
    @State private var handle = ""
    @State private var removing: String?
    @StateObject private var join = FriendJoin()

    private var username: String {
        let text = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("@") ? String(text.dropFirst()) : text
    }
    private var canShare: Bool {
        online.enabled && !online.inScheduledRide &&
        (game.world.track?.isRoaming != true || (!online.room.isEmpty &&
            (!online.riding || online.state?.roamJoin == true)))
    }

    private var sharingNote: String {
        if online.inScheduledRide {
            return online.allowFriendsToJoin ? "Only invited friends can see you riding and join via Group rides."
                : "Invite-only ride. Friends can join via their invitations."
        }
        if game.world.track?.isRoaming == true {
            if online.riding && online.state?.roamJoin != true {
                return "This server hasn’t enabled joining in free roam."
            }
            return canShare ? "Friends can join this room at your shared virtual position."
                : "Free roam needs a private room with Ride online enabled."
        }
        return online.enabled ? "Shares your route, progress and room code for one ride."
            : "Enable Ride online in Multiplayer to share a ride."
    }

    private var liveHeader: some View {
        let riding = data.friends.filter(\.ridingNow).count
        let stale = online.socialError != nil
        let count = data.friends.filter { $0.status == "friend" }.count
        return HStack(spacing: 7) {
            Circle().fill(stale ? Paint.gold : riding == 0 ? Paint.dim : Paint.mint).frame(width: 7, height: 7)
            Text(stale ? "LIVE STATUS UNAVAILABLE" : "\(riding) RIDING NOW")
                .captionStyle(stale ? Paint.gold : riding == 0 ? Paint.dim : Paint.mint)
            Spacer()
            Text(count == 1 ? "1 friend" : "\(count) friends")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Text("Friends").font(.system(size: 22, weight: .heavy, design: .rounded))
                Text("@" + data.username).foregroundStyle(Paint.mint).lineLimit(1).textSelection(.enabled)
                Spacer(minLength: 0)
                IconButton(icon: "arrow.clockwise", label: "Refresh friends and rides", size: 31) {
                    Task { await online.refreshSocial() }
                }.disabled(online.socialBusy)
            }
            HStack {
                TextField("Friend’s username", text: $handle)
                    .fieldStyle().onSubmit(request)
                Button(action: request) { Label("Add", systemImage: "person.badge.plus") }
                    .buttonStyle(Press(small: true)).disabled(username.isEmpty || online.socialBusy)
            }
            liveHeader
            if data.friends.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "person.2.fill").font(.title).foregroundStyle(Paint.mint)
                    Text("Send your first request").font(.headline)
                    Text("Once accepted, you can invite each other to rides and share live sessions.")
                        .font(.system(size: 13)).foregroundStyle(Paint.dim).multilineTextAlignment(.center)
                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(data.friends.sorted(by: OnlineFriend.rosterOrder)) { row($0) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(online.inScheduledRide ? "Show me to invited friends" : "Let friends join this ride", isOn: Binding(
                    get: { online.allowFriendsToJoin },
                    set: { online.allowFriendsToJoin = canShare && $0 }))
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 14, weight: .bold))
                    .disabled(online.inScheduledRide || (!canShare && !online.allowFriendsToJoin))
                Text(sharingNote)
                    .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .joinError($join.message)
        .onDisappear { join.cancel() }
        .alert("Remove @\(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let friend = removing { Task { await online.removeFriend(friend) } }
            }
            Button("Keep friend", role: .cancel) {}
        } message: { Text("You’ll also lose access to each other’s scheduled rides.") }
    }

    private func request() {
        let name = username
        guard !name.isEmpty, !online.socialBusy else { return }
        Task { if await online.requestFriend(name), username == name { handle = "" } }
    }

    private func row(_ friend: OnlineFriend) -> some View {
        let live = friend.ridingNow && online.socialError == nil
        let incoming = friend.status == "incoming"
        let accent = live ? Paint.mint : incoming ? Paint.gold : Paint.dim
        return HStack(spacing: 9) {
            Text(String(friend.name.prefix(1)).uppercased()).font(.system(size: 16, weight: .heavy))
                .foregroundStyle(accent).frame(width: 33, height: 33).background(accent.opacity(0.13), in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    if live { Circle().fill(Paint.mint).frame(width: 10, height: 10).overlay(Circle().stroke(Paint.panel)) }
                }
            if live {
                Button { page = .friend(friend.username) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(friend.name).fontWeight(.bold).lineLimit(1)
                            Text("@" + friend.username).foregroundStyle(Paint.dim).font(.caption).lineLimit(1)
                        }
                        Text(friend.courseName(tracks: tracks)).fontWeight(.semibold).foregroundStyle(Paint.mint).lineLimit(1)
                        HStack(spacing: 5) {
                            if let progress = friend.progressText { Text(progress + " ·").monospacedDigit() }
                            Text(friend.liveDemo ? "Demo" : "Trainer")
                            if friend.invitationID != nil { Text("· Group ride") }
                            else if friend.liveBand == true { Text("· Together") }
                        }.font(.system(size: 11, weight: .medium)).foregroundStyle(Paint.dim).lineLimit(1)
                    }.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Show ride details")
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(incoming ? "@" + friend.username : friend.name).fontWeight(.bold).lineLimit(1)
                    Text(incoming ? "Friend request" : "@" + friend.username).foregroundStyle(accent).lineLimit(1)
                }.font(.system(size: 13))
            }
            Spacer(minLength: 0)
            if incoming {
                Button("Accept") { Task { await online.acceptFriend(friend.username) } }
                    .buttonStyle(Press(accent: true, small: true))
                IconButton(icon: "xmark", label: "Decline request", size: 28) {
                    Task { await online.declineFriend(friend.username) }
                }
            } else if friend.status == "outgoing" {
                Text("Sent").foregroundStyle(Paint.dim).font(.caption)
                IconButton(icon: "xmark", label: "Cancel request", size: 28) {
                    Task { await online.removeFriend(friend.username) }
                }
            } else {
                if live {
                    let quick = friend.quickDemo(in: game)
                    let pending = join.waiting == .friend(friend.username)
                    Button(pending ? "Joining…" : quick ? "Join demo" : "Join") {
                        if quick { join.start(.friend(friend), game: game, tracks: tracks, quick: true) }
                        else { page = .friend(friend.username) }
                    }.buttonStyle(Press(accent: true, small: true))
                        .disabled(join.waiting != nil || (quick && online.socialBusy))
                        .help(quick ? "Join this demo now without trainer control" : "Review input and session before joining")
                }
                Menu {
                    Button("Plan a ride with @\(friend.username)") { page = .plan(friend.username) }
                    Button("Remove friend", role: .destructive) { removing = friend.username }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 25, height: 30).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Options for @\(friend.username)")
            }
        }.padding(.horizontal, 8).frame(height: live ? 62 : 50).tile()
            .help(friend.name + " · @" + friend.username)
    }
}

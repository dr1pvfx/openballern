import SwiftUI

extension OnlineFriend {
    var ridingNow: Bool { status == "friend" && live }

    // The portable grid uses local x/z coordinates, never a geographic fix.
    var onPortableGrid: Bool { liveWorld == "gpx-01a71a50000000000000000000000002" }

    static func rosterOrder(_ a: Self, _ b: Self) -> Bool {
        func rank(_ f: Self) -> Int {
            if f.ridingNow { return 0 }
            if f.status == "incoming" { return 1 }
            return f.status == "friend" ? 2 : 3
        }
        let lhs = rank(a), rhs = rank(b)
        if lhs != rhs { return lhs < rhs }
        let byName = a.name.localizedCaseInsensitiveCompare(b.name)
        return byName == .orderedSame ? a.username < b.username : byName == .orderedAscending
    }

    var progressText: String? {
        guard ridingNow, let d = liveDistance, d.isFinite, (0...10_000_000).contains(d) else { return nil }
        return d < 1_000 ? "\(Int(d)) m" : String(format: "%.1f km", d / 1_000)
    }

    var invitationID: String? {
        guard let id = liveEvent, !id.isEmpty else { return nil }
        return id
    }

    func invitation(in social: OnlineSocial?) -> ScheduledRide? {
        guard ridingNow, let id = invitationID, liveRoam != true else { return nil }
        return social?.rides.first { $0.id == id && $0.world == liveWorld }
    }

    func courseName(tracks: [RealTrack]) -> String {
        if onPortableGrid { return "Free roam · Web grid" }
        if liveRoam == true { return "Free roam" }
        guard let id = liveWorld, !id.isEmpty else { return "Riding now" }
        return SocialRoute.name(id, tracks: tracks)
    }

    var offersQuickDemo: Bool {
        ridingNow && liveDemo && liveRoam != true && invitationID == nil &&
        RideWorld.allCases.contains(where: { $0.id == liveWorld })
    }

    @MainActor func quickDemo(in game: Game) -> Bool {
        offersQuickDemo && game.preview && game.source == .demo && game.mode == .free && !game.startFreeERG &&
        !game.startOnDesktop && game.ride.roam == nil && game.online.enabled && !game.online.inScheduledRide
    }
}

extension SocialTarget {
    var page: SocialPage {
        switch self {
        case .friend(let f): return .friend(f.username)
        case .event(let event): return .event(event.id)
        }
    }

    var roaming: Bool {
        if case .friend(let f) = self { return f.liveRoam == true }
        return false
    }

    var invitationID: String? {
        switch self {
        case .friend(let friend): return friend.invitationID
        case .event(let event): return event.id
        }
    }

    /// A scheduled room can only be entered with the corresponding invitation.
    /// Keeping this separate from friend access prevents a fallback by username.
    func invitation(in social: OnlineSocial?) -> ScheduledRide? {
        switch self {
        case .friend(let f): return f.invitation(in: social)
        case .event(let event): return social?.rides.first { $0.id == event.id && $0.world == event.world }
        }
    }

    func current(in social: OnlineSocial?) -> Bool {
        guard let social, available, !routeID.isEmpty else { return false }
        switch self {
        case .friend(let f):
            guard let latest = social.friends.first(where: { $0.username == f.username }),
                  latest.ridingNow, latest.liveWorld == routeID, latest.liveDemo == f.liveDemo,
                  (latest.liveRoam == true) == roaming, latest.invitationID == f.invitationID else { return false }
            return f.invitationID == nil || invitation(in: social)?.canJoin == true
        case .event: return invitation(in: social)?.canJoin == true
        }
    }

    var onPortableGrid: Bool {
        if case .friend(let friend) = self { return friend.onPortableGrid }
        return false
    }

    var offersRouteFallback: Bool {
        guard case .friend(let friend) = self else { return false }
        return friend.liveRoutePosition == true && friend.invitationID == nil && !roaming
    }

    func matches(_ join: RideJoin, routeFallback: Bool = false) -> Bool {
        guard join.originWorldID == routeID, (join.world.track?.isRoaming == true) == (roaming || routeFallback),
              !routeFallback || offersRouteFallback else { return false }
        if case .friend(let f) = self, f.invitationID == nil {
            return join.demo == f.liveDemo && (roaming || routeFallback || f.liveBand == nil || f.liveBand == join.band)
        }
        return true
    }
}

/// Both the one-tap demo and the reviewed join use the same last-moment checks.
/// An asynchronous reply must never start a different input, profile or course.
@MainActor
final class FriendJoin: ObservableObject {
    @Published private(set) var waiting: SocialPage?
    @Published var message: String?
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        waiting = nil
    }

    func start(_ target: SocialTarget, game: Game, tracks: [RealTrack], quick: Bool = false,
               consent: Bool = false, liveGPX: Bool = false, routeFallback: Bool = false) {
        let online = game.online
        guard waiting == nil, game.preview, game.inputReady, game.panel == .friends, game.result == nil,
              online.identity?.guest == false, !online.socialBusy, online.socialError == nil,
              target.current(in: online.social), !routeFallback || target.offersRouteFallback,
              (!target.roaming && !routeFallback) || consent else { return }
        if quick {
            guard case .friend(let friend) = target, friend.quickDemo(in: game) else { return }
        }
        let rider = game.library.active, account = online.identity?.id
        let input = game.source, mode = game.mode, erg = game.startFreeERG, watts = game.freeERGStartWatts
        let invite = target.invitation(in: online.social)
        waiting = target.page
        task = Task {
            defer {
                if !Task.isCancelled {
                    waiting = nil
                    task = nil
                }
            }
            let reply: RideJoin?
            if let invite {
                reply = await online.joinScheduled(invite, tracks: tracks)
            } else if case .friend(let friend) = target, friend.invitationID == nil {
                reply = await online.joinFriend(friend.username, tracks: tracks, routeFallback: routeFallback)
            } else { return }
            guard !Task.isCancelled, game.panel == .friends, game.preview, game.result == nil,
                  online.identity?.id == account, game.library.active == rider else { return }
            guard let join = reply else {
                message = online.socialError ?? "The ride may have ended. Check who is riding and try again."
                await online.refreshSocial()
                return
            }
            guard target.matches(join, routeFallback: routeFallback), target.current(in: online.social), game.source == input,
                  game.mode == mode, game.startFreeERG == erg, game.freeERGStartWatts == watts,
                  game.inputReady, input != .bluetooth || !game.devices.releasing else {
                message = "The session or input changed. Review the ride before joining."
                await online.refreshSocial()
                return
            }
            game.start(join: join)
            if !game.preview, let track = join.world.track, !track.isRoaming {
                game.liveEarth = liveGPX
            }
        }
    }
}

extension View {
    func joinError(_ message: Binding<String?>) -> some View {
        alert("Couldn’t join the ride", isPresented: Binding(get: { message.wrappedValue != nil },
              set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}

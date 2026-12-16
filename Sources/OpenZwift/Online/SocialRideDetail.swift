import SwiftUI

enum SocialTarget {
    case friend(OnlineFriend)
    case event(ScheduledRide)

    var routeID: String {
        switch self {
        case .friend(let friend): return friend.liveWorld ?? ""
        case .event(let event): return event.world
        }
    }

    var title: String {
        switch self {
        case .friend(let friend): return "Ride with " + friend.name
        case .event(let event): return event.title
        }
    }

    var available: Bool {
        switch self {
        case .friend(let friend): return friend.ridingNow
        case .event(let event): return event.canJoin
        }
    }
}

struct SocialRideDetail: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    let target: SocialTarget
    @Binding var tracks: [RealTrack]
    @Binding var page: SocialPage
    @State private var cancel = false
    @State private var confirmFinish = false
    @StateObject private var join = FriendJoin()
    @State private var consent = false
    @State private var liveGPX = false

    private var course: RideWorld? { target.roaming ? nil : SocialRoute.find(target.routeID, tracks: tracks) }
    private var routeFallback: Bool { course == nil && target.offersRouteFallback }
    private var freeRoam: Bool { target.roaming || routeFallback }
    private var showJoin: Bool {
        !target.onPortableGrid && target.current(in: online.social) && (course != nil || freeRoam)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { page = .overview } label: { Label("Friends", systemImage: "chevron.left") }
                    .buttonStyle(Press(small: true))
                Text(target.title).font(.system(size: 21, weight: .heavy, design: .rounded)).lineLimit(1)
                    .help(target.title)
                Spacer(minLength: 0)
                if case .event(let event) = target, event.rsvp == "host" {
                    Button("Cancel ride") { cancel = true }.buttonStyle(Press(small: true))
                        .disabled(online.socialBusy)
                        .alert("Cancel this ride for everyone?", isPresented: $cancel) {
                            Button("Cancel ride", role: .destructive) {
                                Task { if await online.cancelRide(event) { page = .overview } }
                            }
                            Button("Keep ride", role: .cancel) {}
                        } message: { Text("The invitation will disappear and anyone in the room will be disconnected.") }
                }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 9) {
                    if target.onPortableGrid {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Free roam · Web grid", systemImage: "square.grid.3x3.fill").font(.headline)
                            Text("This virtual grid is available in the web game. Sign in there, start a ride and open Friends from the rider count to join.")
                                .fixedSize(horizontal: false, vertical: true)
                            if game.preview {
                                Link("Open web ride ↗", destination: online.mapServer.url.appendingPathComponent("ride", isDirectory: true))
                                    .foregroundStyle(Paint.mint)
                            } else {
                                Text("Finish your current ride before switching devices.").foregroundStyle(Paint.dim)
                            }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).tile()
                    } else if target.roaming {
                        roamCard
                    } else if let course {
                        SocialRoutePreview(world: course, height: 101)
                        if course.track != nil && game.preview {
                            Toggle("Stream missing map areas", isOn: $liveGPX)
                                .toggleStyle(.switch).controlSize(.small)
                                .disabled(join.waiting != nil)
                                .help(MapHelp.maps)
                        }
                    } else if target.routeID.hasPrefix("gpx-") {
                        missingTrack
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "bicycle").font(.largeTitle).foregroundStyle(Paint.dim)
                            Text("No shared route").font(.headline)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).tile()
                    }
                    Spacer(minLength: 0)
                    if showJoin { inputs }
                }.frame(width: 360)
                VStack(alignment: .leading, spacing: 10) {
                    switch target {
                    case .friend(let friend): friendPanel(friend)
                    case .event(let event): eventPanel(event)
                    }
                    if showJoin { startButton }
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            }
        }
        .joinError($join.message)
        .onAppear { liveGPX = game.ride.roam == nil && game.liveEarth }
        .onChange(of: target.routeID) { _, _ in
            consent = false
            liveGPX = false
            confirmFinish = false
        }
        .onChange(of: target.invitationID) { _, _ in
            confirmFinish = false
        }
        .onChange(of: freeRoam) { _, _ in consent = false }
        .onDisappear { join.cancel() }
    }

    private var roamCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Free roam", systemImage: "location.north.fill")
                .font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(Paint.mint)
            Text("Start near your friend and steer freely. Load the streets first, then press Start in Ride setup.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Map providers receive the virtual area. Your position appears on the public ride map.")
                .foregroundStyle(Paint.dim).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            if game.preview {
                Toggle("Allow online maps", isOn: $consent)
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 13, weight: .semibold))
                    .disabled(join.waiting != nil)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).tile()
    }

    private var missingTrack: some View {
        VStack(spacing: 12) {
            Image(systemName: "map.fill").font(.largeTitle).foregroundStyle(Paint.mint)
            if case .event(let ride) = target, !ride.routeName.isEmpty {
                Text(ride.routeName).font(.headline).lineLimit(2)
            }
            if routeFallback {
                Text("Join in free roam").font(.headline)
                Text("Steer from your friend’s position, or use the same GPX for automatic steering.")
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if game.preview {
                    Toggle("Allow online maps", isOn: $consent)
                        .toggleStyle(.switch).controlSize(.small).disabled(join.waiting != nil)
                }
            } else {
                Text("Import the same GPX on this device to ride the route. We’ll check the direction.")
                    .foregroundStyle(Paint.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if let other = tracks.first(where: {
                "gpx-" + $0.reverseID == target.routeID ||
                    (!$0.isLoop && "gpx-" + RealTrack.returnID(for: $0.reverseID) == target.routeID)
            }) {
                Button("Use local route in reverse") {
                    do {
                        tracks.append(try SocialRoute.matching(other, id: target.routeID))
                    } catch { game.problem = error.localizedDescription }
                }.buttonStyle(Press(small: true))
            } else {
                ImportSocialRoute(expectedID: target.routeID, preview: game.previewOnly) { t in
                    if !tracks.contains(t) { tracks.append(t) }
                }
            }
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
    }

    @ViewBuilder private var inputs: some View {
        if game.preview {
            if game.allowsDemoRides {
                Picker("Input", selection: $game.source) {
                    ForEach(RideInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(join.waiting != nil)
            }
            HStack {
                Text(game.mode.rawValue).fontWeight(.bold)
                Spacer()
                Button("Change setup") { game.panel = .setup }.buttonStyle(Press(small: true))
            }
        } else {
            Text("Finish your current ride before switching sessions.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var startButton: some View {
        if !game.preview {
            Button("End current ride & review…") { confirmFinish = true }
                .buttonStyle(Press(small: true)).disabled(online.socialError != nil)
                .alert("Finish your current ride?", isPresented: $confirmFinish) {
                    Button("End ride", role: .destructive) {
                        guard !game.preview, game.panel == .friends, game.result == nil,
                              online.socialError == nil, target.current(in: online.social) else { return }
                        let destination = target.page
                        game.finish()
                        // Keep the summary on screen if saving failed.
                        guard game.problem == nil else { return }
                        game.changeRide()
                        game.panel = .friends
                        page = destination
                        Task { await online.refreshSocial() }
                    }
                    Button("Keep riding", role: .cancel) {}
                } message: { Text("Trainer rides are saved to History. You’ll return here to confirm the new session before it starts.") }
        } else {
            JoinControl(game: game, devices: game.devices, waiting: join.waiting != nil, roaming: freeRoam) {
                join.start(target, game: game, tracks: tracks, consent: consent, liveGPX: liveGPX,
                           routeFallback: routeFallback)
            }
            .disabled(online.socialBusy || online.socialError != nil || join.waiting != nil || (freeRoam && !consent))
        }
    }

    @ViewBuilder private func friendPanel(_ friend: OnlineFriend) -> some View {
        let stale = online.socialError != nil
        Label(stale ? "Status unavailable" : friend.ridingNow ? "Riding now" : "No shared ride", systemImage: "bicycle")
            .font(.title2.bold()).foregroundStyle(stale ? Paint.gold : friend.ridingNow ? Paint.mint : Paint.dim)
        Text("@" + friend.username).font(.headline).lineLimit(1)
        if stale {
            Text("Checking for a fresh update…").foregroundStyle(Paint.dim)
        } else if friend.ridingNow {
            HStack(spacing: 12) {
                Label(friend.liveDemo ? "Demo" : "Trainer", systemImage: friend.liveDemo ? "play.fill" : "bolt.fill")
                if let progress = friend.progressText { Text(progress).monospacedDigit() }
                if friend.liveBand == true && !freeRoam { Label("Together", systemImage: "person.2.fill") }
            }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.mint)
            Divider()
            if friend.invitationID != nil {
                if let event = friend.invitation(in: online.social), event.canJoin {
                    Text(event.title).fontWeight(.bold).lineLimit(1)
                    Text("Invite-only group ride. Joining confirms that you’re going and places you with the group.")
                        .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("A matching invitation is required. Check Group rides or ask the host.")
                        .foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
                }
            } else if target.onPortableGrid {
                Text("Join on the web to ride together on the same grid.").foregroundStyle(Paint.dim)
            } else if freeRoam {
                Text("You’ll see each other on the live map. Free roam uses individual pacing.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Start at your friend’s latest position. Your distance and climbing start at zero.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                if friend.liveDemo != (game.source == .demo) && friend.liveBand == true {
                    Text("Stay together works within each input type.")
                        .font(.system(size: 12)).foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text("Your friend has finished or disconnected.").foregroundStyle(Paint.dim)
        }
        Spacer(minLength: 0)
    }

    @ViewBuilder private func eventPanel(_ event: ScheduledRide) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(event.startsAt.formatted(.dateTime.weekday().month().day().hour().minute().timeZone()))
                .font(.system(size: 17, weight: .bold, design: .rounded))
            Text("Hosted by @" + event.host).lineLimit(1).foregroundStyle(Paint.dim)
            HStack(spacing: 12) {
                Label(event.live ? "Riding now" : event.canJoin ? "Open" : "Invite only",
                      systemImage: event.live ? "bicycle" : "lock.fill")
                if event.band { Label("Stay together", systemImage: "person.2.fill") }
            }.font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.mint)
        }
        if event.rsvp != "host" {
            HStack {
                Button(event.rsvp == "going" ? "✓ Going" : "Going") {
                    Task { await online.rsvp(event, going: true) }
                }.buttonStyle(Press(accent: event.rsvp == "going", small: true)).disabled(event.rsvp == "going")
                Button(event.rsvp == "declined" ? "Declined" : "Decline") {
                    Task { await online.rsvp(event, going: false) }
                }.buttonStyle(Press(small: true)).disabled(event.rsvp == "declined")
            }.disabled(online.socialBusy)
        }
        Divider()
        Text("GUESTS  ·  \(event.guests.filter { $0.rsvp == "going" }.count) GOING").captionStyle()
        ScrollView {
            LazyVStack(spacing: 5) {
                if event.guests.isEmpty { Text("No guests invited").foregroundStyle(Paint.dim) }
                ForEach(event.guests) { guest in
                    HStack {
                        Text("@" + guest.username).lineLimit(1).help(guest.name)
                        Spacer()
                        Text(guest.rsvp.capitalized).foregroundStyle(guest.rsvp == "going" ? Paint.mint : Paint.dim)
                    }
                }
            }.font(.system(size: 13, weight: .medium))
        }
        if !event.canJoin {
            Text("Join from 15 minutes before until 12 hours after the start.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim)
        }
    }

}

private struct JoinControl: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    let waiting: Bool
    let roaming: Bool
    let join: () -> Void
    private var releasing: Bool { game.source == .bluetooth && devices.releasing }
    var body: some View {
        Button {
            if game.inputReady { join() } else { game.open(.devices) }
        } label: {
            Label(waiting ? "Joining…" : title, systemImage: game.inputReady ? "play.fill" : "antenna.radiowaves.left.and.right")
                .frame(maxWidth: .infinity)
        }.buttonStyle(Press(accent: true)).disabled(releasing)
    }

    private var title: String {
        if releasing { return "Releasing trainer…" }
        if !game.inputReady { return "Pair devices" }
        if roaming { return "Load & join free roam" }
        if game.source == .demo { return "Join & start demo" }
        if game.mode == .free && game.startFreeERG { return "Join with ERG · \(game.freeERGStartWatts) W" }
        return game.mode == .free ? "Join & start free shifting" : "Join & start ERG"
    }
}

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
        case .friend(let friend): return friend.live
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
    @State private var joinTask: Task<Void, Never>?
    @State private var changed = false

    private var course: RideWorld? { SocialRoute.find(target.routeID, tracks: tracks) }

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
                    if let course {
                        SocialRoutePreview(world: course, height: 117)
                        if course.track != nil && game.preview {
                            Toggle("Live scenery & weather", isOn: $game.liveEarth)
                                .toggleStyle(.switch).controlSize(.small)
                                .help("Fetch nearby tiles and weather for approximate virtual coordinates.")
                        }
                    } else if target.routeID.hasPrefix("gpx-") {
                        missingTrack
                    }
                    Spacer(minLength: 0)
                    if target.available, course != nil {
                        inputs
                    }
                }.frame(width: 360)
                VStack(alignment: .leading, spacing: 10) {
                    switch target {
                    case .friend(let friend): friendPanel(friend)
                    case .event(let event): eventPanel(event)
                    }
                    if target.available && course != nil {
                        startButton
                    }
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            }
        }
        .onDisappear { joinTask?.cancel() }
        .alert("The session changed", isPresented: $changed) {
            Button("OK") {}
        } message: { Text("Review the new route or input before starting.") }
    }

    private var missingTrack: some View {
        VStack(spacing: 12) {
            Image(systemName: "map.fill").font(.largeTitle).foregroundStyle(Paint.mint)
            if case .event(let ride) = target, !ride.routeName.isEmpty {
                Text(ride.routeName).font(.headline).lineLimit(2)
            }
            Text("You need the same GPX on this Mac. Ask for the file and import it here. We’ll check the route and direction.")
                .foregroundStyle(Paint.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let other = tracks.first(where: { "gpx-" + $0.reverseID == target.routeID }) {
                Button("Use local route in reverse") {
                    do {
                        tracks.append(try other.reversed())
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
            Picker("Input", selection: $game.source) {
                ForEach(RideInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(joinTask != nil)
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
            Button("End current ride…") { confirmFinish = true }
                .buttonStyle(Press(small: true))
                .alert("Finish your current ride?", isPresented: $confirmFinish) {
                    Button("End ride") {
                        game.finish()
                        // Keep the summary on screen if saving failed.
                        guard game.problem == nil else { return }
                        game.changeRide()
                        game.panel = .friends
                    }
                    Button("Keep riding", role: .cancel) {}
                } message: { Text("Trainer rides are saved to History. You can then start a separate ride with your friends.") }
        } else {
            JoinControl(game: game, devices: game.devices, waiting: joinTask != nil, join: join)
                .disabled(online.socialBusy || joinTask != nil)
        }
    }

    @ViewBuilder private func friendPanel(_ friend: OnlineFriend) -> some View {
        Label(friend.live ? "Riding now" : "No active ride", systemImage: "bicycle")
            .font(.title2.bold()).foregroundStyle(friend.live ? Paint.mint : Paint.dim)
        Text("@" + friend.username).font(.headline)
        if friend.live {
            Text(friend.liveDemo ? "Demo ride" : "Trainer ride").captionStyle()
            Text("Start at your friend’s latest position in their room. Distance and climbing count from the moment you join.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            if friend.liveDemo != (game.source == .demo) {
                Text("Demo and trainer riders can see each other. Stay together works within each input type.")
                    .font(.system(size: 12)).foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Your friend has paused, finished or stopped sharing.").foregroundStyle(Paint.dim)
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

    private func join() {
        guard joinTask == nil, game.preview else { return }
        let input = game.source, id = target.routeID
        joinTask = Task {
            defer { joinTask = nil }
            let join: RideJoin?
            switch target {
            case .friend(let friend): join = await online.joinFriend(friend.username, tracks: tracks)
            case .event(let ride): join = await online.joinScheduled(ride, tracks: tracks)
            }
            guard !Task.isCancelled, let join, game.panel == .friends, game.preview else { return }
            guard join.world.id == id, game.source == input else {
                changed = true
                await online.refreshSocial()
                return
            }
            game.start(join: join)
        }
    }
}

private struct JoinControl: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    let waiting: Bool
    let join: () -> Void
    var body: some View {
        Button {
            if game.inputReady { join() } else { game.open(.devices) }
        } label: {
            Label(waiting ? "Joining…" : title, systemImage: game.inputReady ? "play.fill" : "antenna.radiowaves.left.and.right")
                .frame(maxWidth: .infinity)
        }.buttonStyle(Press(accent: true))
    }

    private var title: String {
        if !game.inputReady { return "Pair devices" }
        if game.source == .demo { return "Join & start demo" }
        if game.mode == .free && game.startFreeERG { return "Join with ERG · \(game.freeERGStartWatts) W" }
        return game.mode == .free ? "Join & start free shifting" : "Join & start ERG"
    }
}

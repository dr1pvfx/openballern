import SwiftUI

struct RideCalendar: View {
    let rides: [ScheduledRide]
    let tracks: [RealTrack]
    let now: Date
    @Binding var page: SocialPage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Group rides").font(.system(size: 22, weight: .heavy, design: .rounded))
                Spacer()
                Button { page = .plan(nil) } label: { Label("Schedule", systemImage: "plus") }
                    .buttonStyle(Press(accent: true, small: true))
            }
            if rides.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "calendar.badge.plus").font(.system(size: 34)).foregroundStyle(Paint.mint)
                    Text("Plan your first ride").font(.headline)
                    Text("Choose a world or GPX route, set a start time and invite your friends. Invitations appear here.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center)
                }.padding(35).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rides) { event in
                            Button { page = .event(event.id) } label: { card(event) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Label("Local time · Rooms open 15 min before the start", systemImage: "clock")
                .font(.system(size: 12)).foregroundStyle(Paint.dim)
        }
    }

    private func card(_ ride: ScheduledRide) -> some View {
        let open = ride.canJoin(at: now)
        let route = SocialRoute.find(ride.world, tracks: tracks)
        let status = ride.live ? "Live" : open ? "Open" : ride.rsvp == "pending" ? "Invited" : ride.rsvp.capitalized
        let color = ride.live || open ? Paint.mint : ride.rsvp == "pending" ? Paint.gold : Paint.dim
        return HStack(spacing: 11) {
            VStack(spacing: 1) {
                Text(ride.startsAt.formatted(.dateTime.month(.abbreviated)).uppercased()).captionStyle(color)
                Text(ride.startsAt.formatted(.dateTime.day())).digits(22)
            }.frame(width: 44)
            Divider().frame(height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(ride.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(ride.startsAt, style: .time).monospacedDigit()
                    Text("·")
                    Text("@" + ride.host)
                }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim).lineLimit(1)
                Label(SocialRoute.name(ride.world, tracks: tracks, label: ride.routeName),
                      systemImage: ride.world.hasPrefix("gpx-") ? "map.fill" : "mountain.2.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(route.map { RiderKit.color($0.accent) } ?? Paint.mint).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(status).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.13), in: Capsule())
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.dim)
        }.padding(.horizontal, 12).frame(height: 80).tile()
    }
}

struct SocialRoutePreview: View {
    let world: RideWorld
    var height: CGFloat = 110
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let track = world.track {
                    TrackMapView(track: track, distance: 0, overview: true)
                } else if let picture = WorldPicker.pictures[world] {
                    GeometryReader { geo in
                        Image(nsImage: picture).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                    }
                }
            }.frame(height: height).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack {
                Text(world.name).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
                Spacer(minLength: 8)
                Text(world.distanceLabel + "  ·  ↑ \(world.ascent) m").digits(13).foregroundStyle(Paint.dim)
            }
            ProfileGraph(distance: 0, world: world, marker: false).frame(height: 40)
        }
    }
}

struct RidePlanner: View {
    @ObservedObject var online: Multiplayer
    let friends: [OnlineFriend]
    let initial: RideWorld
    let username: String?
    @Binding var tracks: [RealTrack]
    let preview: Bool
    @Binding var page: SocialPage
    @State private var choice: RideWorld?
    @State private var title = ""
    @State private var shareName = false
    @State private var startsAt = Date(timeIntervalSince1970: ceil((Date().timeIntervalSince1970 + 1_800) / 300) * 300)
    @State private var invitees = Set<String>()
    @State private var together = true
    @State private var search = ""
    @State private var sending = false
    private var world: RideWorld { choice ?? initial }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selected: [String] { friends.map(\.username).filter { invitees.contains($0) } }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { page = .overview } label: { Label("Friends", systemImage: "chevron.left") }
                    .buttonStyle(Press(small: true))
                Text("Schedule a ride").font(.system(size: 21, weight: .heavy, design: .rounded))
                Spacer()
                Text("Invite only").captionStyle(Paint.mint)
                Button(selected.isEmpty ? "Schedule" : "Schedule & invite \(selected.count)") { schedule() }
                    .buttonStyle(Press(accent: true, small: true))
                    .disabled(name.isEmpty || name.unicodeScalars.count > 60 || online.socialBusy)
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 9) {
                    TextField("Ride title", text: $title).fieldStyle()
                        .overlay(alignment: .trailing) {
                            if name.unicodeScalars.count > 60 {
                                Text("60 max").font(.caption.bold()).foregroundStyle(Paint.gold).padding(6).glass(6)
                            }
                        }
                    HStack {
                        DatePicker("Start", selection: $startsAt, displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.compact).labelsHidden().accessibilityLabel("Ride start in local time")
                        Text(TimeZone.current.abbreviation(for: startsAt) ?? "Local")
                            .font(.caption.bold()).foregroundStyle(Paint.dim)
                        Spacer()
                        Button("In 5 min") {
                            startsAt = Date(timeIntervalSince1970: ceil(Date().timeIntervalSince1970 / 60) * 60 + 300)
                        }.buttonStyle(Press(small: true))
                    }
                    HStack(spacing: 10) {
                        Picker("Route", selection: Binding(get: { world }, set: { choice = $0; shareName = false })) {
                            Section("Virtual worlds") {
                                ForEach(RideWorld.allCases) { Text($0.name).tag($0) }
                            }
                            Section("Real Life") {
                                ForEach(tracks) { Text($0.name).tag(RideWorld.real($0)) }
                            }
                        }.labelsHidden().accessibilityLabel("Route").frame(maxWidth: .infinity)
                        ImportSocialRoute(preview: preview) { t in
                            if !tracks.contains(t) { tracks.append(t) }
                            choice = .real(t)
                            shareName = false
                        }
                    }
                    SocialRoutePreview(world: world, height: 68)
                    if world.track != nil {
                        Toggle("Include route name in invitation", isOn: $shareName).font(.system(size: 13))
                    }
                }.frame(width: 370)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("INVITE FRIENDS").captionStyle()
                        Spacer()
                        Text("\(selected.count) / 32").digits(13).foregroundStyle(Paint.mint)
                    }
                    if friends.isEmpty {
                        Text("Add a friend first to invite them. You can also schedule a solo ride.")
                            .foregroundStyle(Paint.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        if friends.count > 4 { TextField("Find a friend", text: $search).fieldStyle() }
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(friends.filter(matches)) { friend in recipient(friend) }
                            }
                        }
                    }
                    Toggle("Stay together", isOn: $together).toggleStyle(.switch).controlSize(.small).fontWeight(.bold)
                    Text(world.track == nil
                         ? "Invited riders see the title, host, guest list and responses. Stay together adjusts virtual speed."
                         : "Riders need the same GPX. Only the route ID and any name you include go in the invitation. Share the file separately.")
                        .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            }
        }.disabled(sending)
            .onAppear { if let username { invitees.insert(username) } }
    }

    private func matches(_ f: OnlineFriend) -> Bool {
        search.isEmpty || f.username.localizedCaseInsensitiveContains(search) || f.name.localizedCaseInsensitiveContains(search)
    }

    private func recipient(_ friend: OnlineFriend) -> some View {
        let picked = invitees.contains(friend.username)
        return Button {
            if picked { invitees.remove(friend.username) }
            else { invitees.insert(friend.username) }
        } label: {
            HStack {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(picked ? Paint.mint : Paint.dim)
                Text(friend.name).fontWeight(.semibold)
                Spacer(minLength: 4)
                Text("@" + friend.username).font(.system(size: 12)).foregroundStyle(Paint.dim)
            }.lineLimit(1).padding(.horizontal, 9).frame(height: 36).tile(picked)
        }.buttonStyle(.plain).disabled(!picked && selected.count >= 32)
    }

    private func schedule() {
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            let created = await online.scheduleRide(title: name, world: world, routeName: shareName ? world.name : "",
                startsAt: startsAt, band: together, invitees: selected)
            if created { page = .overview }
        }
    }
}

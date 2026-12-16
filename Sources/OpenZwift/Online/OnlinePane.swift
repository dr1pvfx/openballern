import SwiftUI

struct WelcomePanel: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer

    var body: some View {
        Group {
            if game.choosingRider {
                RiderPicker(game: game, online: online)
            } else {
                signIn
                    .task(id: game.library.active) {
                        guard game.panel == .welcome, !game.choosingRider else { return }
                        await online.restoreLogin()
                    }
            }
        }
        .font(.system(size: 15, weight: .medium))
        .frame(width: 764, height: 408).padding(32).glass(25)
        .onChange(of: online.identity?.id) { _, id in
            if id != nil && !game.choosingRider { game.finishWelcome() }
        }
    }

    private var signIn: some View {
        HStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 10) {
                Brand()
                Spacer(minLength: 0)
                Text(game.library.rider.name)
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.65)
                Button { game.showRiderPicker() } label: {
                    Label("Switch or add rider", systemImage: "person.2.fill")
                }.buttonStyle(.plain).foregroundStyle(Paint.mint)
                if !online.restoring {
                    Text("Sign in to ride with friends, join clubs and climb the rankings.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Online rides are public unless you enter a room code. Anyone using this device profile can choose a remembered rider.")
                        .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                    ServerOptions(online: online)
                }
                Spacer(minLength: 0)
                Divider()
                Text("Ride offline and save locally. Sign in later from Multiplayer.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                Button { game.close() } label: {
                    Label("Continue offline", systemImage: "bicycle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(Press())
            }.lineSpacing(2).frame(width: 318).padding(.vertical, 14)
            if online.restoring {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("Signing you in…").font(.title2.bold())
                    Text("Your next ride starts offline. Turn on Ride online in Multiplayer to join others.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                OnlineSignIn(online: online, membersOnly: true)
            }
        }
    }
}

private struct RiderPicker: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @State private var adding = false
    @State private var name = ""

    private var riders: [Rider] {
        [game.library.rider] + game.library.riders.filter { $0.id != game.library.active }
    }

    private var newName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        riders.contains { $0.name.localizedCaseInsensitiveCompare(newName) == .orderedSame }
    }

    var body: some View {
        HStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 14) {
                Brand()
                Spacer()
                Text("Who’s riding?").font(.system(size: 36, weight: .black, design: .rounded))
                Text("Choose a rider to load their settings, progress and saved login.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Sharing one account? Sign in once for each rider to keep local ride histories separate.")
                    .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { adding.toggle() } label: {
                    Label(adding ? "All riders" : "Add rider", systemImage: adding ? "person.2.fill" : "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(Press())
            }.lineSpacing(2).frame(width: 286).padding(.vertical, 14)
            if adding {
                VStack(alignment: .leading, spacing: 14) {
                    Text("New rider").font(.title2.bold())
                    TextField("Rider name", text: $name).fieldStyle().accessibilityLabel("Rider name")
                    Text(duplicate ? "Choose a different name." : "Use up to 30 characters. You can set FTP and weight in Profile → Riders.")
                        .foregroundStyle(duplicate ? Paint.gold : Paint.dim).fixedSize(horizontal: false, vertical: true)
                    Button { game.chooseRider(Rider(name: newName)) } label: {
                        Text("Create and continue").frame(maxWidth: .infinity)
                    }.buttonStyle(Press(accent: true)).disabled(duplicate || !Rider(name: newName).valid)
                }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(riders) { rider in
                            let last = game.library.active == rider.id
                            Button { game.chooseRider(rider) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "tshirt.fill").font(.title2)
                                        .foregroundStyle((rider.kit ?? .standard).jerseyColor)
                                        .frame(width: 44, height: 44).background(Paint.ink, in: Circle())
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(rider.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
                                        Text(online.hasLogin(for: rider.id) ? "Saved login" : "Sign in or ride offline")
                                            .font(.system(size: 13)).foregroundStyle(Paint.dim)
                                    }
                                    Spacer(minLength: 0)
                                    if last { Text("LAST USED").captionStyle(Paint.mint) }
                                    Image(systemName: "chevron.right").foregroundStyle(Paint.dim)
                                }.padding(16).tile(last).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(2)
                }
            }
        }
    }
}

struct ServerOptions: View {
    @ObservedObject var online: Multiplayer
    @State private var editing = false
    @State private var address = ""

    var body: some View {
        Button {
            address = online.address
            editing = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label("Advanced options", systemImage: "slider.horizontal.3")
                if online.address != OnlineServer.suggested {
                    Text(online.address).lineLimit(1).truncationMode(.middle)
                }
            }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.mint)
        }
        .buttonStyle(.plain)
        .disabled(online.connecting || online.verificationEmail != nil)
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Custom server URL").font(.headline)
                TextField("https://", text: $address)
                    #if os(iOS)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled().fieldStyle().accessibilityLabel("Custom server URL")
                if OnlineServer(address) == nil {
                    Text("Enter an HTTPS server URL without a path.").foregroundStyle(Paint.orange)
                } else {
                    Text("Only use a server you trust. Your sign-in details will be sent there.")
                        .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Use default") { address = OnlineServer.suggested }
                        .buttonStyle(Press(small: true))
                    Spacer()
                    Button("Done") {
                        online.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        editing = false
                    }.buttonStyle(Press(accent: true, small: true))
                        .disabled(OnlineServer(address) == nil)
                }
            }.padding(18).frame(width: 360).preferredColorScheme(.dark)
        }
    }
}

struct OnlinePane: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @State private var companion = false
    private var world: RideWorld { game.preview ? game.world : game.ride.world }

    var body: some View {
        HStack(spacing: 18) {
            if companion, let identity = online.identity, !identity.guest, game.preview {
                CompanionPane(game:game, online:online, presented:$companion).id(identity.id)
            } else if let identity = online.identity {
                membership(identity)
                OnlineRankings(online: online, world: world)
            } else {
                invitation
                OnlineSignIn(online: online)
            }
        }.frame(width: 780, height: 365)
            .onChange(of: online.identity?.id) { _, _ in
                companion = game.preview && online.identity?.guest == false
            }
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 13) {
            OnlineRoute(world: world)
            if world.track?.isRoaming == true {
                summary("map.fill", "Ride on the same map", "Online rides share your virtual position with riders in your room.")
                summary("location.north.fill", "Steer independently", "Open the map with V. Group pacing and drafting require a shared route.")
            } else if world.track != nil {
                summary("person.3.fill", "Ride together", "Choose the same GPX route and room to see nearby riders. Your route ID and progress go online.")
                summary("map.fill", "Riders on other routes", "The live map shows Real Life riders across routes in your room.")
            } else {
                summary("person.3.fill", "Share a room code", "Ride in public or use the same world and room code as your friends.")
                summary("tshirt.fill", "Race for green", "The fastest rider through the 200 m sprint wears green in your room.")
            }
            Spacer(minLength: 0)
            ServerOptions(online: online)
        }.frame(width: 354)
    }

    private func summary(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Paint.mint)
                .frame(width: 31, height: 31)
                .background(Paint.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .bold))
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func membership(_ identity: OnlineIdentity) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OnlineRoute(world: world)
            HStack(spacing: 9) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 29)).foregroundStyle(Paint.mint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(identity.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(identity.guest ? "Guest" : "Signed in").font(.system(size: 12)).foregroundStyle(Paint.dim)
                }
                Spacer(minLength: 0)
                if !identity.guest { TrainingAppsButton(game: game).labelStyle(.iconOnly) }
                Button(identity.guest ? "Leave" : "Sign out") { online.reset() }
                    .buttonStyle(Press(small: true))
            }
            HStack {
                Toggle("Ride online", isOn: $online.participate)
                Spacer()
                if !identity.guest {
                    Button { companion = true } label: { Label("Companion", systemImage:"arrow.triangle.2.circlepath") }
                        .buttonStyle(Press(small:true)).disabled(!game.preview)
                        .help("Manage website data between rides")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if online.riding && online.inScheduledRide {
                    Label("Scheduled ride · Invite only", systemImage: "lock.fill").foregroundStyle(Paint.mint)
                } else {
                    Text("ROOM CODE").captionStyle()
                    TextField("Leave blank for the public room", text: $online.room)
                        .fieldStyle().accessibilityLabel("Room code")
                        .onChange(of: online.room) { _, value in
                            if value.allSatisfy(\.isASCII) { online.room = value.uppercased() }
                        }
                }
                if world.track?.isRoaming == true {
                    Text("Free roam · Individual pacing").foregroundStyle(Paint.dim).padding(.top, 6)
                } else if (game.preview ? game.mode : game.ride.mode).isTest {
                    Text("Stay together is off for FTP tests.").foregroundStyle(Paint.dim).padding(.top, 6)
                } else {
                    Toggle("Stay together", isOn: $online.banded).padding(.top, 6)
                }
            }.disabled(!online.participate || online.riding)
            FriendSharing(online: online, world: world)
            Group {
                if !online.validRoom {
                    Text("Use up to 16 letters and numbers with no spaces.").foregroundStyle(Paint.orange)
                } else if online.riding {
                    Text("Turn off Ride online to stop sharing your position.")
                } else if !online.participate {
                    Text("Your next ride will be offline.")
                } else if !game.preview {
                    Text("You’ll join this room at the start of your next ride.")
                } else if world.track != nil {
                    Text(online.room.isEmpty ? "Your virtual position is visible on the public live map."
                         : "Your virtual position is visible to riders in this room.")
                } else {
                    Text("Stay together adjusts virtual speed for your group and turns off during sprints.")
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .toggleStyle(.switch).controlSize(.small)
        .font(.system(size: 14, weight: .semibold)).frame(width: 354)
    }
}

struct OnlineSignIn: View {
    @ObservedObject var online: Multiplayer
    let membersOnly: Bool
    let participateOnJoin: Bool
    @State private var mode: OnlineAccess

    init(online: Multiplayer, membersOnly: Bool = false, participateOnJoin: Bool = true) {
        self.participateOnJoin = participateOnJoin
        self.online = online
        self.membersOnly = membersOnly
        _mode = State(initialValue: .login)
    }

    @State private var username = ""
    @State private var password = ""
    @State private var email = ""
    @State private var code = ""

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                ForEach(OnlineAccess.allCases.filter { !membersOnly || $0 != .guest }, id: \.self) { tab in
                    Button { mode = tab; password = ""; code = ""; online.cancelVerification() } label: {
                        Text(tab.rawValue).font(.system(size: 14, weight: .bold))
                            .frame(maxWidth: .infinity).frame(height: 34).tile(mode == tab)
                    }.buttonStyle(.plain)
                }
            }.disabled(online.connecting)
            Spacer(minLength: 0)
            if online.hasLogin && mode == .login && online.verificationEmail == nil {
                HStack {
                    Button("Use saved login") { Task { await online.restoreLogin() } }
                    Spacer()
                    Button("Forget login") { online.forgetLogin() }
                }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Paint.mint).disabled(online.connecting)
            }
            if let pending = online.verificationEmail {
                VStack(spacing: 8) {
                    Label("Check your email", systemImage: "envelope.fill").font(.title3.bold())
                    Text("Enter the six-digit code sent to \(pending).")
                        .multilineTextAlignment(.center).lineLimit(2).foregroundStyle(Paint.dim)
                    TextField("000000", text: $code).fieldStyle().accessibilityLabel("Verification code")
                    SecureField("Account password", text: $password).fieldStyle()
                        .accessibilityLabel("Account password")
                    HStack {
                        Button("Back to sign in") { mode = .login; code = ""; password = ""; online.cancelVerification() }
                        Spacer()
                        Button("Resend code") { code = ""; Task { await online.resendCode() } }
                    }.buttonStyle(.plain).foregroundStyle(Paint.mint)
                }.disabled(online.connecting)
            } else if mode == .guest {
                VStack(spacing: 9) {
                    Image(systemName: "person.2.wave.2.fill").font(.system(size: 35)).foregroundStyle(Paint.mint)
                    Text("Join as a guest").font(.system(size: 21, weight: .heavy, design: .rounded))
                    Text("Get a random rider name for this session. Sign up to save stats and enter the rankings.")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Paint.dim)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 12)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("EMAIL").captionStyle()
                    TextField("you@example.com", text: $email).fieldStyle().accessibilityLabel("Email")
                    if mode == .register {
                        Text("USERNAME  /  PUBLIC").captionStyle()
                        TextField("3–24 letters, numbers or underscores", text: $username).fieldStyle()
                            .accessibilityLabel("Username")
                    }
                    Text("PASSWORD").captionStyle()
                    SecureField(mode == .register ? "At least 12 characters" : "Password", text: $password).fieldStyle()
                        .accessibilityLabel("Password")
                    if mode == .login, let server = OnlineServer(online.address),
                       let forgot = URL(string: "/login#forgot", relativeTo: server.url)?.absoluteURL,
                       let legacy = URL(string: "/login#legacy", relativeTo: server.url)?.absoluteURL {
                        HStack {
                            Link("Forgot password?", destination: forgot)
                            Spacer()
                            Link("Add email to an old account", destination: legacy)
                        }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.mint)
                    }
                }.disabled(online.connecting)
            }
            if mode != .guest {
                Toggle("Remember me on this device", isOn: $online.rememberLogin)
                    .font(.system(size: 13, weight: .medium)).toggleStyle(.switch).controlSize(.small)
                    .disabled(online.connecting)
                    .help("Anyone using this device profile can select a remembered rider. Sign out to forget the login.")
            }
            Spacer(minLength: 0)
            if let message = online.error {
                Text(message).font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.orange)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            } else if online.verificationEmail != nil {
                Text(online.codeResent ? "Check your inbox for a new code." : "Verified on the website? Go back to sign in.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
            } else {
                Text(participateOnJoin
                     ? "Share your rider name, power, cadence, progress and bike. Multiplayer excludes heart rate and FTP."
                     : "Signing in here keeps multiplayer off. You choose which rides to share.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: submit) {
                HStack(spacing: 8) {
                    if online.connecting { ProgressView().controlSize(.small) }
                    Text(online.connecting ? "Joining…" : title)
                }.frame(maxWidth: .infinity)
            }.buttonStyle(Press(accent: true)).disabled(online.connecting)
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            .onSubmit(submit)
            .onChange(of: online.address) { _, _ in password = "" }
            .onDisappear { password = ""; code = "" }
    }

    private var title: String {
        if online.verificationEmail != nil { return participateOnJoin ? "Verify and join" : "Verify" }
        switch mode {
        case .guest: return "Join as guest"
        case .login: return participateOnJoin ? "Sign in and join" : "Sign in"
        case .register: return participateOnJoin ? "Create account and join" : "Create account"
        }
    }

    private func submit() {
        guard !online.connecting else { return }
        let secret = password
        if online.verificationEmail != nil {
            let entered = code
            code = ""
            Task { await online.verify(entered, password:secret) }
            return
        }
        Task {
            await online.join(mode, email: email, username: username, password: secret, participateOnJoin: participateOnJoin)
            // Only keep the secure field populated while awaiting a code
            // in this view. Closing the pane always clears the password.
            if online.verificationEmail == nil { password = "" }
        }
    }
}

private struct OnlineRankings: View {
    @ObservedObject var online: Multiplayer
    let world: RideWorld
    private enum Board: String, CaseIterable {
        case sprint = "Sprint", distance = "Distance", profile = "My stats", voice = "Voice", blocked = "Blocked"
    }
    @State private var board = Board.sprint
    private var selected: Board { board == .sprint && world.track != nil ? .distance : board }
    private var choices: [Board] { world.track == nil ? Board.allCases : [.distance, .profile, .voice, .blocked] }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 6) {
                ForEach(choices, id: \.self) { choice in
                    Button { board = choice } label: {
                        Text(choice.rawValue).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity).frame(height: 34).tile(selected == choice)
                    }.buttonStyle(.plain)
                }
            }
            if selected == .blocked {
                BlockedRiders(online: online)
            } else if selected == .voice {
                VoiceSettings(voice: online.voice, roaming: world.track?.isRoaming == true,
                              unavailable: online.state != nil && online.state?.voiceAvailable != true)
            } else if let message = online.error {
                empty("wifi.exclamationmark", message)
            } else if online.refreshing {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if selected == .profile {
                if let stats = online.stats { profile(stats) }
                else { empty("person.crop.circle", "Guest rides are unranked. Sign up to keep online stats.") }
            } else {
                standings
            }
            if selected != .voice && selected != .blocked {
                HStack {
                    Text("Only signed-in trainer rides count. Guest and demo rides are unranked.")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    IconButton(icon: "arrow.clockwise", label: "Refresh rankings", size: 30) {
                        Task { await online.refresh(world: world) }
                    }.disabled(online.refreshing)
                }
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            .task(id: world) { await online.refresh(world: world) }
    }

    private var standings: some View {
        let sprint = selected == .sprint
        let rows = (sprint ? online.leaders?.sprint : online.leaders?.distance) ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Label(sprint ? world.name + " · 200 m sprint" : "All worlds · Total distance",
                  systemImage: sprint ? "tshirt.fill" : "globe")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(sprint ? Paint.mint : .white)
            if rows.isEmpty {
                empty("flag.checkered", sprint ? "No recorded sprints yet. The gate opens at 250 m each lap." : "No ranked rides yet.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.prefix(25).enumerated()), id: \.offset) { index, item in
                            HStack {
                                Text("\(index + 1)").digits(13).frame(width: 22)
                                    .foregroundStyle(index == 0 ? Paint.mint : Paint.dim)
                                Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(sprint ? String(format: "%.2f s", item.value) : String(format: "%.1f km", item.value / 1000))
                                    .digits(14)
                            }.frame(height: 32)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func profile(_ stats: OnlineStats) -> some View {
        let items = [
            ("DISTANCE", String(format: "%.1f km", stats.meters / 1000)),
            ("ASCENT", String(format: "%.0f m", stats.ascent)),
            ("RIDES", String(stats.rides)), ("WINS", String(stats.wins)),
            ("DISTANCE RANK", rank(stats.distanceRank)),
            world.track == nil ? ("SPRINT RANK", rank(stats.sprintRank)) : ("RIDE TIME", String(format: "%.1f h", stats.seconds / 3600))
        ]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(items, id: \.0) { item in
                VStack(spacing: 4) {
                    Text(item.0).captionStyle()
                    Text(item.1).digits(18)
                }.frame(maxWidth: .infinity).frame(height: 59).tile()
            }
        }.frame(maxHeight: .infinity)
    }

    private func rank(_ value: Int?) -> String {
        guard let value, value > 0 else { return "–" }
        return "#\(value)"
    }

    private func empty(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 25)).foregroundStyle(Paint.mint)
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Paint.dim)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 15).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A compact course banner, drawn locally so opening this pane stays offline.
private struct OnlineRoute: View {
    let world: RideWorld
    var body: some View {
        let color = RiderKit.color(world.accent)
        return ZStack(alignment: .leading) {
            LinearGradient(colors: [Paint.ink, color.opacity(0.68)], startPoint: .leading, endPoint: .trailing)
            Canvas { context, size in
                let w = size.width, h = size.height
                context.fill(Path(ellipseIn: CGRect(x: w - 60, y: 11, width: 31, height: 31)), with: .color(.white.opacity(0.72)))
                for i in 0..<2 {
                    let points: [(CGFloat, CGFloat)] = i == 0
                        ? [(0,1),(0.52,0.68),(0.66,0.19),(0.76,0.54),(0.83,0.35),(1,0.7),(1,1)]
                        : [(0,1),(0.54,0.62),(0.72,0.84),(0.92,0.43),(1,0.27),(1,1)]
                    var path = Path()
                    path.addLines(points.map { CGPoint(x: $0.0*w, y: $0.1*h) })
                    context.fill(path, with: .color(Paint.ink.opacity(i == 0 ? 0.4 : 0.76)))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("MULTIPLAYER").captionStyle(color)
                Text(world.name).font(.system(size: 21, weight: .heavy, design: .rounded)).lineLimit(1)
            }.padding(.leading, 14)
        }.frame(height: 75).clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Paint.line))
    }
}

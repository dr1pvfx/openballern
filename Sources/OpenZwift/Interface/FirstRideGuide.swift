import SwiftUI

/// Keep route and input choices local until the rider explicitly starts.
struct FirstRidePlan {
    enum Step: Int, CaseIterable {
        case devices, route, ride
        var title: String {
            switch self {
            case .devices: "Pair"
            case .route: "Route"
            case .ride: "Ride"
            }
        }
    }

    var step: Step = .devices
    var world: RideWorld = .dunes
    var input: RideInput = .bluetooth

    @MainActor static func shouldOffer(in game: Game) -> Bool {
        game.preview && game.panel == .setup && game.result == nil && game.recoveredRides.isEmpty &&
        game.mode == .free && game.world.track == nil && game.library.rider.hasSeenFirstRide != true &&
        !game.library.history.contains { $0.riderID == game.library.active }
    }

    @MainActor static func skip(in game: Game) {
        game.devices.stopScan()
        var rider = game.library.rider
        guard rider.hasSeenFirstRide != true else { return }
        rider.hasSeenFirstRide = true
        game.saveRider(rider)
    }

    @MainActor func ready(in game: Game) -> Bool {
        switch input {
        case .bluetooth: game.devices.trainerName != nil && game.devices.canControl
        case .demo: game.allowsDemoRides
        }
    }

    @MainActor func start(in game: Game) {
        guard step == .ride, game.panel == .setup, game.preview, game.result == nil,
              game.world.track == nil, world.track == nil, ready(in: game) else { return }
        // Both worlds are built-in loops. Save the choice and guide state together.
        var rider = game.library.rider
        rider.preferredWorld = world
        rider.hasSeenFirstRide = true
        guard game.saveRider(rider) else { return }
        game.mode = .free
        game.startFreeERG = false
        game.source = input
        game.start()
    }
}

struct FirstRideGuide: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    @ObservedObject var online: Multiplayer
    @State var plan = FirstRidePlan()
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Brand()
                Spacer()
                ForEach(FirstRidePlan.Step.allCases, id: \.self) { step in
                    let current = step == plan.step
                    let done = step.rawValue < plan.step.rawValue && (step != .devices || plan.ready(in: game))
                    if step != .devices {
                        Rectangle().fill(done || current ? Paint.mint : Paint.line).frame(width: 26, height: 2)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: done ? "checkmark.circle.fill" : "\(step.rawValue + 1).circle.fill")
                            .font(.system(size: 21))
                        Text(step == .devices && done && plan.input == .demo ? "Demo" : step.title).font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(current ? .white : done ? Paint.mint : Paint.dim)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Step \(step.rawValue + 1) of 3, \(step.title)")
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
                Spacer()
                Button("Skip guide") {
                    FirstRidePlan.skip(in: game)
                    dismiss()
                }.buttonStyle(Press(small: true))
            }
            Group {
                switch plan.step {
                case .devices:
                    VStack(spacing: 16) {
                        WorldBanner(world: plan.world, title: "Your first ride", detail: "Connect your bike, pick a route and ride at your own pace.", height: 116)
                        DevicesPane(game: game, devices: devices, guided: true)
                    }
                case .route:
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Choose your route").font(.system(size: 26, weight: .heavy, design: .rounded))
                        Text("Start with Suncrest Dunes for a short, gentle loop. You can finish at any time.")
                            .foregroundStyle(Paint.dim)
                        WorldGrid(current: plan.world) { plan.world = $0 }.padding(.top, 8)
                    }
                case .ride:
                    review
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack(spacing: 14) {
                if plan.step != .devices {
                    Button("Back") { plan.step = plan.step == .ride ? .route : .devices }
                        .buttonStyle(Press())
                }
                switch plan.step {
                case .devices:
                    if game.allowsDemoRides {
                        Button("Try with simulated power") { choose(.demo) }.buttonStyle(Press())
                    } else {
                        Text("Pairing reads sensors only. Control starts when you start riding.")
                            .foregroundStyle(Paint.dim)
                    }
                    Spacer()
                    Button(devices.canControl ? "Choose route" : "Browse routes") { choose(.bluetooth) }
                        .buttonStyle(Press(accent: devices.canControl))
                case .route:
                    Text("\(plan.world.name)  ·  \(plan.world.distanceLabel)  ·  \(plan.world.ascent) m ascent")
                        .fontWeight(.semibold)
                    Spacer()
                    Button("Review ride") { plan.step = .ride }.buttonStyle(Press(accent: true))
                case .ride:
                    Spacer()
                    if plan.ready(in: game) {
                        Button { plan.start(in: game) } label: {
                            Label(plan.input == .demo ? "Start demo" : "Start free ride", systemImage: "play.fill")
                        }.buttonStyle(Press(accent: true))
                    } else {
                        Text("Connect a trainer to start.").foregroundStyle(Paint.dim)
                        Button("Pair trainer") { plan.step = .devices }.buttonStyle(Press(accent: true))
                    }
                }
            }.frame(height: 44)
        }
        .font(.system(size: 15, weight: .medium))
        .padding(24).frame(width: 828, height: 610).glass(25)
        .onAppear {
            if let preferred = game.library.rider.preferredWorld, preferred.track == nil {
                plan.world = preferred
            }
        }
    }

    private func choose(_ input: RideInput) {
        devices.stopScan()
        plan.input = input
        plan.step = .route
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorldBanner(world: plan.world, title: plan.world.name, detail: "Free ride  ·  \(plan.world.distanceLabel) per lap  ·  \(plan.world.ascent) m ascent", height: 168)
            HStack(spacing: 18) {
                Label(plan.input == .demo ? "Simulated power" : devices.trainerName ?? "Trainer needed",
                      systemImage: "bicycle").lineLimit(1)
                Spacer()
                if online.identity?.guest == true {
                    Toggle("Ride online", isOn: $online.guestOnline).toggleStyle(.switch).fixedSize()
                } else if online.signedIn {
                    FriendSharing(online: online)
                } else {
                    Label("Offline", systemImage: "person.fill")
                }
            }.padding(14).tile()
            if plan.input == .demo {
                hint("play.circle.fill", "The demo pedals for you. It won’t save a ride or change your FTP.")
                hint("flag.fill", "Use Finish ride when you’re done. Pair a trainer in Devices for a recorded ride.")
            } else {
                hint("gauge.with.dots.needle.50percent", "Pedal steadily above 45 rpm to start. Use − and + to shift gears.")
                hint("stop.circle.fill", "If resistance feels too high, stop pedaling. Choose End & release to finish.")
            }
            hint("person.crop.circle", "You can change your weight, height and FTP under Profile → Riders.")
        }
    }

    private func hint(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Paint.mint).frame(width: 24)
            Text(text)
        }
    }
}

struct WorldBanner: View {
    let world: RideWorld
    let title: String
    let detail: String
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 32, weight: .black, design: .rounded))
            Text(detail)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
            .background {
                GeometryReader { geo in
                    if let image = WorldPicker.pictures[world] {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: height)
                    }
                }
                LinearGradient(colors: [Paint.ink, Paint.ink.opacity(0.82), .clear],
                               startPoint: .leading, endPoint: .trailing)
            }.clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

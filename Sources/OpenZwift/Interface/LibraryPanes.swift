import SwiftUI

struct Profiles: View {
    @ObservedObject var game: Game
    @State private var draft = Rider()
    @State private var ftpText = ""
    @State private var measurements = BodyDraft(Rider())
    private var watts: Int? { FTPValue.parse(ftpText) }
    private var ready: Bool {
        watts != nil && draft.valid && measurements.message == nil && (game.preview || draft.id == game.library.active)
    }

    private func select(_ rider: Rider) {
        draft = rider
        ftpText = String(rider.ftp)
        measurements = BodyDraft(rider)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("RIDERS").captionStyle()
                    Spacer()
                    Button("New rider") { select(Rider(name: "")) }.buttonStyle(Press(small: true))
                }
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(game.library.riders) { rider in
                            Button { select(rider) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "tshirt.fill").font(.title2).foregroundStyle((rider.kit ?? .standard).jerseyColor)
                                    Text(rider.name).fontWeight(.bold).lineLimit(1)
                                    Spacer()
                                    if rider.id == game.library.active { Text("ACTIVE").captionStyle(Paint.mint) }
                                }.padding(12).tile(rider.id == draft.id)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Menu("Weekly goal · \(draft.weeklyMinutes ?? 90) min") {
                    Text("How many 30-minute rides fit your week?")
                    ForEach(1...7, id:\.self) { days in
                        Button("\(days) × 30 min · \(days * 30) min/week") { draft.weeklyMinutes = days * 30 }
                    }
                }.help("Start with half-hour rides. Adjust in five-minute steps under Career → Missions.")
                FTPEstimateMenu(text:$ftpText, weight:measurements.kg)
                TrainingAppsButton(game: game).disabled(draft.id != game.library.active)
                if let preview = RideSetupPreview(draft, source: game.source, body: measurements) {
                    HStack {
                        Text(String(format: "System %.2f kg", preview.model.mass)).help(preview.weightHelp)
                        Spacer()
                        Text(String(format: "CdA %.4f m²", preview.stillAirCdA)).help(preview.dragHelp)
                    }.digits(13).foregroundStyle(Paint.mint)
                }
            }.frame(width: 264)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DISPLAY NAME").captionStyle()
                        TextField("Rider name", text: $draft.name).fieldStyle()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("FTP  /  W").captionStyle()
                        TextField("40–600", text: $ftpText).fieldStyle().accessibilityLabel("FTP in watts")
                            .help("Functional threshold power sets your zones and scales workouts. Use an estimate or take a ramp test in Ride setup.")
                    }.frame(width: 120)
                }
                BodyEditor(draft: $measurements, compact: true)
                Spacer(minLength: 0)
                HStack {
                    if !game.preview && draft.id != game.library.active {
                        Text("Finish your ride to switch riders.").foregroundStyle(Paint.dim)
                    } else if watts == nil {
                        Text("Enter FTP as whole watts from 40 to 600.").foregroundStyle(Paint.gold)
                    } else if !draft.valid {
                        Text("Use a name up to 30 characters.").foregroundStyle(Paint.gold)
                    } else if let watts, let kg = measurements.kg {
                        Text(FTPValue.relative(watts, kg: kg)).digits(18).foregroundStyle(Paint.mint)
                            .help("FTP divided by rider weight. The bike counts toward system weight only.")
                    }
                    Spacer()
                    Button("Save and use") {
                        guard let watts, measurements.apply(to: &draft) else { return }
                        draft.ftp = watts
                        let switching = draft.id != game.library.active
                        if game.saveRider(draft) {
                            game.panel = switching && game.online.hasLogin ? .welcome : .setup
                        }
                    }.buttonStyle(Press(accent: true, small: true)).disabled(!ready)
                }.font(.system(size: 12))
            }.padding(15).tile()
        }.frame(width: 780, height: 365).font(.system(size: 14)).onAppear { select(game.library.rider) }
    }
}

private struct ShareRide: View {
    let game: Game
    let ride: RideSummary
    var small = false
    @ObservedObject var uploads: StravaAutoUpload
    @State private var showConnections = false

    var body: some View {
        Menu {
            Button("Connected apps…") { showConnections = true }
            Button("Strava on this device…") { game.exportRide = ride }
        } label: {
            HStack(spacing: 5) {
                Text("Share")
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.system(size: small ? 13 : 15, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 12).frame(height: small ? 33 : 44)
            .background(small ? Paint.orange : Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(uploads.running.contains(ride.id))
        .help("Share with connected apps or use personal Strava and FIT export options")
        .sheet(isPresented: $showConnections) {
            VStack(spacing: 0) {
                RideMenuControls(game: game)
                ConnectionsPane(ride: ride, online: game.online)
            }.background(Paint.panel)
        }
    }
}

private struct GarminExport: View {
    let game: Game
    let ride: RideSummary
    var small = false

    var body: some View {
        if ride.exportKind == .realLife {
            HStack(spacing:3) {
                Button { game.garmin(ride) } label: {
                    Label("Garmin",systemImage:"map.fill")
                }.buttonStyle(Press(small:small))
                    .help("Reveal the virtual cycling FIT with your simulated route and open Garmin Connect Import Data")
                Menu {
                    Button("Virtual cycling with a map") { game.garmin(ride) }
                    Button("Virtual cycling without a map") { game.garmin(ride,kind:.virtual) }
                } label: {
                    Image(systemName:"chevron.down").font(.caption.bold()).frame(width:24,height:small ? 33 : 44).tile()
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Garmin export options")
            }
        } else {
            Button("Garmin") { game.garmin(ride) }.buttonStyle(Press(small:small))
                .help("Reveal the FIT file and open Garmin Connect Import Data")
        }
    }
}

struct History: View {
    @ObservedObject var game: Game
    var body: some View {
        let rides = game.library.history.filter { $0.riderID == game.library.active }
        let resumable = game.resumableWorkout
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Ride history").font(.system(size: 23, weight: .bold))
                TrainingAppsButton(game: game)
                Spacer()
                Text((rides.count == 1 ? "1 ride" : "\(rides.count) rides") + "  ·  " + String(format: "%.1f km", rides.reduce(0) { $0 + $1.distance } / 1000))
                    .digits(17).foregroundStyle(Paint.mint)
            }
            if rides.isEmpty && game.recoveredRides.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "flag.checkered").font(.largeTitle).foregroundStyle(Paint.mint)
                    Text("No recorded rides for this rider yet.").font(.headline)
                    Text("Finish a Bluetooth ride to save it here.").foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !game.recoveredRides.isEmpty {
                            Label("Interrupted rides", systemImage: "arrow.counterclockwise.circle")
                                .font(.headline).foregroundStyle(Paint.mint)
                            ForEach(game.recoveredRides) { item in RecoveredRideRow(game: game, item: item) }
                        }
                        ForEach(rides) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    let mapped = item.exportKind == .realLife
                                    Text(mapped ? item.courseName : item.title).font(.headline).lineLimit(1)
                                    Text(item.date.formatted(date: .abbreviated, time: .shortened) + "  ·  " + (mapped ? item.title : item.courseName))
                                        .foregroundStyle(Paint.dim)
                                    StravaProgress(uploads: game.stravaUploads, ride: item)
                                    if let resumable, resumable.id == item.id {
                                        ResumeWorkoutButton(game: game, workout: resumable)
                                    }
                                }
                                Spacer()
                                Text(durationText(item.duration)).digits(15)
                                Text(String(format: "%.2f km", item.distance / 1000)).digits(15).frame(width: 100)
                                Text("\(item.average) W").digits(15).frame(width: 69)
                                ShareRide(game: game, ride: item, small: true, uploads: game.stravaUploads)
                                GarminExport(game:game,ride:item,small:true)
                                Button("CSV") { exportCSV(item) }
                                    .buttonStyle(Press(small: true))
                            }.padding(14).tile()
                        }
                    }
                }
            }
        }
    }
}

private struct ResumeWorkoutButton: View {
    let game: Game
    let workout: ArchivedWorkout
    @State private var confirming = false

    var body: some View {
        Button("Resume workout…") { confirming = true }
            .buttonStyle(Press(accent: true, small: true))
            .alert("Resume \(workout.summary.title)?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Resume workout") { game.resumeArchivedWorkout(workout) }
            } message: {
                Text("Open paused at \(durationText(workout.summary.duration)) using the saved samples and current plan. Finishing replaces this local ride. Previous uploads stay unchanged.")
            }
    }
}

private struct RecoveredRideRow: View {
    @ObservedObject var game: Game
    let item: RideRecovery.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.header.courseName + " · " + item.header.title).font(.headline).lineLimit(1)
                    Text(item.header.rider.name + " · " +
                         item.header.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(Paint.dim)
                }
                Spacer()
                Text(durationText(item.duration)).digits(15)
                Text(String(format: "%.2f km", item.state.distance / 1000)).digits(15)
            }
            HStack {
                Button("Save FIT…") { game.exportRecoveredFIT(item) }
                    .buttonStyle(Press(small: true))
                    .help("Save a standalone FIT with recorded sensors and available route data")
                Spacer()
                Button("Save to History") { game.saveRecoveredRide(item.id) }
                    .buttonStyle(Press(small: true))
                Button("Save & share to Strava") { game.saveRecoveredRide(item.id, share: true) }
                    .buttonStyle(Press(small: true))
                if item.canContinue {
                    Button("Continue ride") { game.resumeRecoveredRide(item) }
                        .buttonStyle(Press(accent: true, small: true))
                        .disabled(!game.preview)
                }
            }
        }.padding(14).tile()
    }
}

private struct StravaShortcut: View {
    let game: Game
    let ride: RideSummary
    @ObservedObject var uploads: StravaAutoUpload

    var body: some View {
        switch uploads.updates[ride.id] {
        case .sending, .processing, .uploaded:
            EmptyView()
        case nil, .failed, .unavailable, .noMap:
            HStack(spacing: 12) {
                ManualStravaButton(ride: ride) { game.problem = $0 }
                    .disabled(uploads.running.contains(ride.id))
                    .fixedSize()
                Text(ride.exportKind == .realLife
                     ? "Choose the file with “-map” and set visibility to “Only You”."
                     : "Choose the map-free FIT on Strava.")
                    .font(.system(size: 13)).foregroundStyle(Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FinishView: View {
    @ObservedObject var game: Game
    let result: RideSummary

    var body: some View {
        HStack(spacing: 14) {
            summary
            if let rewards = game.rewards { RewardPanel(game: game, rewards: rewards) }
        }
    }

    private var summary: some View {
        let saved = game.library.history.contains { $0.id == result.id }
        return VStack(spacing: game.ride.mode.isTest ? 13 : 22) {
            HStack {
                Brand()
                Spacer()
                Text(result.input.uppercased()).captionStyle(Paint.mint)
            }
            VStack(spacing: 7) {
                Image(systemName: "flag.checkered").font(.system(size: 35)).foregroundStyle(Paint.orange)
                Text(game.ride.routeComplete ? "Route complete" : result.title).font(.system(size: 28, weight: .heavy, design: .rounded)).lineLimit(1)
                Text(result.courseName + "  ·  " + game.ride.rider.name).foregroundStyle(Paint.dim).lineLimit(2)
            }
            if let time = result.bestSprint {
                Label(String(format: "Best 200 m sprint  ·  %.2f s", time), systemImage: "flag.checkered")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Paint.mint)
            }
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    item("DISTANCE", String(format: "%.2f km", result.distance / 1000))
                    item("TIME", durationText(result.duration))
                    item("CLIMB", "\(Int(result.ascent)) m")
                }
                HStack(spacing: 12) {
                    item("AVG POWER", "\(result.average) W")
                    item("PEAK POWER", "\(result.peak) W")
                    item("WORK", "\(result.kilojoules) kJ")
                    item("EST. CALORIES", "\(result.estimatedCalories) kcal")
                }
            }
            if game.ride.source == .bluetooth {
                if game.previewOnly {
                    Text("Simulated trainer ride  ·  Offline preview").foregroundStyle(Paint.dim)
                } else {
                    VStack(spacing: 4) {
                        ReleaseLabel(devices: game.devices)
                        StravaProgress(uploads: game.stravaUploads, ride: result)
                        if saved {
                            StravaShortcut(game: game, ride: result, uploads: game.stravaUploads)
                        }
                    }
                }
            }
            if game.ride.mode.isTest {
                testReview
            } else if game.ride.source == .demo {
                Text("Demo ride · Your profile and history are unchanged.").foregroundStyle(Paint.dim)
            }
            HStack {
                if saved {
                    ShareRide(game: game, ride: result, uploads: game.stravaUploads)
                    GarminExport(game:game,ride:result)
                    Button("CSV") { exportCSV(result) }
                        .buttonStyle(Press())
                } else if game.ride.source == .bluetooth && !game.ride.points.isEmpty {
                    Button("Save FIT…") { game.exportFIT(result, from: game.ride) }.buttonStyle(Press())
                }
                if game.rewards == nil {
                    Button("Career") { game.openCareer() }.buttonStyle(Press())
                }
                Spacer()
                Button("New ride") { game.changeRide() }.buttonStyle(Press(accent: true))
            }
        }.padding(28).frame(width: 580).glass(22)
    }

    @ViewBuilder private var testReview: some View {
        let ride = game.ride
        if let estimate = result.ftp, ride.source == .bluetooth, result.input == RideInput.bluetooth.rawValue {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("FTP at start  \(ride.rider.ftp) W").digits(14).foregroundStyle(Paint.dim)
                        Image(systemName: "arrow.right").font(.caption.bold()).foregroundStyle(Paint.dim)
                        Text("Estimate  \(estimate) W").digits(19).foregroundStyle(Paint.mint)
                    }
                    Text(ride.ftpResultNote + "  ·  " + FTPValue.relative(estimate, kg: ride.rider.weight))
                        .font(.system(size: 13)).foregroundStyle(Paint.dim)
                }
                Spacer(minLength: 0)
                if game.result?.id != result.id || result.riderID != game.library.active || result.riderID != ride.rider.id {
                    Text("Rider or test changed").foregroundStyle(Paint.gold)
                } else if !FTPValue.limits.contains(estimate) {
                    Text("Outside 40–600 W").foregroundStyle(Paint.gold)
                } else if game.library.rider.ftp == estimate {
                    Label(ride.rider.ftp == estimate ? "Already current" : "Applied", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Paint.mint)
                } else {
                    Button("Apply FTP") {
                        guard game.result?.id == result.id else { return }
                        game.applyFTP()
                    }.buttonStyle(Press(accent: true, small: true))
                        .help("Use \(estimate) W for \(ride.rider.name)’s future rides")
                }
            }.font(.system(size: 13, weight: .semibold)).padding(12).tile()
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("No FTP estimate").font(.headline)
                Text(ride.ftpResultNote).font(.system(size: 13)).foregroundStyle(Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12).tile()
        }
    }

    private func item(_ label: String, _ value: String) -> some View {
        VStack(spacing: 6) {
            Text(label).captionStyle()
            Text(value).digits(21).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity).padding(.vertical, 14).tile()
    }
}

struct ReleaseLabel: View {
    @ObservedObject var devices: BikeDevices
    var body: some View {
        if devices.releasing {
            HStack {
                ProgressView().controlSize(.small)
                Text("Waiting for the trainer to release…")
            }
        } else if devices.resetAcknowledged {
            Label("Trainer acknowledged reset", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Paint.mint)
        } else {
            Label("Trainer reset unconfirmed · " + devices.controlStatus, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.yellow).lineLimit(2)
        }
    }
}


@MainActor private func exportCSV(_ item: RideSummary) {
    #if os(macOS)
    NSWorkspace.shared.activateFileViewerSelecting([Library.csvURL(item)])
    #else
    iPadFiles.share(Library.csvURL(item))
    #endif
}

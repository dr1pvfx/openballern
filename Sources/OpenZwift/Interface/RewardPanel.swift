import SwiftUI

struct RiderHUD: View {
    @ObservedObject var game: Game
    private var ride: Ride { game.ride }
    private var p: Progression { game.progress }
    private var base: Int {
        ride.source == .bluetooth ? Progression.baseXP(seconds: Int(ride.elapsed), distance: ride.distance, ascent: ride.ascent) + ride.traffic.xp : 0
    }

    var body: some View {
        Button { game.openCareer() } label: {
            HStack(spacing: 10) {
                RankShield(level: p.level, size: 41)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(ride.rider.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        if let badge = p.featured(for: game.library.rider) {
                            Image(systemName: badge.icon).foregroundStyle(Paint.gold)
                        }
                        Spacer(minLength: 0)
                        Text(ride.source == .demo ? "Career" : "+\(base) XP").digits(13).foregroundStyle(Paint.gold)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.dim)
                    }
                    XPBar(fraction: p.fraction(adding: ride.source == .bluetooth ? ride.distance : 0)).scaleEffect(y: 0.65)
                    if let lost = ride.windbreakWatts {
                        Label(String(format: "Windbreak · %.0f W lost", lost), systemImage: "parachute")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.gold)
                    } else {
                        Text("\(game.inputLabel)  ·  \(ride.rider.ftp) W FTP")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                    }
                }
            }.padding(.horizontal, 14).frame(width: 262, height: 92).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help("Career  ·  P     Garage  ·  G\nLevels follow saved ride distance. XP includes badge and mission bonuses.")
    }
}

struct MissionHUD: View {
    let goal: Progression.Challenge
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: goal.earned ? "checkmark.circle.fill" : goal.icon).foregroundStyle(Paint.mint)
                Text(goal.name).font(.system(size: 13, weight: .bold))
                Spacer(minLength: 0)
                Text(goal.progressText).digits(12).foregroundStyle(Paint.dim)
            }.lineLimit(1).minimumScaleFactor(0.8)
            XPBar(fraction: goal.progress, tint: Paint.mint)
        }.padding(13).frame(width: 262).ridePanel()
            .help(goal.detail + "  ·  Riding days and completed workouts update at the finish.")
    }
}

struct RewardPanel: View {
    @ObservedObject var game: Game
    let rewards: RideRewards
    private var p: Progression { game.progress }
    private var levelUp: Bool { p.level > rewards.oldLevel }
    @State private var entered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 15) {
            HStack(spacing: 14) {
                RankShield(level: p.level, size: 62)
                    .scaleEffect(entered || reduceMotion ? 1 : 0.76)
                VStack(alignment: .leading, spacing: 2) {
                    Text(levelUp ? "LEVEL UP!" : "RIDE REWARDS").captionStyle(Paint.gold)
                    Text("+\(rewards.total) XP").digits(29)
                }
                Spacer()
            }
            VStack(spacing: 7) {
                XPBar(fraction: entered || reduceMotion ? p.fraction() : 0)
                HStack {
                    Text(p.title).fontWeight(.bold)
                    Spacer()
                    Text(p.nextLevelText).foregroundStyle(Paint.dim)
                }.font(.system(size: 12))
            }
            HStack {
                category("RIDE", rewards.rideXP)
                Spacer()
                category("BADGES", rewards.badgeXP)
                Spacer()
                category("MISSIONS", rewards.missionXP)
            }.padding(12).tile()
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if let result = game.result, result.trafficXP > 0 {
                        let count = result.trafficReports ?? 0
                        forItems(["\(count) \(count == 1 ? "report" : "reports")  ·  +\(result.trafficXP) XP"],
                                 "Traffic · Ride XP", "car.fill", Paint.mint)
                    }
                    forItems(rewards.unlocks, "New in Garage", "tshirt.fill", Paint.mint)
                    ForEach(rewards.badges + rewards.missions) { badge in
                        HStack(spacing: 10) {
                            Medal(badge: badge, size: 37)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(badge.period == "Lifetime" ? "NEW BADGE" : "MISSION COMPLETE").captionStyle(Paint.gold)
                                Text(badge.name).fontWeight(.semibold)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    forItems(rewards.records, "Personal best", "trophy.fill", Paint.gold)
                    if rewards.badges.isEmpty && rewards.missions.isEmpty && rewards.records.isEmpty && rewards.unlocks.isEmpty {
                        if let next = p.badges.filter({ !$0.earned }).max(by: { $0.progress < $1.progress }) {
                            Text("NEXT BADGE").captionStyle()
                            HStack {
                                Medal(badge: next, size: 40)
                                VStack(alignment: .leading) {
                                    Text(next.name).fontWeight(.bold)
                                    Text(next.progressText).foregroundStyle(Paint.dim)
                                }
                            }
                            Text(next.detail).foregroundStyle(Paint.dim)
                        } else { Label("All badges collected!", systemImage: "trophy.fill").foregroundStyle(Paint.gold) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 1)
            }
            HStack(spacing: 9) {
                Button("Career") { game.openCareer() }.buttonStyle(Press(small: true))
                Button { game.openCareer(.garage) } label: {
                    Label("Garage", systemImage: "tshirt.fill")
                }.buttonStyle(Press(accent: !rewards.unlocks.isEmpty, small: true))
            }
        }.padding(20).frame(width: 304, height: 492).glass(22)
            .onAppear { withAnimation(.spring(duration: 0.55, bounce: 0.23)) { entered = true } }
    }

    private func category(_ name: String, _ amount: Int) -> some View {
        VStack(spacing: 3) {
            Text(name).captionStyle()
            Text("+\(amount)").digits(18)
        }
    }

    private func forItems(_ items: [String], _ label: String, _ icon: String, _ color: Color) -> some View {
        ForEach(items, id: \.self) { item in
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(color).font(.system(size: 19))
                    .frame(width: 37, height: 37).background(color.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.uppercased()).captionStyle(color)
                    Text(item).fontWeight(.semibold)
                }
            }
        }
    }
}

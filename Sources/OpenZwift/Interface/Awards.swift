import SwiftUI

struct Medal: View {
    let badge: Progression.Badge
    let size: CGFloat
    var tint: Color {
        switch badge.id.split(separator: ".").first {
        case "km": return Paint.mint
        case "hours": return Paint.gold
        case "climb", "winter": return .cyan
        case "weeks": return Paint.pink
        case "rides": return Paint.orange
        default: return Paint.iris
        }
    }

    var body: some View {
        let color = badge.earned ? tint : Paint.dim.opacity(0.5)
        ZStack {
            Circle().fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.04)],
                                          startPoint: .top, endPoint: .bottom))
            if badge.earned {
                Circle().strokeBorder(LinearGradient(colors: [.white, color, color.opacity(0.65), color],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.07 * size)
                Circle().strokeBorder(.white.opacity(0.24), lineWidth: 1.3).padding(size * 0.11)
            } else {
                Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.06 * size)
                Circle().trim(from: 0, to: badge.progress)
                    .stroke(tint, style: .init(lineWidth: size * 0.058, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(size * 0.03)
            }
            Image(systemName: badge.icon).font(.system(size: size * 0.35, weight: .semibold))
                .foregroundStyle(badge.earned ? .white : Paint.dim.opacity(0.72))
            if badge.earned {
                Image(systemName: "star.fill").font(.system(size: size * 0.19, weight: .bold))
                    .foregroundStyle(Paint.gold).padding(size * 0.03)
                    .background(Paint.ink, in: Circle()).offset(y: size * 0.41)
            }
        }.frame(width: size, height: size)
            .shadow(color: color.opacity(badge.earned ? 0.18 : 0), radius: size / 10)
            .accessibilityLabel("\(badge.name), \(badge.earned ? "earned" : badge.progressText)")
    }
}

struct BadgeGallery: View {
    @ObservedObject var game: Game
    @State private var selectedID: String?
    private var p: Progression { game.progress }
    private var selected: Progression.Badge {
        p.badges.first { $0.id == selectedID } ?? p.featured(for: game.library.rider) ?? p.badges[0]
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 10) {
                HStack {
                    Text("COLLECTION").captionStyle()
                    Text("\(p.collected.count) / \(p.badges.count)").digits(15)
                    Spacer()
                    Text("\(p.badgeXP) XP").digits(15).foregroundStyle(Paint.gold)
                }.frame(height: 22)
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<((p.badges.count + 4) / 5), id: \.self) { row in
                        GridRow {
                            ForEach(p.badges.dropFirst(row * 5).prefix(5)) { badge in
                                Button { selectedID = badge.id } label: {
                                    Medal(badge: badge, size: 49).frame(width: 96, height: 65)
                                        .tile(selected.id == badge.id)
                                }.buttonStyle(.plain).help("\(badge.name)  ·  \(badge.detail)  \(badge.progressText)")
                            }
                        }
                    }
                }
            }.frame(width: 520)
            details.frame(width: 244, height: 392).tile()
        }
    }

    private var details: some View {
        let item = selected
        let isFeatured = item.id == game.library.rider.featuredBadgeID
        return VStack(spacing: 12) {
            HStack {
                Text(item.earned ? "EARNED" : "IN PROGRESS").captionStyle(item.earned ? Paint.mint : Paint.dim)
                Spacer()
                Text("+\(item.xp) XP").digits(15).foregroundStyle(Paint.gold)
            }
            Spacer(minLength: 0)
            Medal(badge: item, size: 106)
            Text(item.name).font(.system(size: 20, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
            Text(item.detail).foregroundStyle(Paint.dim).multilineTextAlignment(.center)
                .font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 1)
            XPBar(fraction: item.progress, tint: Paint.mint)
            Text(item.progressText).digits(14)
            if item.earned {
                Button {
                    var rider = game.library.rider
                    rider.featuredBadgeID = isFeatured ? nil : item.id
                    game.saveRider(rider)
                } label: {
                    Label(isFeatured ? "Unpin badge" : "Pin to profile", systemImage: isFeatured ? "pin.slash" : "pin.fill")
                }.buttonStyle(Press(accent: !isFeatured, small: true))
            } else {
                Label("Earn to feature on profile", systemImage: "lock.fill").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Paint.dim).frame(height: 33)
            }
        }.padding(17)
    }
}

struct Missions: View {
    @ObservedObject var game: Game
    private var rider: Rider { game.library.rider }
    private var goal: Int { rider.weeklyMinutes ?? 90 }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(Paint.mint)
                Text("Weekly goal").fontWeight(.bold)
                IconButton(icon: "minus", label: "Decrease by 5 min", size: 32) { setGoal(goal - 5) }
                    .disabled(goal <= 5).opacity(goal <= 5 ? 0.35 : 1)
                Text("\(goal) min").digits(15).frame(width: 79)
                IconButton(icon: "plus", label: "Increase by 5 min", size: 32) { setGoal(goal + 5) }
                    .disabled(goal >= 10080)
                Spacer()
                Text("Track one mission on your ride HUD.").foregroundStyle(Paint.dim)
            }.frame(height: 34)
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(0..<2) { row in
                    GridRow {
                        ForEach(game.progress.challenges.dropFirst(row * 3).prefix(3)) { mission in
                            card(mission)
                        }
                    }
                }
            }
            HStack {
                Text("Weekly missions reset on Monday. Monthly missions reset on the 1st.").foregroundStyle(Paint.dim)
                Spacer()
                Text("\(game.progress.challengeXP) XP earned").digits(14).foregroundStyle(Paint.gold)
            }.frame(height: 18)
        }
    }

    private func setGoal(_ value: Int) {
        var updated = rider
        updated.weeklyMinutes = max(5, min(10080, value))
        game.saveRider(updated)
    }

    private func card(_ mission: Progression.Challenge) -> some View {
        let tracked = rider.trackedChallengeID == mission.id
        let color = mission.earned ? Paint.mint : (mission.period == "Weekly" ? Color.cyan : Paint.iris)
        return Button {
            var updated = rider
            updated.trackedChallengeID = tracked ? nil : mission.id
            game.saveRider(updated)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: mission.earned ? "checkmark.seal.fill" : mission.icon)
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(color)
                    Text(mission.earned ? "COMPLETE" : mission.period.uppercased()).captionStyle(color)
                    Spacer()
                    if mission.xp > 0 { Text("+\(mission.xp) XP").digits(14).foregroundStyle(Paint.gold) }
                    else { Text("Personal").font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim) }
                }.frame(height: 21)
                Text(mission.name).font(.system(size: 17, weight: .bold, design: .rounded))
                Text(mission.detail).foregroundStyle(Paint.dim).font(.system(size: 13, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                XPBar(fraction: mission.progress, tint: color)
                HStack {
                    Text(mission.progressText).digits(14)
                    Spacer()
                    Label(tracked ? "Tracking" : "Track", systemImage: tracked ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(tracked ? Paint.orange : Paint.dim)
                }
            }.padding(14).frame(width: 252, height: 152).tile(tracked)
        }.buttonStyle(.plain).help(tracked ? "Remove from HUD" : "Show on HUD")
    }
}

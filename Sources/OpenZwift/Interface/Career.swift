import SwiftUI

extension Paint {
    static let gold = Color(red: 1, green: 0.79, blue: 0.30)
    static let iris = Color(red: 0.68, green: 0.64, blue: 1)
}

struct XPBar: View {
    let fraction: Double
    var tint = Paint.gold
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.13)).overlay(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, fraction)) * proxy.size.width)
            }
        }.frame(height: 7)
    }
}

struct RankShield: View {
    let level: Int
    var size: CGFloat = 56
    var body: some View {
        ZStack {
            Image(systemName: "hexagon.fill").resizable()
                .foregroundStyle(LinearGradient(colors: [.white, Paint.gold, Paint.orange], startPoint: .top, endPoint: .bottom))
            Image(systemName: "hexagon.fill").resizable().padding(size * 0.055)
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.39, green: 0.22, blue: 0.15), Paint.ink],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: -size * 0.055) {
                Image(systemName: "star.fill").font(.system(size: size * 0.16)).foregroundStyle(Paint.gold)
                Text("\(level)").font(.system(size: size * 0.41, weight: .black, design: .rounded).italic())
                    .lineLimit(1).minimumScaleFactor(0.5).frame(width: size * 0.68)
            }.offset(y: -size * 0.025)
        }.frame(width: size * 0.93, height: size)
            .accessibilityElement(children: .ignore).accessibilityLabel("Level \(level)")
    }
}

struct CareerPanel: View {
    @ObservedObject var game: Game
    private var progress: Progression { game.progress }
    private var rider: Rider { game.library.rider }
    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 14) {
                RankShield(level: progress.level)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(rider.name).font(.system(size: 24, weight: .heavy, design: .rounded)).lineLimit(1)
                        if let featured = progress.featured(for: rider) {
                            Image(systemName: featured.icon).font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Paint.gold).help(featured.name)
                        }
                    }
                    Text("LEVEL \(progress.level)  /  \(progress.title.uppercased())").captionStyle(Paint.gold)
                }
                Spacer(minLength: 0)
                VStack(spacing: 7) {
                    HStack {
                        Text("\(progress.xp) XP").digits(15)
                        Spacer()
                        Text(progress.nextLevelText.uppercased()).captionStyle()
                    }
                    XPBar(fraction: progress.fraction())
                }.frame(width: 290).padding(.trailing, 10)
                MenuHelp(title: "Career", tips: Panel.career.tips)
                IconButton(icon: "xmark", label: "Close career", size: 33) { game.close() }
            }.frame(height: 58)
            HStack(spacing: 7) {
                ForEach(CareerTab.allCases, id: \.self) { tab in
                    Button { game.careerTab = tab } label: {
                        Label(tab.rawValue, systemImage: tab.icon)
                            .font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity).frame(height: 40)
                            .foregroundStyle(game.careerTab == tab ? .white : Paint.dim).tile(game.careerTab == tab)
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(game.careerTab == tab ? .isSelected : [])
                }
            }
            Group {
                switch game.careerTab {
                case .overview: Overview(game: game)
                case .badges: BadgeGallery(game: game)
                case .missions: Missions(game: game)
                case .garage: EmptyView() // The studio uses the full window.
                case .stats: Stats(game: game)
                }
            }.frame(width: 780, height: 392)
            HStack(spacing: 10) {
                if game.result != nil {
                    Button { game.close() } label: { Label("Back to results", systemImage: "chevron.left") }
                    Spacer()
                    Button("New ride") { game.changeRide() }.buttonStyle(Press(accent: true, small: true))
                } else {
                    if game.preview {
                        Button { game.open(.riders) } label: { Label("Riders", systemImage: "person.2.fill") }
                    } else {
                        Button(game.usesControl ? "End & release  ·  Esc" : "Finish ride") { game.finish() }
                            .buttonStyle(Press(accent: game.usesControl, small: true))
                    }
                    Button { game.open(.history) } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                    Spacer()
                    if game.preview {
                        Text("Saved on this device").font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                    } else {
                        RideMenuControls(game: game)
                    }
                    Button(game.preview ? "Ride setup" : "Back to ride") {
                        if game.preview { game.open(.setup) } else { game.close() }
                    }.buttonStyle(Press(accent: true, small: true))
                }
            }.buttonStyle(Press(small: true)).frame(height: 39)
        }.padding(.horizontal, 24).padding(.vertical, 21).frame(width: 828, height: 610).glass(25)
    }
}

private struct Overview: View {
    @ObservedObject var game: Game
    private var p: Progression { game.progress }
    private var rider: Rider { game.library.rider }
    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 14) {
                Button { game.careerTab = .missions } label: {
                    week
                }.buttonStyle(.plain).help("Weekly goal and missions")
                leaderboard
            }.frame(width: 452)
            VStack(spacing: 14) {
                Button { game.careerTab = .badges } label: {
                    showcase
                }.buttonStyle(.plain)
                Button { game.careerTab = .garage } label: {
                    locker
                }.buttonStyle(.plain)
            }
        }
    }

    private var week: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("THIS WEEK").captionStyle(.white)
                Spacer()
                Label(p.streak == 0 ? "Start a streak" : "\(p.streak)-week streak", systemImage: "flame.fill")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.gold)
                    .padding(.horizontal, 11).padding(.vertical, 5).background(Paint.ink.opacity(0.82), in: Capsule())
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(p.weeklySeconds / 60)").digits(42)
                Text("/ \(rider.weeklyMinutes ?? 90) min").digits(19).foregroundStyle(.white.opacity(0.85))
                if p.challenges.first?.earned == true {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.mint)
                }
            }.frame(height: 40)
            XPBar(fraction: p.challenges.first?.progress ?? 0, tint: Paint.mint).frame(width: 212)
            Spacer()
            HStack {
                Label(String(format: "%.1f km", p.weeklyDistance / 1000), systemImage: "bicycle")
                Spacer()
                Label("\(Int(p.weeklyAscent)) m", systemImage: "mountain.2.fill")
                Spacer()
                Text("Missions").foregroundStyle(Paint.mint)
                Image(systemName: "chevron.right").foregroundStyle(Paint.mint)
            }.font(.system(size: 14, weight: .bold, design: .rounded))
        }.padding(18).frame(height: 185)
            .background(CoastBanner()).clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Paint.line))
    }

    private var leaderboard: some View {
        let board = LocalStanding.board(in: game.library)
        return VStack(spacing: 8) {
            HStack {
                Text("ON THIS MAC").captionStyle()
                Spacer()
                Text("ALL-TIME XP").captionStyle(Paint.gold)
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(board.enumerated()), id: \.element.id) { index, row in
                        HStack(spacing: 10) {
                            Text("\(index + 1)").digits(14).foregroundStyle(index == 0 ? Paint.gold : Paint.dim)
                                .frame(width: 20)
                            Image(systemName: "tshirt.fill").foregroundStyle((row.rider.kit ?? RiderKit.standard).jerseyColor)
                                .font(.system(size: 17)).shadow(color: .white.opacity(0.25), radius: 2)
                            Text(row.rider.name).fontWeight(.bold).lineLimit(1)
                            Spacer()
                            Text("LV \(row.level)").captionStyle()
                            Text("\(row.xp) XP").digits(14).frame(minWidth: 75, alignment: .trailing)
                        }.padding(.horizontal, 11).frame(height: 38)
                            .background(row.id == rider.id ? Paint.mint.opacity(0.12) : .white.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 8))
                    }
                    if board.count == 1 {
                        Text("Add another local rider in Riders to compare careers.")
                            .foregroundStyle(Paint.dim).padding(.vertical, 9)
                    }
                }
            }
            Text("Earn 1 XP per 30 s, 500 m and 20 m climbed on a trainer ride.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
        }.padding(15).frame(height: 193).tile()
    }

    private var showcase: some View {
        let badge = p.featured(for: rider) ?? p.badges[0]
        return VStack(spacing: 10) {
            HStack {
                Text(badge.earned ? "FEATURED BADGE" : "FIRST BADGE").captionStyle()
                Spacer()
                Text("\(p.collected.count) / \(p.badges.count)").digits(14).foregroundStyle(Paint.gold)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.dim)
            }
            Medal(badge: badge, size: 88)
            Text(badge.name).font(.system(size: 20, weight: .heavy, design: .rounded))
            Text(badge.earned ? "\(p.badgeXP) XP earned from badges" : badge.detail)
                .foregroundStyle(Paint.dim).fontWeight(.medium)
        }.padding(16).frame(maxWidth: .infinity).frame(height: 212)
            .background(RadialGradient(colors: [Paint.gold.opacity(0.11), .clear], center: .center,
                                       startRadius: 12, endRadius: 140)).tile()
    }

    private var locker: some View {
        let kit = rider.kit ?? RiderKit.standard
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("GARAGE").captionStyle()
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.dim)
            }
            HStack(spacing: 12) {
                Image(systemName: "tshirt.fill").foregroundStyle(kit.jerseyColor)
                Image(systemName: "bicycle").foregroundStyle(RiderKit.color(kit.paintRGB))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(kit.jersey.rawValue.capitalized) jersey").font(.headline)
                    Text(kit.bikeName).foregroundStyle(Paint.dim).lineLimit(1).minimumScaleFactor(0.75)
                }.font(.system(size: 13))
            }.font(.system(size: 32, weight: .medium)).shadow(color: .white.opacity(0.10), radius: 3)
            Divider()
            HStack(spacing: 8) {
                if let next = ((p.level + 1)..<(Progression.maxLevel + 1)).first(where: {
                    !RiderKit.unlocks(at: $0).isEmpty
                }), let item = RiderKit.unlocks(at: next).first {
                    Image(systemName: "lock.fill").foregroundStyle(Paint.gold)
                    Text("Level \(next)  ·  \(item)").fontWeight(.bold).lineLimit(1)
                } else {
                    Label("Full collection unlocked", systemImage: "checkmark.seal.fill").foregroundStyle(Paint.mint)
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 166).tile()
    }
}

// Layered coastline illustration in the same palette as the 3D course.
private struct CoastBanner: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 452, y: size.height / 185)
            func ridge(_ color: UInt32, _ points: [(Int,Int)]) {
                var path = Path()
                for (i,p) in points.enumerated() {
                    let pt = CGPoint(x: p.0, y: p.1)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                context.fill(path, with: .color(RiderKit.color(color)))
            }
            context.fill(Path(CGRect(x: 0, y: 0, width: 452, height: 185)), with: .linearGradient(
                Gradient(colors: [RiderKit.color(0x418fae), RiderKit.color(0xffc270)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 122)))
            context.fill(Path(ellipseIn: CGRect(x: 299, y: 44, width: 67, height: 67)), with: .color(RiderKit.color(0xffdf85)))
            ridge(0x637b98, [(180,121),(235,68),(270,91),(290,82),(329,112),(400,72),(452,105),(452,163),(180,163)])
            ridge(0x315069, [(0,122),(250,80),(267,86),(282,99),(311,114),(331,121),(0,136)])
            ridge(0x347e90, [(0,122),(452,122),(452,185),(0,185)])
            ridge(0x80cec3, [(234,122),(410,122),(313,126),(374,129),(249,131),(342,126)])
            ridge(0x1d3f57, [(332,124),(362,111),(389,80),(404,84),(423,67),(452,60),(452,145)])
            ridge(0x102c44, [(0,134),(161,108),(245,122),(292,142),(354,134),(419,98),(452,95),(452,185),(0,185)])
            for (x,y) in [(255,127),(271,136),(389,128),(401,119),(427,118),(445,104)] {
                ridge(0x102c44, [(x-6,y),(x-3,y-11),(x-5,y-11),(x,y-28),(x+5,y-11),(x+3,y-11),(x+6,y)])
            }
        }.overlay(LinearGradient(colors: [RiderKit.color(0x103850),RiderKit.color(0x103850).opacity(0.92), .clear],
                                 startPoint: .leading, endPoint: UnitPoint(x: 0.72, y: 0.5)))
    }
}

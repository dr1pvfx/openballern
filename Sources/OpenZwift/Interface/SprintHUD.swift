import SwiftUI

struct SprintHUD: View {
    @ObservedObject var game: Game
    private var ride: Ride { game.ride }
    private let green = RiderKit.color(RiderPack.jersey)

    var body: some View {
        let start = ride.world.sprintStart
        let end = ride.world.sprintEnd
        let distance = ride.lapDistance
        let since = ride.elapsed - (ride.sprint.finishedAt ?? -.infinity)
        let until = distance < start ? start-distance : ride.world.length-distance+start
        if let began = ride.sprint.startedAt {
            VStack(spacing: 5) {
                HStack {
                    Label("200 M SPRINT", systemImage: "flag.checkered").captionStyle(green)
                    Spacer()
                    Text("\(Int(ceil(end-distance))) m").digits(15)
                }
                let progress = min(1, max(0, (distance-start)/(end-start)))
                GeometryReader { proxy in
                    Capsule().fill(Paint.line)
                    Capsule().fill(green).frame(width: proxy.size.width * progress)
                }.frame(height: 5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sprint progress")
                .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
                HStack {
                    Text(String(format: "%.1f s", ride.elapsed-began)).digits(22)
                    Spacer()
                    Text(ride.target != nil ? "Keep ERG target" : "To the line").foregroundStyle(Paint.dim)
                }
            }.padding(.horizontal,14).padding(.vertical,10).frame(width:262).ridePanel()
        } else if let last = ride.sprint.last, since < 9 {
            row(game.green ? "Green jersey" : "Sprint time", "tshirt.fill", String(format:"%.2f s",last))
        } else if until <= 150 {
            row("Sprint ahead","flag.checkered","\(Int(ceil(until))) m")
        } else if ride.assistance != .draft, !game.online.riding, game.green, let record = ride.sprint.best {
            row(ride.source == .demo ? "Demo best" : "Sprint PB","tshirt.fill",String(format:"%.2f s",record))
        }
    }

    private func row(_ title: String, _ symbol: String, _ value: String) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.system(size: 14,weight:.bold)).foregroundStyle(green)
            Spacer()
            Text(value).digits(15)
        }.padding(.horizontal,14).padding(.vertical,10).frame(width:262).ridePanel()
    }
}

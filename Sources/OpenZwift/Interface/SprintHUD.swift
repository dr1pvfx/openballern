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
            VStack(spacing: 7) {
                HStack {
                    Label("200 M SPRINT", systemImage: "flag.checkered").captionStyle(green)
                    Spacer()
                    Text("\(Int(ceil(end-distance))) m").digits(15)
                }
                ProgressView(value: (distance-start)/(end-start)).tint(green)
                HStack {
                    Text(String(format: "%.1f s", ride.elapsed-began)).digits(22)
                    Spacer()
                    Text(ride.target != nil ? "Keep ERG target" : "To the line").foregroundStyle(Paint.dim)
                }
            }.padding(14).frame(width:262).glass(15)
        } else if let last = ride.sprint.last, since < 9 {
            row(game.green ? "Green jersey" : "Sprint time", "tshirt.fill", String(format:"%.2f s",last))
        } else if until <= 150 {
            row("Sprint ahead","flag.checkered","\(Int(ceil(until))) m")
        } else if game.drafting {
            row("Drafting", "wind","−22% drag")
        } else if !game.online.riding, game.green, let record = ride.sprint.best {
            row(ride.source == .demo ? "Demo best" : "Sprint PB","tshirt.fill",String(format:"%.2f s",record))
        }
    }

    private func row(_ title: String, _ symbol: String, _ value: String) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.system(size: 14,weight:.bold)).foregroundStyle(green)
            Spacer()
            Text(value).digits(15)
        }.padding(14).frame(width:262).glass(15)
    }
}

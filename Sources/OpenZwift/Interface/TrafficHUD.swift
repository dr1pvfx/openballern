import SwiftUI

struct TrafficControls: View {
    @ObservedObject var game: Game
    var body: some View {
        HStack(spacing:8) {
            Toggle(isOn:Binding(get:{ game.trafficEnabled },set:game.setTraffic)) {
                Label("Traffic",systemImage:"car.fill").font(.system(size:14,weight:.semibold))
            }.toggleStyle(.switch).tint(Paint.orange)
                .help("Cars honk and cut in every 2–4 minutes. Click Anzeigen or press A for \(TrafficFlow.reportXP) XP per car. Follow for up to 500 m of draft. Press X near parked vehicles. Toggle with T.")
            if game.trafficEnabled {
                IconButton(icon:game.hornMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label:game.hornMuted ? "Unmute car horns" : "Mute car horns",
                           size:31,color:game.hornMuted ? Paint.dim : .white) { game.toggleHorn() }
                Text(game.preview && game.startOnDesktop ? "3D only" : "2–4 min  ·  +\(TrafficFlow.reportXP) XP")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(Paint.dim)
            }
        }
    }
}

/// All reports are fictional local game actions. Only the aggregate count
/// is written to the ride summary. The car ID also guards stale UI clicks.
struct TrafficPrompt: View {
    @ObservedObject var game: Game
    let pass: TrafficPass
    private var demo: Bool { game.ride.source == .demo }

    var body: some View {
        Group {
            if pass.showReceipt {
                HStack(spacing:10) {
                    Image(systemName:"checkmark.seal.fill").foregroundStyle(Paint.mint).font(.title2)
                    Text("Angezeigt!").font(.system(size:16,weight:.bold))
                    Text("+\(TrafficFlow.reportXP) \(demo ? "demo " : "")XP").digits(16).foregroundStyle(Paint.gold)
                    Divider().frame(height:18)
                    Text("OZ Polizei  ·  #\(game.ride.traffic.reports)").foregroundStyle(Paint.dim)
                }.padding(.horizontal,18).frame(height:53).glass(16)
            } else {
                VStack(spacing:10) {
                    HStack(spacing:14) {
                        Image(systemName:"car.rear.fill")
                            .font(.system(size:31,weight:.semibold)).foregroundStyle(RiderKit.color(pass.car.paint))
                            .shadow(color:.black.opacity(0.28),radius:3,y:2)
                        VStack(alignment:.leading,spacing:4) {
                            Text("Cut off!").font(.system(size:17,weight:.heavy,design:.rounded))
                            HStack(spacing:8) {
                                Text(pass.car.plate).font(.system(size:11,weight:.black,design:.monospaced))
                                    .foregroundStyle(Paint.ink).padding(.horizontal,5).padding(.vertical,2)
                                    .background(.white,in:RoundedRectangle(cornerRadius:4))
                                Text("+\(TrafficFlow.reportXP) \(demo ? "demo " : "")XP").digits(13).foregroundStyle(Paint.gold)
                            }
                        }
                        Spacer(minLength:5)
                        Button { game.reportCar(pass.id) } label: {
                            HStack(spacing:9) {
                                Text("Anzeigen")
                                Text("A").font(.system(size:12,weight:.heavy)).frame(width:20,height:20)
                                    .background(.black.opacity(0.17),in:RoundedRectangle(cornerRadius:5))
                            }
                        }.buttonStyle(Press(accent:true)).fixedSize()
                            .accessibilityLabel("Anzeigen").help("File a fictional in-game report  ·  A")
                    }
                    XPBar(fraction:pass.remaining/TrafficPass.reportDuration,tint:Paint.gold).frame(height:7)
                }.padding(14).frame(width:395).glass(18)
            }
        }.lineLimit(1).fixedSize().id(pass.id)
    }
}

struct RoadsidePrompt: View {
    @ObservedObject var game: Game
    let item: ParkedTraffic

    var body: some View {
        let hit = item.impactAge != nil
        let action = item.scooter ? "Push scooter" : "Kick mirror off"
        let result = item.scooter ? "Scooter down!" : "Mirror off!"
        HStack(spacing:12) {
            Image(systemName:item.scooter ? "scooter" : "car.side.fill")
                .font(.title2).foregroundStyle(Paint.mint)
            if item.armed {
                Text(hit ? result : "Ready · \(action)").fontWeight(.bold)
            } else {
                Text("\(Int(ceil(max(0,item.gap)))) m").digits(15)
                Button { game.interactWithTraffic(item.id) } label: {
                    HStack(spacing:9) {
                        Text(action)
                        #if os(macOS)
                        Text("X").font(.system(size:12,weight:.heavy)).frame(width:20,height:20)
                            .background(.black.opacity(0.17),in:RoundedRectangle(cornerRadius:5))
                        #endif
                    }
                }.buttonStyle(Press(accent:true)).accessibilityLabel(action)
            }
        }.padding(12).glass(16).fixedSize().id(item.id)
    }
}

import SwiftUI

struct SpeedDraft {
    var position: SpeedSettings.Position
    var surface: RoadSurface
    var meter: SpeedSettings.PowerMeter
    var bike, area, rolling: String

    init(_ settings: SpeedSettings = SpeedSettings()) {
        position = settings.position
        surface = settings.surface
        meter = settings.meter
        func text(_ x: Double?) -> String {
            x?.formatted(.number.grouping(.never).precision(.fractionLength(0...6))) ?? ""
        }
        bike = text(settings.bikeKg)
        area = text(settings.cda)
        rolling = text(settings.crr)
    }

    private func number(_ text: String) -> Double? {
        let s = text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
        if s.isEmpty { return nil }
        guard s.allSatisfy({ $0.isNumber || $0 == "." }), let x = Double(s), x.isFinite else { return .nan }
        return x
    }

    var settings: SpeedSettings {
        SpeedSettings(position:position, surface:surface, meter:meter,
                      bikeKg:number(bike), cda:number(area), crr:number(rolling))
    }
    var message: String? {
        let s = settings
        if let m = s.bikeKg, !SpeedSettings.bikeRange.contains(m) { return "Enter 4–60 kg for the bike including bottles and luggage." }
        if let a = s.cda, !SpeedSettings.dragRange.contains(a) { return "Enter a drag area between 0.12 and 1.20 m²." }
        if let r = s.crr, !SpeedSettings.rollingRange.contains(r) { return "Enter a rolling coefficient between 0.001 and 0.080." }
        return nil
    }
}

struct SpeedSetup: View {
    @ObservedObject var game: Game
    @State private var draft: SpeedDraft
    @State private var watts = 200.0

    init(game: Game) {
        self.game = game
        _draft = State(initialValue:SpeedDraft(game.library.rider.speedSettings ?? SpeedSettings()))
    }

    private var automatic: SpeedModel {
        var rider = game.library.rider
        rider.speedSettings = SpeedSettings(position:draft.position,surface:draft.surface,meter:draft.meter)
        return SpeedModel(rider:rider,source:game.source)
    }

    var body: some View {
        let base = automatic
        VStack(spacing:12) {
            HStack(spacing:12) {
                Image(systemName:"speedometer").font(.title2).foregroundStyle(Paint.mint)
                Text("Speed model").font(.system(size:22,weight:.heavy,design:.rounded))
                Text((game.library.rider.kit ?? .standard).bikeName + "  ·  " + base.tyre)
                    .font(.system(size:13,weight:.medium)).lineLimit(1).foregroundStyle(Paint.dim)
                Spacer()
                Button("Defaults") { draft = SpeedDraft() }.buttonStyle(Press(small:true))
                Button("Save settings") {
                    let settings = draft.settings
                    guard settings.valid else { return }
                    if game.updateGarage({ $0.speedSettings = settings == SpeedSettings() ? nil : settings }) {
                        game.panel = .setup
                    }
                }.buttonStyle(Press(accent:true,small:true)).disabled(draft.message != nil)
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:10) {
                    choices("RIDING POSITION",selection:$draft.position,values:SpeedSettings.Position.allCases)
                    HStack(spacing:12) {
                        choices("ROAD SURFACE",selection:$draft.surface,values:RoadSurface.allCases)
                        choices("BLUETOOTH POWER",selection:$draft.meter,values:SpeedSettings.PowerMeter.allCases)
                    }
                    Divider()
                    Text("CALIBRATION  /  OPTIONAL").captionStyle()
                    HStack(spacing:10) {
                        entry("Loaded bike · kg",String(format:"%.2f",base.bikeKg),$draft.bike)
                        entry("Drag · CdA m²",String(format:"%.3f",base.cda),$draft.area)
                        entry("Rolling · Crr",String(format:"%.4f",base.crr),$draft.rolling)
                    }
                    Text(draft.message ?? "Leave CdA blank to use your riding position and body proportions. Measured values override estimates for all bikes on this profile.")
                        .font(.system(size:12)).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                        .foregroundStyle(draft.message == nil ? Paint.dim : Paint.gold)
                }.padding(15).frame(width:444,alignment:.topLeading).frame(maxHeight:.infinity).tile()
                if draft.message == nil {
                    forecast
                } else {
                    Label("Check your calibration values",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(Paint.gold).frame(maxWidth:.infinity,maxHeight:.infinity).tile()
                }
            }
        }.frame(width:780,height:365)
    }

    private func choices<T>(_ title:String, selection:Binding<T>, values:[T]) -> some View
    where T: RawRepresentable & Hashable, T.RawValue == String {
        VStack(alignment:.leading,spacing:6) {
            Text(title).captionStyle()
            Picker(title,selection:selection) {
                ForEach(values,id:\.self) { item in
                    Text(item.rawValue.prefix(1).uppercased() + item.rawValue.dropFirst()).tag(item)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
    }

    private func entry(_ title:String, _ estimate:String, _ value:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.system(size:12,weight:.semibold)).foregroundStyle(Paint.dim)
            TextField(estimate,text:value).fieldStyle().accessibilityLabel(title)
        }
    }

    private var forecast: some View {
        var rider = game.library.rider
        rider.speedSettings = draft.settings
        let model = SpeedModel(rider:rider,source:.bluetooth)
        let hubLabel = "KICKR watts are measured after the chain." +
            (game.allowsDemoRides ? " Demo uses pedal power." : "")
        let rows: [(String,Double,Color)] = [("−5%",-5,.cyan),("Flat",0,Paint.mint),("+5%",5,Paint.orange),("+10%",10,Paint.pink)]
        let speeds = rows.map { model.steadySpeed(watts:watts,grade:$0.1)*3.6 }
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("STEADY SPEED").captionStyle()
                Spacer()
                Text("\(Int(watts)) W").digits(22).foregroundStyle(Paint.mint)
            }
            Slider(value:$watts,in:50...800,step:5).tint(Paint.mint).accessibilityLabel("Preview power in watts")
            ForEach(rows.indices,id:\.self) { i in
                HStack(spacing:8) {
                    Text(rows[i].0).digits(13).frame(width:42,alignment:.leading)
                    GeometryReader { g in
                        Capsule().fill(Paint.line).overlay(alignment:.leading) {
                            Capsule().fill(rows[i].2).frame(width:g.size.width*speeds[i]/max(1,speeds[0]))
                        }
                    }.frame(height:8)
                    Text(String(format:"%.1f km/h",speeds[i])).digits(14).frame(width:83,alignment:.trailing)
                }
            }
            Divider()
            Text(String(format:"%.2f kg  ·  %@  ·  CdA %.3f m²",model.mass,model.position.rawValue,model.cda))
                .lineLimit(1).minimumScaleFactor(0.85)
                .font(.system(size:14,weight:.bold))
            Text(model.meter == .hub ? hubLabel :
                    String(format:"Pedal power includes %.1f%% drivetrain loss.",100*(1-model.efficiency)))
                .font(.system(size:12)).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
            Text("Dry road · sea level · calm air").captionStyle()
        }.padding(15).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).tile()
    }
}

/// Read-only HUD. The breakdown uses current ground speed, so a descent or
/// a strong tailwind can contribute power. At rest all wheel work is zero.
struct SpeedBreakdown: View {
    let ride: Ride
    var body: some View {
        let model = ride.physics
        let road = ride.roadLoad(at:ride.routeDistance,draftReduction:ride.dragReduction)
        let speed = ride.speed
        let wheel = Double(ride.drivingWatts) * model.efficiency
        let windbreak = road.windbreakWatts(at: speed)
        let balance = min(wheel,speed*road.traction) - road.total(at:speed)*speed - ride.brakeWatts
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Road speed").font(.headline)
                Spacer()
                Text(String(format:"%.1f km/h",speed*3.6)).digits(21).foregroundStyle(Paint.mint)
            }
            Text(String(format:"%.2f kg  ·  %@  ·  %@",model.mass,model.position.rawValue,model.surface.rawValue.capitalized))
                .font(.system(size:13,weight:.medium)).foregroundStyle(Paint.dim)
            Divider()
            row("Power at wheel",min(wheel,speed*road.traction))
            row("Air drag", windbreak - road.drag(at:speed)*speed)
            if model.windbreak.diameter > 0 { row("Windbreak", -windbreak) }
            row("Tyres & bearings", -(road.rolling - road.wetRolling + road.bearings(at:speed))*speed)
            if road.wetRolling > 0 {
                row(ride.weather?.snow == true ? "Snow" : "Wet road", -road.wetRolling*speed)
            }
            row(String(format:"Slope  %+.1f%%",ride.grade), -road.gravity*speed)
            if ride.brakeWatts > 0.5 { row("Corner braking", -ride.brakeWatts) }
            Divider()
            if ride.assistance == .band {
                Text(String(format:"Stay together · solo %.1f km/h",ride.unassistedSpeed*3.6)).foregroundStyle(Paint.gold)
            } else {
                row("Net power",balance)
                if ride.assistance == .draft { Text("Drafting · \(ride.draftPercent)% drag reduction").foregroundStyle(Paint.mint) }
            }
            Text(String(format:"CdA 3s %.3f m²  ·  Crr %.4f  ·  %.3f kg/m³",ride.cda3s,model.crr+road.air.wetCrr,road.air.density))
                .font(.system(size:12)).foregroundStyle(Paint.dim)
            if ride.weather != nil {
                Text(String(format:"At rider height · %.1f km/h %@ · %.1f km/h crosswind",
                            abs(road.air.head)*3.6, road.air.head >= 0 ? "headwind" : "tailwind",abs(road.air.cross)*3.6))
                    .font(.system(size:12)).foregroundStyle(Paint.dim)
            }
        }.frame(width:292).padding(18)
    }

    private func row(_ title:String,_ watts:Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(abs(watts) < 0.5 ? "0 W" : String(format:"%+.0f W",watts))
                .digits(15).foregroundStyle(watts > 0.5 ? Paint.mint : .white)
        }
    }
}

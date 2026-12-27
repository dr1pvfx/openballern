import SwiftUI

struct SpeedDraft {
    var preset: SpeedPreset
    var position: SpeedSettings.Position
    var surface: RoadSurface
    var meter: SpeedSettings.PowerMeter
    var bike, area, rolling: String

    init(_ rider: Rider? = nil) {
        let settings = rider?.speedSettings ?? SpeedSettings()
        preset = rider?.speedPreset ?? .virtualRacing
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

    func apply(to rider: inout Rider) {
        let next = settings
        rider.speedSettings = next == SpeedSettings() ? nil : next
        rider.speedPreset = preset == .virtualRacing ? nil : preset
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
        _draft = State(initialValue:SpeedDraft(game.library.rider))
    }

    private var automatic: SpeedModel {
        var rider = game.library.rider
        rider.speedPreset = draft.preset
        rider.speedSettings = SpeedSettings(position:draft.position,surface:draft.surface,meter:draft.meter)
        return SpeedModel(rider:rider,source:game.source)
    }

    var body: some View {
        let base = automatic
        let preview = RideSetupPreview(game.library.rider, source: game.source, settings: draft.settings, preset: draft.preset)
        VStack(spacing:12) {
            HStack(spacing:12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speed model").font(.system(size:22,weight:.heavy,design:.rounded))
                    Text((game.library.rider.kit ?? .standard).bikeName + "  ·  " + base.tyre)
                        .font(.system(size:13,weight:.medium)).lineLimit(1).foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Picker("Speed preset", selection: $draft.preset) {
                    ForEach(SpeedPreset.allCases, id: \.self) { preset in
                        Text(preset.name).tag(preset)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 248)
                    .help("Virtual Racing uses road tyres on pavement and gentler rider size scaling. Realistic uses your fitted tyres and full size scaling.")
                Button("Defaults") { draft = SpeedDraft() }.buttonStyle(Press(small:true))
                    .help("Restore Virtual Racing and reset position, road, meter and measurements. Save to apply the defaults.")
                Button("Save settings") {
                    guard draft.settings.valid else { return }
                    if game.updateGarage(draft.apply) {
                        game.panel = .setup
                    }
                }.buttonStyle(Press(accent:true,small:true)).disabled(draft.message != nil)
                    .help("Apply these settings to the next ride for this rider.")
            }
            HStack(spacing:16) {
                SpeedControls(draft: $draft, preview: preview, automatic: base)
                if let preview {
                    forecast(preview.model)
                } else {
                    Label("Check your calibration values",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(Paint.gold).frame(maxWidth:.infinity,maxHeight:.infinity).tile()
                }
            }
        }.frame(width:780,height:380)
    }

    private func forecast(_ model: SpeedModel) -> some View {
        let meter = game.source == .demo ? "Demo · pedals" : model.meter.rawValue
        let rows: [(String,Double,Color)] = [("−5%",-5,.cyan),("Flat",0,Paint.mint),("+5%",5,Paint.orange),("+10%",10,Paint.pink)]
        let flat = model.steadySpeed(watts: watts, grade: 0)
        let speeds = rows.map { ($0.1 == 0 ? flat : model.steadySpeed(watts: watts, grade: $0.1)) * 3.6 }
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("STEADY SPEED").captionStyle()
                Spacer()
                Text("\(Int(watts)) W").digits(22).foregroundStyle(Paint.mint)
            }
            Slider(value:$watts,in:50...800,step:5).tint(Paint.mint).accessibilityLabel("Preview power in watts")
                .help("Compare solo speeds at a constant power. This slider leaves your trainer and workout targets unchanged.")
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
            HStack {
                Text(meter).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(String(format: "%.1f W at wheel", watts * model.efficiency)).digits(14)
            }
            Text(model.meter == .hub ? "Power is measured after the chain." :
                    String(format: "%.1f%% drivetrain loss from pedals to wheel.", 100 * (1 - model.efficiency)))
                .font(.system(size: 12)).foregroundStyle(Paint.dim)
            let road = model.load(grade: 0)
            HStack {
                Text("Flat").foregroundStyle(Paint.dim)
                Spacer()
                Text(String(format: "%.1f W air  ·  %.1f W rolling", road.drag(at: flat) * flat,
                            (road.rolling + road.bearings(at: flat)) * flat))
                    .monospacedDigit()
            }.font(.system(size: 12, weight: .semibold))
                .help("At steady speed on the flat, wheel power balances air drag, tyre resistance and bearing friction.")
            Text("Solo · Dry road · Calm air · Sea level").captionStyle()
                .lineLimit(1).minimumScaleFactor(0.85)
                .help("Steady speeds exclude drafting, braking, weather and virtual power bonuses.")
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
                Text(model.preset.name).font(.headline)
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

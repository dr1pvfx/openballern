import SwiftUI

struct BikeSoundButton: View {
    @ObservedObject var audio: BikeAudio
    var compact = false
    var onPresentation: (Bool) -> Void = { _ in }
    @State private var showMix = false

    private var symbol: String {
        if audio.unavailable { return "speaker.badge.exclamationmark.fill" }
        return audio.mix.audible ? "speaker.wave.2.fill" : "speaker.slash.fill"
    }

    var body: some View {
        Group {
            if compact {
                Button { showMix.toggle() } label: {
                    Label("Sound",systemImage:symbol)
                        .font(.system(size:13,weight:.bold)).foregroundStyle(Paint.mint)
                        .padding(.horizontal,7).frame(height:30).tile()
                }.buttonStyle(.plain)
            } else {
                IconButton(icon:symbol,label:"Bike sound settings") { showMix.toggle() }
            }
        }
        .onChange(of: showMix) { _, open in onPresentation(open) }
        .popover(isPresented:$showMix) { BikeSoundControls(audio:audio) }
    }
}

struct BikeSoundControls: View {
    @ObservedObject var audio: BikeAudio

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label("Bike sounds",systemImage:"waveform").font(.headline)
                Spacer()
                Toggle("Bike sounds",isOn:$audio.mix.enabled).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            fader("Overall", $audio.mix.master)
            fader("Freehub", $audio.mix.hub)
            fader("Chain & brakes", $audio.mix.drivetrain)
            fader("Tyres", $audio.mix.tyres)
            fader("Wind", $audio.mix.wind)
            #if os(macOS)
            Divider()
            Toggle("Play bike sounds in Desktop HUD",isOn:$audio.mix.desktop)
            #endif
            if audio.unavailable {
                Text("Audio output unavailable. Check your output device and toggle bike sounds back on.")
                    .foregroundStyle(Paint.orange).font(.caption)
            }
            Text("Coach voice and traffic horns have their own controls. Bike sounds soften while your coach speaks.")
                .font(.caption).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
            Button("Restore defaults") { audio.mix = BikeMix() }
                .buttonStyle(.plain).foregroundStyle(Paint.mint).font(.caption.bold())
        }
        .tint(Paint.orange).padding(18).frame(width:352)
        .foregroundStyle(.white).background(Paint.ink).environment(\.colorScheme,.dark)
    }

    private func fader(_ title: String, _ amount: Binding<Double>) -> some View {
        HStack {
            Text(title).fontWeight(.medium).frame(width:104,alignment:.leading)
            Slider(value:amount,in:0...1).accessibilityLabel(title)
            Text(amount.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).foregroundStyle(Paint.dim).frame(width:40,alignment:.trailing)
        }.disabled(!audio.mix.enabled)
    }
}

struct HubAudition: View {
    @Binding var kit: RiderKit
    @ObservedObject var audio: BikeAudio
    let level: Int
    private var current: HubVoice { kit.hubVoice }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("FREEHUB").captionStyle(Paint.mint)
                Spacer()
                Text(current.engagements == 0 ? "No ratchet clicks" : "\(current.engagements) engagements / turn")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(Paint.dim)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:3),spacing:5) {
                ForEach(HubVoice.allCases,id:\.self) { hub in
                    Button {
                        let name = hub == .stock ? "" : hub.rawValue
                        if let next = try? DesignCatalog.applying(["hubs":name],to:kit) { kit = next }
                    } label: {
                        let hubs = HubVoice.allCases.filter { $0 != .stock }.map(\.rawValue)
                        let required = BikeCatalogue.levels(for: "hubs", options: hubs)[hub.rawValue] ?? 1
                        let locked = kit.catalogueBike != nil && required > level
                        Text(locked ? "\(hub.rawValue) · Lv \(required)" : hub.rawValue)
                            .font(.system(size:13,weight:.semibold))
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .foregroundStyle(hub == current ? .white : Paint.dim)
                            .frame(maxWidth:.infinity).frame(height:34).tile(hub == current)
                    }.buttonStyle(.plain).accessibilityAddTraits(hub == current ? .isSelected : [])
                }
            }
            HStack(spacing:10) {
                Image(systemName:current == .onyx ? "speaker.slash.fill" : "waveform")
                    .foregroundStyle(Paint.mint).font(.system(size:19,weight:.semibold))
                Text(current.description).font(.system(size:13,weight:.medium))
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                Button {
                    if audio.listening { audio.stopPreview() } else { audio.listen(kit) }
                } label: {
                    Label(audio.listening ? "Stop" : "Listen",systemImage:audio.listening ? "stop.fill" : "play.fill")
                        .font(.system(size:13,weight:.bold)).frame(width:90,height:34)
                        .foregroundStyle(.white).background(Paint.orange,in:Capsule())
                }.buttonStyle(.plain).disabled(!audio.canListen).opacity(audio.canListen ? 1 : 0.4)
                    .help("Spin the wheel for six seconds. Change hub or speed while listening.")
            }
            HStack(spacing:12) {
                Slider(value:$audio.kmh,in:5...60,step:1).tint(Paint.mint).accessibilityLabel("Coasting speed")
                Text("\(Int(audio.kmh)) km/h").font(.system(size:13,weight:.bold).monospacedDigit())
                    .frame(width:70,alignment:.trailing)
                BikeSoundButton(audio:audio,compact:true)
            }
            if audio.unavailable || !audio.canListen {
                Text(audio.unavailable ? "Check your audio output, then try Listen again." : "Turn up bike sounds and freehub volume to listen.")
                    .font(.caption).foregroundStyle(Paint.gold)
            }
        }
        .padding(13).tile()
        .onChange(of:current) { if audio.listening { audio.listen(kit) } }
        .onChange(of:kit.model) { audio.retune(kit) }
        .onChange(of:audio.kmh) { audio.retune(kit) }
        .onDisappear { audio.stopPreview() }
    }
}

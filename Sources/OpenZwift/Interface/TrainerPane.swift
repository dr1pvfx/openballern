import SwiftUI

struct TrainerPane: View {
    @ObservedObject var coach: Trainer

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 13) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 35)).foregroundStyle(Paint.mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Panel.coach.rawValue).font(.system(size: 21, weight: .heavy, design: .rounded))
                    Text(coach.enabled ? "Coaching turns off when this ride ends." : "Turn on coaching for this ride only.")
                        .foregroundStyle(Paint.dim)
                }
                Spacer()
                Text(coach.enabled ? coach.status : "Coaching off")
                    .fontWeight(.medium).foregroundStyle(coach.enabled ? Paint.mint : Paint.dim)
                Toggle("Enable Coach", isOn: $coach.enabled).labelsHidden().toggleStyle(.switch)
            }.padding(.horizontal, 16).frame(height: 74).tile(coach.enabled)
            HStack(spacing: 12) {
                coaching
                speech
            }
        }.font(.system(size: 14)).frame(width: 780, height: 365)
            .onAppear { coach.loadVoices() }
            .onDisappear { coach.stopPreview() }
    }

    private var coaching: some View {
        VStack(alignment: .leading, spacing: 9) {
            #if os(macOS)
            Toggle("Automatic Codex cues", isOn: $coach.automatic).fontWeight(.bold)
            #else
            Toggle("Automatic cues", isOn: $coach.automatic).fontWeight(.bold)
            #endif
            Picker("Check every", selection: $coach.minutes) {
                ForEach([2,3,5], id: \.self) { Text("\($0) min").tag($0) }
            }.pickerStyle(.segmented).disabled(!coach.automatic)
            #if os(macOS)
            copy("After 30 seconds, the signed-in Codex CLI sends a ride summary to OpenAI on this schedule. Uses your Codex allowance. If unavailable, you get a local tip.")
            Spacer(minLength: 0)
            Divider()
            Label("Live coaching in Codex", systemImage: "bubble.left.and.bubble.right.fill").fontWeight(.bold)
            copy("When enabled, local MCP shares power, cadence, heart rate, grade, gear, FTP, targets and five minutes of averages. Ask Codex to send a short cue.")
            #else
            copy("After 30 seconds, get pacing and cadence tips based on this ride. All coaching stays on your iPad.")
            Spacer(minLength: 0)
            Divider()
            Label("Workout guidance", systemImage: "waveform").fontWeight(.bold)
            copy("Turn on spoken cues to hear interval changes and targets as you ride.")
            #endif
            Text("No trainer control or access to saved rides.")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.mint)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tile()
    }

    private var speech: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Spoken cues", systemImage: "waveform").font(.system(size: 16, weight: .bold))
                Spacer()
                Toggle("Spoken cues", isOn: $coach.speechEnabled).labelsHidden().toggleStyle(.switch)
            }
            copy("Hear coaching tips, workout targets and upcoming interval changes. Speech stays on this device.")
            Text("INSTALLED VOICE").captionStyle()
            Picker("Installed voice", selection: $coach.voiceID) {
                Text("Automatic · English").tag("")
                ForEach(coach.voices) { Text($0.label).tag($0.id) }
            }.labelsHidden().frame(maxWidth: .infinity)
            HStack(spacing: 9) {
                Image(systemName: coach.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 18).foregroundStyle(Paint.dim)
                Slider(value: $coach.volume, in: 0...1, step: 0.05)
                    .tint(Paint.mint).accessibilityLabel("Voice volume")
                Text("\(Int((coach.volume * 100).rounded()))%").digits(14).frame(width: 43, alignment: .trailing)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button {
                    if coach.previewing { coach.stopPreview() } else { coach.previewSpeech() }
                } label: {
                    Label(coach.previewing ? "Stop sample" : "Play sample",
                          systemImage: coach.previewing ? "stop.fill" : "play.fill")
                }.buttonStyle(Press(accent: coach.canPreview, small: true)).disabled(!coach.canPreview)
                Text(voiceStatus).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(coach.voiceUnavailable ? Paint.gold : Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(16).frame(width: 362).frame(maxHeight: .infinity, alignment: .topLeading).tile()
    }

    private var voiceStatus: String {
        if coach.voiceUnavailable { return "Check installed voices in System Settings." }
        if !coach.enabled { return "Enable Coach to preview." }
        if !coach.speechEnabled { return "On-screen cues only." }
        if coach.volume == 0 { return "Voice muted." }
        return coach.previewing ? "Playing on this device" : "Voice settings are saved."
    }

    private func copy(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Paint.dim)
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}

struct TrainerHUD: View {
    @ObservedObject var coach: Trainer
    var body: some View {
        if coach.enabled && !coach.hint.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(coach.author.uppercased(), systemImage: "waveform").captionStyle(Paint.mint)
                    Spacer()
                    Button { coach.dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Paint.dim) }
                        .buttonStyle(.plain)
                }
                Text(verbatim: coach.hint).font(.system(size: 16, weight: .semibold)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(16).frame(width: 286).glass()
        }
    }
}

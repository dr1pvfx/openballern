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
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            Label("MCP coaching", systemImage: "message").font(.system(size: 16, weight: .bold))
            copy("Turn on coaching, then ask Codex or another connected MCP client to follow your ride. Tips appear only when the client sends one.")
            Divider()
            copy("During the ride, connected tools can read power, cadence, heart rate, grade, gear, FTP, interval targets and five minutes of averages.")
            Text("No trainer control or access to saved rides.")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.mint)
            #else
            Label("Workout guidance", systemImage: "waveform").font(.system(size: 16, weight: .bold))
            copy("Turn on spoken cues to hear interval changes and targets as you ride. Live MCP coaching is available on Mac.")
            #endif
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tile()
    }

    private var speech: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Spoken cues", systemImage: "waveform").font(.system(size: 16, weight: .bold))
                Spacer()
                Toggle("Spoken cues", isOn: $coach.speechEnabled).labelsHidden().toggleStyle(.switch)
            }
            #if os(macOS)
            copy("Hear MCP tips and workout announcements with offline speech.")
            #else
            copy("Workout announcements use offline speech.")
            #endif
            Picker("Installed voice", selection: $coach.voiceID) {
                Text(automaticVoice).tag("")
                if !coach.voiceID.isEmpty && !coach.voices.contains(where: { $0.id == coach.voiceID }) {
                    Text("Selected voice unavailable").tag(coach.voiceID)
                }
                ForEach(coach.voices) { Text($0.label).tag($0.id) }
            }.labelsHidden().frame(maxWidth: .infinity)
            #if os(macOS) && arch(arm64)
            if let pack = coach.voicePack {
                VoicePackControls(pack: pack, coach: coach)
            }
            #endif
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

    private var automaticVoice: String {
        #if os(macOS) && arch(arm64)
        if let name = coach.voicePack?.selectedName(for: "") { return "Automatic · Phonon · " + name }
        #endif
        return "Automatic · English"
    }

    private var voiceStatus: String {
        if coach.voiceUnavailable { return "Voice unavailable. Choose another voice." }
        if !coach.enabled { return "Enable Coach to preview." }
        if !coach.speechEnabled { return "On-screen cues only." }
        if coach.volume == 0 { return "Voice muted." }
        return coach.previewing ? "Previewing voice" : "Voice settings are saved."
    }

    private func copy(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Paint.dim)
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}

#if os(macOS) && arch(arm64)
private struct VoicePackControls: View {
    @ObservedObject var pack: CoachVoicePack
    @ObservedObject var coach: Trainer

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if let progress = pack.progress {
                    if progress < 1 {
                        ProgressView(value: progress).tint(Paint.mint)
                        Text("\(Int(progress * 100))%").digits(13)
                    } else {
                        Text("Preparing voices…").foregroundStyle(Paint.dim)
                        Spacer()
                    }
                    Button("Cancel") { pack.cancel() }
                } else if pack.installed {
                    switch pack.playback {
                    case .preparing:
                        ProgressView().controlSize(.small)
                        Text("Preparing voice…")
                    case .sampleFailed:
                        Text("Sample failed. Try again.").foregroundStyle(Paint.gold)
                    case .usedFallback:
                        Label("Used Mac voice", systemImage: "speaker.wave.2").foregroundStyle(Paint.gold)
                    case .idle:
                        Label("Phonon · 4 voices", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Paint.mint)
                    }
                    Spacer()
                    Button("Remove") { coach.removeVoicePack() }
                        .help("Remove the Phonon voices from this Mac")
                } else {
                    Button { [coach] in
                        let previous = coach.voiceID
                        pack.download { [weak coach] in coach?.voicePackReady(previous: previous) }
                    } label: {
                        Label("Add Phonon · 96 MB", systemImage: "arrow.down.circle")
                    }.help("Download four English voices for offline use on this Mac")
                    Spacer()
                    Link("US + UK ↗", destination: URL(string: "https://huggingface.co/gradium/phonon-voices")!)
                        .foregroundStyle(Paint.mint)
                }
            }.buttonStyle(Press(small: true))
            if let error = pack.error {
                Text(error).font(.system(size: 12)).foregroundStyle(Paint.gold)
            }
        }.font(.system(size: 13))
    }
}
#endif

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
            }.padding(14).frame(width: 286).glass()
        }
    }
}

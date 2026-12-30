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
            #if os(macOS) && arch(arm64)
            Picker("Coaching source", selection: $coach.onDevice) {
                Text("Codex").tag(false)
                Text("On this Mac · Alpha").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            Toggle("Automatic cues", isOn: $coach.automatic).fontWeight(.bold)
            #elseif os(macOS)
            Toggle("Automatic Codex cues", isOn: $coach.automatic).fontWeight(.bold)
            #else
            Toggle("Automatic cues", isOn: $coach.automatic).fontWeight(.bold)
            #endif
            Picker("Check every", selection: $coach.minutes) {
                ForEach([2,3,5], id: \.self) { Text("\($0) min").tag($0) }
            }.pickerStyle(.segmented).disabled(!coach.automatic)
            #if os(macOS) && arch(arm64)
            if coach.onDevice {
                CoachModelControls(model: coach.model, select: coach.selectModel)
                copy("Coaching stays on this Mac. Answer with Click − / +, keys 1 / 2 or the HUD. Changing workout intensity needs your approval.")
            } else {
                codexDetails
            }
            #elseif os(macOS)
            codexDetails
            #else
            copy("After 30 seconds, get pacing and cadence tips based on this ride. All coaching stays on your iPad.")
            Spacer(minLength: 0)
            Divider()
            Label("Workout guidance", systemImage: "waveform").fontWeight(.bold)
            copy("Turn on spoken cues to hear interval changes and targets as you ride.")
            Text("No trainer control or access to saved rides.")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.mint)
            #endif
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tile()
    }

    @ViewBuilder private var codexDetails: some View {
        copy("From 30 seconds, automatic cues send ride data to OpenAI through the signed-in Codex CLI. Uses your Codex allowance. Basic local tips if unavailable.")
        Divider()
        copy("When coaching is on, local MCP shares power, cadence, heart rate, grade, gear, FTP, targets and five minutes of averages with connected tools.")
        Text("No trainer control or access to saved rides.")
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.mint)
    }

    private var speech: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Spoken cues", systemImage: "waveform").font(.system(size: 16, weight: .bold))
                Spacer()
                Toggle("Spoken cues", isOn: $coach.speechEnabled).labelsHidden().toggleStyle(.switch)
            }
            copy("Coaching and workout cues use offline speech.")
            Picker("Installed voice", selection: $coach.voiceID) {
                Text("Automatic · English").tag("")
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
                    if pack.usedFallback, CoachVoicePack.name(for: coach.voiceID) != nil {
                        Label("Used Mac voice", systemImage: "speaker.wave.2").foregroundStyle(Paint.gold)
                    } else {
                        Label("Phonon · 4 voices", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Paint.mint)
                    }
                    Spacer()
                    Button("Remove") {
                        if CoachVoicePack.name(for: coach.voiceID) != nil { coach.voiceID = "" }
                        pack.remove()
                        coach.loadVoices()
                    }.help("Remove the Phonon voices from this Mac")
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

private struct CoachModelControls: View {
    @ObservedObject var model: CoachModel
    let select: (CoachWeights) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Text model", selection: Binding(get: { model.weights }, set: select)) {
                    ForEach(CoachWeights.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().disabled(model.progress != nil)
                Spacer()
                Link("Apache 2.0 ↗", destination: model.weights.license)
                    .foregroundStyle(Paint.mint)
            }
            HStack {
                if let progress = model.progress {
                    ProgressView(value: progress).tint(Paint.mint)
                    Text(progress >= 1 ? "Checking…" : "\(Int(progress * 100))%").digits(13)
                    Button("Cancel") { model.cancel() }
                } else if model.installed {
                    if model.error == nil {
                        Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
                    }
                    Spacer()
                    Button("Remove model") { model.remove() }
                } else {
                    Button { model.download() } label: {
                        Label(model.weights == .mini ? "Download · 533 MB" : "Download · 1.12 GB", systemImage: "arrow.down.circle")
                    }.buttonStyle(Press(accent: true, small: true))
                    Text("Hugging Face").foregroundStyle(Paint.dim)
                }
            }.buttonStyle(Press(small: true))
            if let error = model.error {
                Text(error).font(.system(size: 12)).foregroundStyle(Paint.gold)
            } else if !model.installed {
                Text("Basic tips until the model is installed.").font(.system(size: 12)).foregroundStyle(Paint.dim)
            }
        }
    }
}
#endif

struct TrainerHUD: View {
    let game: Game
    @ObservedObject var coach: Trainer
    private var width: CGFloat {
        #if os(macOS) && arch(arm64)
        if coach.question != nil { return 364 }
        #endif
        return 286
    }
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
                #if os(macOS) && arch(arm64)
                if let comparison = coach.rideComparison {
                    Text(verbatim: comparison).font(.system(size: 13, weight: .medium))
                        .monospacedDigit().foregroundStyle(Paint.dim)
                }
                if let question = coach.question {
                    HStack(spacing: 8) {
                        reply(question, right: false)
                        reply(question, right: true)
                    }
                }
                #endif
            }.padding(14).frame(width: width).glass()
        }
    }

    #if os(macOS) && arch(arm64)
    private func reply(_ question: CoachQuestion, right: Bool) -> some View {
        let key = right ? "2" : "1"
        let click = right ? RideButton.clickPlus : .clickMinus
        let bindings = game.hudSettings.hud.bindings
        let shortcuts = [
            bindings[click.rawValue] == nil && !(game.canSteer && game.roamControls.clickSteering) ? click.label : nil,
            bindings["key." + key] == nil ? key : nil
        ].compactMap { $0 }.joined(separator: " / ")
        return Button {
            game.replyToCoach(question.id, right: right)
        } label: {
            VStack(spacing: 2) {
                Text(right ? question.right : question.left).font(.system(size: 15, weight: .bold))
                if !shortcuts.isEmpty { Text(shortcuts).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.mint) }
            }.frame(maxWidth: .infinity)
        }.buttonStyle(Press())
    }
    #endif
}

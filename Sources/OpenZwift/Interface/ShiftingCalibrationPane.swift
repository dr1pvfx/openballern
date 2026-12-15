import SwiftUI

struct ShiftingCalibrationPane: View {
    private enum Page: String, CaseIterable {
        case test = "Test", curve = "Load curve", response = "Response", gears = "Per gear", share = "Share"
    }

    @ObservedObject var session: ShiftingCalibration
    @ObservedObject var devices: BikeDevices
    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.test
    @State private var ratingID: Int?
    @State private var review: ShiftingSubmission?
    @State private var previousSubmission: ShiftingSubmission?
    @State private var confirmingUpload = false
    @State private var uploading = false
    @State private var uploadMessage = ""
    @State private var inputMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fine-tune shifting").font(.title2.bold())
                    Text(connected ? (devices.trainerName ?? "Trainer") : "Trainer disconnected")
                        .foregroundStyle(Paint.dim).lineLimit(1)
                }
                Spacer()
                if session.testing {
                    Button("Stop & release") { session.stop() }.buttonStyle(Press(accent: true, small: true))
                }
                Button("Done") { session.close(); dismiss() }.buttonStyle(Press(small: true))
            }
            #if os(macOS)
            HStack(spacing: 14) {
                Toggle("Enable local MCP access", isOn: Binding(get: { session.mcpReady }, set: {
                    if $0 { session.open() } else { session.disconnectMCP() }
                })).toggleStyle(.switch).fixedSize()
                Text(session.mcpReady
                     ? "MCP ready. Ask Codex or Claude to guide your shifting calibration."
                     : "Connect Codex or Claude for guided tests, or tune manually below.")
                    .font(.callout).foregroundStyle(Paint.dim)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).tile()
            #endif
            Picker("Fine-tuning", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch page {
                    case .test: test
                    case .curve: parameterList(ShiftingTuning.curve)
                    case .response: parameterList(ShiftingTuning.response)
                    case .gears: perGear
                    case .share: sharing
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
            }.id(page)
            Divider()
            HStack(spacing: 10) {
                Text(session.status).foregroundStyle(Paint.dim).font(.callout)
                Spacer()
                if session.enabled {
                    Button("Use standard shifting") { session.save(enabled: false) }
                        .buttonStyle(Press(small: true)).disabled(session.testing || !connected)
                }
                Button("Save fine-tuning") { session.save(enabled: true) }
                    .buttonStyle(Press(accent: !session.testing, small: true)).disabled(session.testing || !connected)
            }
        }
        .padding(22).frame(width: 720, height: 610)
        .onAppear { useTrainerModel(devices.trainerModel) }
        .onChange(of: devices.trainerModel) { _, value in useTrainerModel(value) }
        .onChange(of: session.trials.last?.id) { _, value in ratingID = value }
        .onDisappear { session.close() }
        .confirmationDialog("Send this calibration to Openballern?", isPresented: $confirmingUpload,
                            titleVisibility: .visible, presenting: review) { payload in
            Button("Upload calibration") { upload(payload) }
        } message: { payload in
            Text("\(payload.drivetrain.trainer) · \(payload.drivetrain.cog) · \(payload.trials.count) rated shifts. Sends the drivetrain details, parameters, app version, measured watts, cadence, gear changes, trainer acknowledgement times and your ratings.")
        }
    }

    private var connected: Bool { devices.trainerID == session.device }

    private var test: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Warm up, then aim for a comfortable, steady effort near 90 rpm. Try around \(Int((Double(session.ftp) * 0.75).rounded())) W if that feels comfortable. Hold cadence across each shift and rate how it felt.")
                .foregroundStyle(Paint.dim)
            HStack(spacing: 14) {
                Stepper("Starting gear \(session.startingGear)", value: $session.startingGear, in: 1...24)
                Stepper("Test slope \(session.testGrade)%", value: $session.testGrade, in: -3...8)
            }.disabled(session.testing)
            HStack(spacing: 12) {
                metric("Power", devices.watts.map { "\($0) W" } ?? "–")
                metric("Cadence", devices.cadence.map { "\($0) rpm" } ?? "–")
                metric("Test gear", session.testing ? "\(session.gear)" : "–")
            }
            HStack(spacing: 10) {
                if session.testing {
                    Button("Shift easier") { session.shift(-1) }
                        .buttonStyle(Press(small: true)).disabled(!session.canShift || session.gear <= 1)
                    Button("Shift harder") { session.shift(1) }
                        .buttonStyle(Press(small: true)).disabled(!session.canShift || session.gear >= 24)
                    Text("You can also use your paired shifter.").font(.callout).foregroundStyle(Paint.dim)
                } else {
                    Button("Start test using draft") { session.start() }
                        .buttonStyle(Press(accent: true, small: true))
                        .disabled(!connected || !devices.canControl || devices.controlling || devices.requestingControl ||
                                  (devices.cadence ?? 0) < 45)
                    Text("Pedal at 45 rpm or above to start.").font(.callout).foregroundStyle(Paint.dim)
                }
            }
            if !session.trials.isEmpty {
                Divider()
                if !session.trialsMatchDraft {
                    Text("These trials used an earlier draft. Test the current draft before sharing.")
                        .font(.callout).foregroundStyle(Paint.gold)
                }
                Picker("Rate a shift", selection: $ratingID) {
                    ForEach(session.trials.reversed()) { trial in
                        Text("Gear \(trial.fromGear) → \(trial.toGear) · Test \(trial.id)").tag(Optional(trial.id))
                    }
                }
                if let trial = session.trials.first(where: { $0.id == ratingID }) {
                    Text(measurement(trial)).font(.callout).foregroundStyle(Paint.dim)
                    Picker("Rider feedback", selection: Binding(get: { trial.feel }, set: {
                        if let feel = $0 { session.rate(trial.id, feel) }
                    })) {
                        Text("Choose a rating").tag(nil as ShiftingFeel?).disabled(true)
                        ForEach(ShiftingFeel.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                }
            }
        }
    }

    private func measurement(_ trial: ShiftingTrial) -> String {
        let before = "\(trial.before.watts) W at \(trial.before.rpm) rpm"
        let after = trial.after.map { "\($0.watts) W at \($0.rpm) rpm" } ?? "No settled sample"
        let response = trial.ackMS.map { "FTMS acknowledgement \($0) ms" }
            ?? (trial.fromLoad == trial.toLoad ? "Same trainer target" : "No final target acknowledgement")
        return "\(before) → \(after)  ·  \(response)"
    }

    private func metric(_ label: String, _ reading: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(Paint.dim)
            Text(reading).font(.title3.monospacedDigit().bold())
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).tile()
    }

    private var perGear: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Adjust each gear’s load at any slope. Gear 1 unloads the trainer. Corrections can create a plateau when neighboring targets overlap.")
                .font(.callout).foregroundStyle(Paint.dim)
            parameterList(ShiftingTuning.gears)
        }
    }

    private func parameterList(_ fields: [ShiftingTuning.Field]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.testing ? "Stop the test to edit the draft." : "Use the draft in a test before saving it for free rides.")
                    .font(.callout).foregroundStyle(Paint.dim)
                Spacer()
                Button("Reset draft") { session.resetDraft(); inputMessage = "" }.buttonStyle(Press(small: true))
                    .disabled(session.testing)
            }
            if !inputMessage.isEmpty { Text(inputMessage).font(.callout).foregroundStyle(Paint.gold) }
            ForEach(fields) { field in
                let range = "\(field.range.lowerBound.formatted()) to \(field.range.upperBound.formatted())"
                let value = Binding(get: { session.draft[field.id] }, set: {
                    if !field.range.contains($0) {
                        inputMessage = "Enter a value for \(field.label) from \(range)."
                    } else {
                        inputMessage = session.patch([field.id: $0]) ? "" : "The first shift interval must be at most the subsequent interval."
                    }
                })
                HStack(spacing: 12) {
                    Text(field.label)
                    Spacer()
                    TextField(field.label, value: value, format: .number.precision(.fractionLength(0...3)))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 76).help(range)
                    Slider(value: value, in: field.range, step: field.step)
                        .accessibilityLabel(field.label).frame(width: 175).tint(Paint.mint)
                }.padding(.horizontal, 10).frame(height: 34).tile()
                    .disabled(session.testing)
            }
            if fields.first?.id == "gear2" {
                Text("Previewed loads at \(session.testGrade)% test slope in % grade")
                    .font(.callout).foregroundStyle(Paint.dim)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 6) {
                    ForEach(1...24, id: \.self) { gear in
                        let grade = Double(session.draft.grade(Double(session.testGrade), gear: gear, strength: nil)) / 100
                        Text("\(gear)  \(grade, format: .number.precision(.fractionLength(2)))")
                            .font(.callout.monospacedDigit()).padding(4).frame(maxWidth: .infinity).tile()
                    }
                }
            }
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Share a rated calibration to help improve defaults for this trainer and drivetrain in future updates.")
                .foregroundStyle(Paint.dim)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("Trainer model")
                    TextField("e.g. Wahoo KICKR CORE 2", text: $session.drivetrain.trainer).labelsHidden()
                }
                GridRow {
                    Text("Cog or cassette model")
                    TextField("e.g. Zwift Cog v2", text: $session.drivetrain.cog).labelsHidden()
                }
                GridRow {
                    Text("Physical chainring teeth")
                    TextField("e.g. 42", value: $session.drivetrain.chainringTeeth, format: .number).labelsHidden()
                }
                GridRow {
                    Text("Physical rear sprocket teeth")
                    TextField("e.g. 14", value: $session.drivetrain.cogTeeth, format: .number).labelsHidden()
                }
            }.textFieldStyle(.roundedBorder).padding(12).tile()
            Text("Enter model names and the teeth on the chainring and rear sprocket you used. Review is available after rating a trial with the current draft.")
                .font(.callout).foregroundStyle(Paint.dim)
            Button("Review calibration upload") {
                guard let payload = session.submission(id: previousSubmission?.id ?? UUID()) else { return }
                review = payload == previousSubmission ? payload : session.submission()
                confirmingUpload = review != nil
            }.buttonStyle(Press(accent: session.canShare, small: true)).disabled(!session.canShare || uploading)
            if uploading { ProgressView().controlSize(.small) }
            if !uploadMessage.isEmpty { Text(uploadMessage).font(.callout) }
        }
    }

    private func useTrainerModel(_ model: String?) {
        if connected, session.drivetrain.trainer.isEmpty, let model { session.drivetrain.trainer = model }
    }

    private func upload(_ payload: ShiftingSubmission) {
        guard !uploading else { return }
        previousSubmission = payload
        uploading = true
        uploadMessage = ""
        Task {
            defer { uploading = false }
            do {
                try await payload.upload()
                uploadMessage = "Calibration received. Thank you."
            } catch {
                uploadMessage = error.localizedDescription
            }
        }
    }
}

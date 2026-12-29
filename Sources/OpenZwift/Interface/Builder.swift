import SwiftUI

/// The builder uses the same one-based interval numbers in the table, graph,
/// and repeat controls. Copies go immediately after the selected set.
struct IntervalSet: Equatable {
    var first: Int
    var last: Int
    var copies = 1

    func contains(_ number: Int) -> Bool { number >= first && number <= last }

    func canInsert(in blocks: [Interval]) -> Bool {
        guard first > 0, last >= first, last <= blocks.count, copies > 0 else { return false }
        return copies <= (100 - blocks.count) / (last - first + 1)
    }

    @discardableResult
    func insert(in blocks: inout [Interval]) -> Bool {
        guard canInsert(in: blocks) else { return false }
        let source = blocks[(first - 1)..<last]
        let inserted = (0..<copies).flatMap { _ in
            source.map { block in
                var copy = block
                copy.id = UUID()
                return copy
            }
        }
        blocks.insert(contentsOf: inserted, at: last)
        return true
    }
}

extension Interval {
    /// Converting units is a power-preserving edit to the draft. The workout
    /// format stores whole percentages, so use the closest representable target.
    func converted(absolute fixed: Bool, ftp: Int) -> Interval? {
        guard valid, Rider.ftpRange.contains(ftp) else { return nil }
        guard fixed != absolute else { return self }
        var result = self
        result.absolute = fixed
        if fixed {
            result.percent = watts(ftp: ftp)
        } else {
            let nearest = Int((Double(percent * 100) / Double(ftp)).rounded())
            guard (20...250).contains(nearest) else { return nil }
            result.percent = nearest
            // Near the 800 W ceiling a neighbouring percentage can resolve
            // closer to the original target than the nearest raw percentage.
            if nearest < 250 {
                var higher = result
                higher.percent += 1
                if abs(higher.watts(ftp: ftp) - percent) < abs(result.watts(ftp: ftp) - percent) {
                    result = higher
                }
            }
        }
        return result
    }

    func isPowerLimited(ftp: Int, bias: Int = 0) -> Bool {
        guard valid, Rider.ftpRange.contains(ftp), (-30...30).contains(bias) else { return false }
        let watts = absolute ? Double(percent) : Double(ftp * percent) / 100
        return !(30...800).contains((watts * Double(100 + bias) / 100).rounded())
    }

    /// Retain the prescribed percentage through whole-watt rounding, except
    /// when a trainer limit changes the actual target.
    func powerLabel(ftp: Int, bias: Int = 0, wattsOnly: Bool = false) -> String {
        if percent == 0 { return "Self-paced" }
        guard valid, Rider.ftpRange.contains(ftp), (-30...30).contains(bias) else { return "–" }
        let target = watts(ftp: ftp, bias: bias)
        if wattsOnly { return "\(target) W" }
        let relative = Double(percent * (100 + bias)) / 100
        let ratio = absolute || isPowerLimited(ftp: ftp, bias: bias) ? Double(target * 100) / Double(ftp) : relative
        return "\(Int(ratio.rounded()))% · \(target) W"
    }

    /// Vertical movement represents watts. A relative interval stays relative
    /// so the same workout still scales to another rider's FTP.
    func adjustedTarget(by delta: Double, ftp: Int) -> Int {
        guard valid, ftp > 0, delta.isFinite else { return percent }
        let units = absolute ? delta : delta * 100 / Double(ftp)
        let range = absolute ? 30.0...800.0 : 20.0...250.0
        let target = Double(percent) + units.rounded()
        return Int(min(range.upperBound, max(range.lowerBound, target)))
    }
}

struct FTPConversion {
    let blocks: [Interval]
    private(set) var converted = 0
    private(set) var skipped = 0
    private(set) var maxChange = 0

    init(_ source: [Interval], ftp: Int) {
        var updated = source
        for (i, block) in source.enumerated() where block.absolute {
            guard let next = block.converted(absolute: false, ftp: ftp) else {
                skipped += 1
                continue
            }
            converted += 1
            maxChange = max(maxChange, abs(next.watts(ftp: ftp) - block.percent))
            updated[i] = next
        }
        blocks = updated
    }
}

struct Builder: View {
    @ObservedObject var game: Game
    @State private var draft: Workout
    @Environment(\.scenePhase) private var phase
    @State private var sending = false
    @State private var uploadError: String?
    @State private var baseline: Workout?
    @State private var pending: Workout?
    @State private var selection = IntervalSet(first: 2, last: 2)
    private var ftp: Int { game.library.rider.ftp }
    private var full: Bool { draft.blocks.count >= 100 }

    init(game: Game, initial: Workout = Workout(name: "New workout", blocks: [
        .init("Warm up", 180, 55), .init("Tempo", 300, 85), .init("Cool down", 120, 45)
    ])) {
        self.game = game
        _draft = State(initialValue: initial)
    }

    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 7) {
                toolbar
                targetInfo
                PowerEditor(blocks: $draft.blocks, ftp: ftp, selection: selection) {
                    focus($0, reader)
                }.frame(height: 92)
                HStack(spacing: 8) {
                    Text("#").frame(width: 32)
                    Text("INTERVAL").frame(width: 146, alignment: .leading)
                    Text("SECONDS").frame(width: 84)
                    Text("TARGET").frame(width: 168)
                    Text("AT \(ftp) W FTP").frame(width: 136)
                    Spacer()
                }.captionStyle()
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach($draft.blocks) { block in row(block, reader) }
                    }
                }
                repeatBar(reader)
            }
            .font(.system(size: 14))
            .disabled(sending)
            .task(id: phase) {
                if phase == .active { await game.watchCustomWorkouts() }
            }
            .alert("Couldn’t save to Companion", isPresented: Binding(
                get: { uploadError != nil }, set: { if !$0 { uploadError = nil } }
            )) { Button("OK") {} } message: { Text(uploadError ?? "") }
            .onAppear { if baseline == nil { baseline = draft } }
            .onChange(of: draft.id) { _, _ in focus(1, reader) }
            .alert("Discard unsaved workout edits?", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), presenting: pending) { next in
                Button("Keep editing", role: .cancel) {}
                Button("Discard and load", role: .destructive) { load(next) }
            } message: { next in Text("Loading “\(next.name)” will replace your current edits.") }
        }
    }

    private var targetInfo: some View {
        let conversion = FTPConversion(draft.blocks, ftp: ftp)
        return HStack(spacing: 10) {
            if let i = draft.blocks.firstIndex(where: { !$0.valid }) {
                Text("Check interval \(i+1). Use a name up to 28 characters, 5–10,800 s and 20–250% FTP or 30–800 W.")
                    .foregroundStyle(.yellow)
            } else if !draft.valid {
                Text("Use a workout name of 1–40 characters.").foregroundStyle(.yellow)
            } else {
                if conversion.converted > 0 {
                    Button { draft.blocks = conversion.blocks } label: {
                        Label("Convert \(conversion.converted) from W to % FTP", systemImage: "arrow.triangle.2.circlepath")
                            .fontWeight(.bold).foregroundStyle(Paint.mint)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(Paint.mint.opacity(0.13), in: Capsule())
                    }.buttonStyle(.plain)
                        .help("Convert fixed watts to the nearest whole percentage of your \(ftp) W FTP. Changes apply to this draft.")
                    if conversion.maxChange > 0 {
                        Text("Rounded by up to \(conversion.maxChange) W.")
                    } else { Text("Same power at \(ftp) W FTP.") }
                }
                if conversion.skipped > 0 {
                    Text("Outside 20–250% FTP · \(conversion.skipped) fixed").foregroundStyle(.yellow)
                } else if draft.blocks.contains(where: { $0.isPowerLimited(ftp: ftp) }) {
                    Text("Yellow targets are limited to 30–800 W.").foregroundStyle(.yellow)
                } else if conversion.converted == 0 {
                    Text("Drag bars to adjust power. % FTP scales with your FTP. Fixed W stays constant.").foregroundStyle(Paint.dim)
                }
            }
            Spacer(minLength: 0)
            Text("\(draft.blocks.count) / 100").digits(13).foregroundStyle(Paint.dim)
        }.font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 24)
    }

    private var toolbar: some View {
        let canSend = game.online.companion != nil && !game.companionWorkouts.contains { $0.id == draft.id }
        return HStack(spacing: 12) {
            TextField("Workout name", text: $draft.name).fieldStyle()
            Menu("Load") {
                Button("New workout") {
                    requestLoad(Workout(name: "New workout", blocks: [.init("Warm up", 180, 55)]))
                }
                if !game.companionWorkouts.isEmpty {
                    Section("Copy from Companion") {
                        ForEach(game.companionWorkouts) { item in
                            Button(item.name) { requestLoad(Workout(name: item.name, blocks: item.blocks)) }
                        }
                    }
                }
                if !game.library.workouts.isEmpty {
                    Section("On this device") {
                        ForEach(game.library.workouts) { item in Button(item.name) { requestLoad(item) } }
                    }
                }
                if let session = WorkoutLibrary.byID[game.selected.id] {
                    Button("Copy selected power targets") {
                        let name = String(session.workout.name.prefix(35)) + " copy"
                        requestLoad(Workout(name: name, blocks: session.workout.blocks))
                    }
                }
                Section("Start from a preset") {
                    ForEach(Workout.presets) { item in
                        Button(item.name) { requestLoad(Workout(name: item.name + " copy", blocks: item.blocks)) }
                    }
                }
            }.frame(width: 94)
            Text(durationText(draft.duration)).digits(18).foregroundStyle(Paint.mint)
            if game.library.workouts.contains(where: { $0.id == draft.id }) {
                Button("Save a copy") {
                    let name = String(draft.name.prefix(35)) + " copy"
                    game.saveWorkout(Workout(name: name, blocks: draft.blocks))
                }.buttonStyle(Press(small: true)).disabled(!draft.valid)
                    .help("Save as a separate workout and keep the original.")
            }
            Button("Save on device") { game.saveWorkout(draft) }
                .buttonStyle(Press(accent: !canSend, small: true)).disabled(!draft.valid)
            if canSend {
                Button(sending ? "Saving…" : "Save to Companion") { sendDraft() }
                    .buttonStyle(Press(accent: true, small: true)).disabled(!draft.valid)
                    .help("Create a workout in your account for all your signed-in devices.")
            }
        }
    }

    private func sendDraft() {
        guard let client = game.online.companion, !sending else { return }
        let workout = draft
        sending = true
        Task { @MainActor in
            defer { sending = false }
            do {
                try await client.saveWorkout(workout)
                guard client.token == game.online.identity?.token else { return }
                game.replaceCompanionWorkouts([workout] + game.companionWorkouts.filter { $0.id != workout.id })
                guard game.preview, game.panel == .workouts else { return }
                game.selected = workout
                game.mode = .workout
                game.panel = .setup
            } catch {
                uploadError = error.localizedDescription
            }
        }
    }

    private func requestLoad(_ next: Workout) {
        if draft == baseline { load(next) } else { pending = next }
    }

    private func load(_ next: Workout) {
        selection = IntervalSet(first: 1, last: 1)
        baseline = next
        draft = next
    }

    private func focus(_ number: Int, _ reader: ScrollViewProxy) {
        guard draft.blocks.indices.contains(number - 1) else { return }
        selection = IntervalSet(first: number, last: number)
        let id = draft.blocks[number - 1].id
        DispatchQueue.main.async { reader.scrollTo(id) }
    }

    private func repeatBar(_ reader: ScrollViewProxy) -> some View {
        let fits = selection.canInsert(in: draft.blocks)
        return HStack(spacing: 9) {
            Button {
                draft.blocks.append(Interval("Effort", 60, 100))
                focus(draft.blocks.count, reader)
            } label: { Label("Add interval", systemImage: "plus") }
                .buttonStyle(Press(small: true)).disabled(full)
            Spacer()
            Text("Repeat").foregroundStyle(Paint.dim)
            boundMenu(first: true, reader)
            Text("to").foregroundStyle(Paint.dim)
            boundMenu(first: false, reader)
            Stepper("\(selection.copies) more", value: $selection.copies, in: 1...99)
                .monospacedDigit().frame(width: 93)
            Button(fits ? "Insert set" : "Over 100") {
                let next = selection.last + 1
                if selection.insert(in: &draft.blocks) { focus(next, reader) }
            }.buttonStyle(Press(small: true)).disabled(!fits)
        }
    }

    private func boundMenu(first: Bool, _ reader: ScrollViewProxy) -> some View {
        Menu("#\(first ? selection.first : selection.last)") {
            ForEach(Array(draft.blocks.enumerated()), id: \.element.id) { index, block in
                Button("\(index+1) · \(block.name)") {
                    if first {
                        selection.first = index + 1
                        selection.last = max(selection.first, selection.last)
                    } else {
                        selection.last = index + 1
                        selection.first = min(selection.first, selection.last)
                    }
                    reader.scrollTo(block.id)
                }
            }
        }.frame(width: 67).accessibilityLabel(first ? "First interval" : "Last interval")
    }

    private func row(_ binding: Binding<Interval>, _ reader: ScrollViewProxy) -> some View {
        let block = binding.wrappedValue
        let i = draft.blocks.firstIndex { $0.id == block.id } ?? 0
        let selected = selection.contains(i + 1)
        return HStack(spacing: 8) {
            Button { focus(i + 1, reader) } label: {
                Text("\(i + 1)").digits(13).foregroundStyle(selected ? .white : Paint.dim)
                    .frame(width: 32, height: 32).tile(selected)
            }.buttonStyle(.plain)
            TextField("Name", text: binding.name).fieldStyle().frame(width: 146)
            TextField("Time", value: binding.seconds, format: .number.grouping(.never)).fieldStyle().frame(width: 84)
            TextField("Target", value: binding.percent, format: .number.grouping(.never)).fieldStyle().frame(width: 66)
            Picker("Units", selection: Binding(get: { binding.wrappedValue.absolute }, set: { fixed in
                if let next = binding.wrappedValue.converted(absolute: fixed, ftp: ftp) { binding.wrappedValue = next }
            })) {
                Text("% FTP").tag(false).disabled(block.converted(absolute: false, ftp: ftp) == nil)
                Text("Fixed W").tag(true)
            }.labelsHidden().frame(width: 94).disabled(!block.valid)
                .help("Switch units using your \(ftp) W FTP. Percentages round to the nearest whole number.")
            let limited = block.isPowerLimited(ftp: ftp)
            Text(block.valid ? block.powerLabel(ftp: ftp) : "–")
                .digits(14).foregroundStyle(block.valid && !limited ? Paint.mint : .yellow).frame(width: 136)
                .help(limited ? "Target limited to 30–800 W." : "Target power at your current FTP.")
            Spacer()
            IconButton(icon: "chevron.up", label: "Move up", size: 31) {
                draft.blocks.swapAt(i, i-1)
                focus(i, reader)
            }.disabled(i == 0)
            IconButton(icon: "chevron.down", label: "Move down", size: 31) {
                draft.blocks.swapAt(i, i+1)
                focus(i + 2, reader)
            }.disabled(i+1 == draft.blocks.count)
            IconButton(icon: "plus.square.on.square", label: "Duplicate interval", size: 31) {
                if IntervalSet(first: i+1, last: i+1).insert(in: &draft.blocks) { focus(i+2, reader) }
            }.disabled(full)
            IconButton(icon: "trash", label: "Remove interval", size: 31) {
                draft.blocks.remove(at: i)
                focus(min(i + 1, draft.blocks.count), reader)
            }.disabled(draft.blocks.count <= 1)
        }.id(block.id)
    }
}

private struct PowerEditor: View {
    @Binding var blocks: [Interval]
    let ftp: Int
    let selection: IntervalSet
    let select: (Int) -> Void

    // Keep the original value and axis range stable for the whole drag.
    private struct Edit {
        let original: Interval
        let ceiling: Double
    }
    @State private var edit: Edit?

    var body: some View {
        let powers = blocks.map { $0.valid ? $0.watts(ftp: ftp) : 0 }
        let peak = Double(max(ftp, powers.max() ?? 0))
        let ceiling = edit?.ceiling ?? min(850, ceil(peak * 1.25 / 25) * 25)
        let times = blocks.map { min(10800, max(5, $0.seconds)) }
        let total = times.reduce(0, +)
        return GeometryReader { proxy in
            let width = proxy.size.width - 64
            let height = proxy.size.height - 18
            Canvas { context, _ in
                let base = height + 9
                var x: CGFloat = 56
                for (i, watts) in powers.enumerated() {
                    let span = width * Double(times[i]) / Double(total)
                    let top = base - max(4, height * Double(watts) / ceiling)
                    let rect = CGRect(x: x, y: top, width: max(1, span - 2), height: base - top)
                    let bar = Path(roundedRect: rect, cornerRadius: 3)
                    let zone = Paint.zone(Double(watts) / Double(ftp))
                    let selected = selection.contains(i + 1)
                    let color = watts > 0 ? Paint.zones[zone] : Paint.pink
                    context.fill(bar, with: .color(color.opacity(selected ? 1 : 0.73)))
                    if selected { context.stroke(bar, with: .color(.white), lineWidth: 1.5) }
                    if watts > 0 && rect.width >= 65 && rect.height >= 15 {
                        let text = rect.width >= 128 ? blocks[i].powerLabel(ftp: ftp) : "\(watts) W"
                        let label = Text(text).font(.system(size: rect.height < 20 ? 11 : 13, weight: .heavy))
                            .foregroundColor(zone == 0 || zone == 6 ? .white : Paint.ink)
                        context.draw(label, at: CGPoint(x: rect.midX, y: rect.midY))
                    }
                    x += span
                }
                let y = base - height * Double(ftp) / ceiling
                var ftpLine = Path()
                ftpLine.move(to: CGPoint(x: 54, y: y))
                ftpLine.addLine(to: CGPoint(x: 56 + width, y: y))
                context.stroke(ftpLine, with: .color(.white.opacity(0.55)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                let axis = Text("FTP").font(.system(size: 11, weight: .bold)).foregroundColor(Paint.dim)
                context.draw(axis, at: CGPoint(x: 28, y: y))
                if y < base - 18 {
                    let zero = Text("0 W").font(.system(size: 11)).foregroundColor(Paint.dim)
                    context.draw(zero, at: CGPoint(x: 28, y: base - 3))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                guard width > 0, height > 0 else { return }
                if edit == nil {
                    let fraction = (gesture.startLocation.x - 56) / width
                    guard (0...1).contains(fraction) else { return }
                    var second = Int(fraction * Double(total))
                    guard let i = times.indices.first(where: { index in
                        second -= times[index]
                        return second < 0
                    }) else { return }
                    select(i + 1)
                    edit = Edit(original: blocks[i], ceiling: ceiling)
                }
                guard let edit,
                      let i = blocks.firstIndex(where: { $0.id == edit.original.id }) else { return }
                let delta = -gesture.translation.height * edit.ceiling / height
                blocks[i].percent = edit.original.adjustedTarget(by: delta, ftp: ftp)
            }.onEnded { _ in edit = nil })
        }
        .background(Paint.ink.opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
    }
}

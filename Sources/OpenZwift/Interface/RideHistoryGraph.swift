import SwiftUI

enum RideHistoryRange: String, CaseIterable {
    case five, fifteen, thirty, ride

    var seconds: Int? {
        switch self {
        case .five: 300
        case .fifteen: 900
        case .thirty: 1800
        case .ride: nil
        }
    }

    var title: String { seconds.map { "\($0 / 60) min" } ?? "Full ride" }
}

/// Use the same one-second recording as the small graph. A pause doesn't
/// advance this clock, and a restored ride already contains its history.
struct RideHistoryData {
    struct Readings {
        let watts, heart, cadence: Int?

        init(_ point: RidePoint) {
            watts = point.watts
            heart = point.heart.flatMap { $0 > 0 ? $0 : nil }
            cadence = point.cadence.flatMap { $0 >= 0 ? $0 : nil }
        }

        init(watts: Int?, heart: Int?, cadence: Int?) {
            self.watts = watts
            self.heart = heart
            self.cadence = cadence
        }
    }

    struct Column {
        let first, last, watts, peak: Int
        let heart, cadence: Int?
    }

    let points: ArraySlice<RidePoint>
    let columns: [Column]
    let average: Readings
    let ftp, powerCeiling, sensorCeiling: Int
    let start, end: Int
    var span: Int { end - start }

    init(points: [RidePoint], ftp: Int, range: RideHistoryRange, width: Int, rideMean: Int? = nil) {
        self.ftp = max(1, ftp)
        let samples = points.suffix(range.seconds ?? points.count)
        self.points = samples
        end = samples.last?.second ?? 0
        start = end - max(60, samples.count)

        // Keep one-second sprints visible even when hours of riding share
        // a few hundred pixels. Compute the averages before reducing the data.
        let count = min(max(1, width), samples.count)
        var bars = [Column]()
        bars.reserveCapacity(count)
        var power = 0, pulse = 0, heartCount = 0, rpm = 0, cadenceCount = 0
        var maxPower = self.ftp * 3 / 2, maxSensor = 200
        for i in 0..<count {
            let from = samples.startIndex + i * samples.count / count
            let to = samples.startIndex + (i + 1) * samples.count / count
            var sum = 0, peak = 0, hearts = 0, cadences = 0
            let heartBefore = heartCount, cadenceBefore = cadenceCount
            for point in samples[from..<to] {
                sum += point.watts
                peak = max(peak, point.watts)
                if let value = point.heart, value > 0 {
                    heartCount += 1
                    hearts += value
                    maxSensor = max(maxSensor, value)
                }
                if let value = point.cadence, value >= 0 {
                    cadenceCount += 1
                    cadences += value
                    maxSensor = max(maxSensor, value)
                }
            }
            power += sum
            pulse += hearts
            rpm += cadences
            maxPower = max(maxPower, peak)
            let n = to - from
            // A missing second breaks its trace even in a compressed column.
            bars.append(Column(first: samples[from].second, last: samples[to - 1].second,
                               watts: (sum + n / 2) / n, peak: peak,
                               heart: heartCount - heartBefore == n ? (hearts + n / 2) / n : nil,
                               cadence: cadenceCount - cadenceBefore == n ? (cadences + n / 2) / n : nil))
        }
        columns = bars
        powerCeiling = ((maxPower + 49) / 50) * 50
        sensorCeiling = ((maxSensor + 19) / 20) * 20
        // The full activity also has an integrated mean, including changes
        // within a recorded second. Match the bike computer for that range.
        let sampled = samples.isEmpty ? nil : (power + samples.count / 2) / samples.count
        average = Readings(watts: range == .ride ? rideMean ?? sampled : sampled,
                           heart: heartCount > 0 ? (pulse + heartCount / 2) / heartCount : nil,
                           cadence: cadenceCount > 0 ? (rpm + cadenceCount / 2) / cadenceCount : nil)
    }

    func point(at fraction: Double) -> RidePoint? {
        guard !points.isEmpty, fraction.isFinite, start >= 0 || fraction * Double(span) >= Double(-start) else { return nil }
        let offset = Int((Double(span) * (1 - min(1, max(0, fraction)))).rounded(.down))
        return points[points.endIndex - 1 - min(points.count - 1, offset)]
    }
}

/// The HUD refreshes between samples. Array equality can reuse the recording's
/// shared storage until a new point arrives. Don't rescan the ride on each tick.
struct RideHistoryGraph: View, Equatable {
    let points: [RidePoint]
    let ftp: Int
    let rideMean: Int?
    let range: RideHistoryRange
    let settings: RideHUDSettings

    let compact: Bool

    @MainActor init(ride: Ride, settings: RideHUDSettings, compact: Bool) {
        self.settings = settings
        self.compact = compact
        range = settings.graphRange
        points = ride.points
        ftp = ride.rider.ftp
        rideMean = range == .ride && !points.isEmpty ? ride.meanPower : nil
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.compact == rhs.compact && lhs.range == rhs.range && lhs.ftp == rhs.ftp && lhs.rideMean == rhs.rideMean &&
            lhs.settings === rhs.settings && lhs.points == rhs.points
    }

    var body: some View {
        GeometryReader { proxy in
            let width = Int(proxy.size.width - (compact ? 8 : 96))
            let data = RideHistoryData(points: points, ftp: ftp, range: range, width: width, rideMean: rideMean)
            if compact {
                CompactHistory(data: data, range: range, settings: settings)
            } else {
                HistoryPanel(data: data, range: range, settings: settings)
            }
        }.frame(height: compact ? 91 : 140)
    }
}

private struct CompactHistory: View {
    let data: RideHistoryData
    let range: RideHistoryRange
    let settings: RideHUDSettings

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { settings.showGraph = true } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(Paint.mint)
                        Text(range.title).digits(13)
                        Spacer(minLength: 0)
                        Text("AVG").captionStyle()
                        Text((data.average.watts.map(String.init) ?? "–") + " W").digits(14)
                    }.frame(height: 36).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Expand ride graph, \(range.title)").help("Expand ride graph  ·  ⇧G")
                Button { settings.closeGraph() } label: {
                    Image(systemName: "xmark").frame(width: 34, height: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close compact graph").help("Close compact graph")
            }.font(.system(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
            Canvas { context, size in
                let plot = CGRect(x: 4, y: 3, width: max(1, size.width - 8), height: size.height - 21)
                data.draw(in: &context, plot: plot, heart: settings.graphHeart,
                          cadence: settings.graphCadence, selection: nil, compact: true)
            }.accessibilityLabel("Ride history, average \(data.average.watts.map(String.init) ?? "–") watts")
        }
    }
}

private struct HistoryPanel: View {
    let data: RideHistoryData
    let range: RideHistoryRange
    let settings: RideHUDSettings
    @State private var cursor: Double?
    @GestureState private var drag: Double?

    var body: some View {
        let selection = (drag ?? cursor).flatMap(data.point)
        let values = selection.map(RideHistoryData.Readings.init) ?? data.average
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(selection.map { durationText($0.second) } ?? "AVG")
                    .digits(13).foregroundStyle(selection == nil ? Paint.dim : .white)
                    .frame(width: 69, alignment: .trailing)
                metric("bolt.fill", "Power", values.watts, "W", Paint.orange)
                sensor("heart.fill", "Heart rate", values.heart, "bpm", Paint.pink, settings.graphHeart) {
                    settings.graphHeart.toggle()
                }
                sensor("metronome.fill", "Cadence", values.cadence, "rpm", Paint.mint, settings.graphCadence) {
                    settings.graphCadence.toggle()
                }
                Spacer(minLength: 0)
                Button { settings.dockGraph() } label: {
                    Label("Compact", systemImage: "arrow.up.left")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.mint)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Paint.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                        .frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Compact graph under live power").help("Move the graph under live power")
                HStack(spacing: 1) {
                    ForEach(RideHistoryRange.allCases, id: \.self) { item in
                        Button { settings.graphRange = item } label: {
                            Text(item.title).digits(13)
                                .frame(width: item == .ride ? 81 : 65, height: 28)
                                .foregroundStyle(item == range ? Paint.ink : .white)
                                .background(item == range ? Paint.mint : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .frame(height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(item == .ride ? "Full ride" : "Last \(item.title)")
                            .accessibilityAddTraits(item == range ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 3)
                .background { RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.23)).frame(height: 34) }
                Button { settings.closeGraph() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Hide ride graph").help("Hide ride graph  ·  ⇧G")
            }.padding(.horizontal, 6)
            GeometryReader { proxy in
                let plot = CGRect(x: 57, y: 3, width: max(1, proxy.size.width - 96), height: proxy.size.height - 25)
                let fraction = { (x: CGFloat) in Double((x - plot.minX) / plot.width) }
                Canvas { context, _ in
                    data.draw(in: &context, plot: plot, heart: settings.graphHeart,
                              cadence: settings.graphCadence, selection: selection)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): cursor = fraction(point.x)
                    case .ended: cursor = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 0).updating($drag) { value, state, _ in
                    state = fraction(value.location.x)
                })
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Ride history, power by zone. Dashed line at FTP, \(data.ftp) watts.")
            .accessibilityHint("Choose a duration to change the averages above.")
        }
    }

    private func metric(_ symbol: String, _ label: String, _ value: Int?, _ unit: String, _ tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 14, weight: .bold))
            Text(value.map(String.init) ?? "–").digits(18)
            Text(unit).digits(12).foregroundStyle(Paint.dim)
        }.lineLimit(1).minimumScaleFactor(0.82).frame(width: 100)
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
            .accessibilityValue(value.map { "\($0) \(unit)" } ?? "No data")
    }

    private func sensor(_ symbol: String, _ label: String, _ value: Int?, _ unit: String,
                        _ tint: Color, _ enabled: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 1) {
                metric(symbol, label, value, unit, tint)
                Image(systemName: enabled ? "eye.fill" : "eye.slash")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(enabled ? tint : Paint.dim)
            }.padding(.horizontal, 9).frame(height: 28)
                .background(enabled ? tint.opacity(0.15) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help((enabled ? "Hide " : "Show ") + label.lowercased() + " line")
            .accessibilityLabel(label + " line")
            .accessibilityValue((value.map { "\($0) \(unit), " } ?? "No data, ") + (enabled ? "shown" : "hidden"))
    }
}

private extension RideHistoryData {
    func draw(in context: inout GraphicsContext, plot: CGRect, heart: Bool, cadence: Bool, selection: RidePoint?,
              compact: Bool = false) {
        func x(_ second: Int) -> CGFloat { plot.minX + plot.width * CGFloat(second - start) / CGFloat(span) }
        func y(_ watts: Int) -> CGFloat { plot.maxY - plot.height * CGFloat(watts) / CGFloat(powerCeiling) }
        func label(_ text: String, _ color: Color = Paint.dim) -> Text {
            Text(text).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundColor(color)
        }
        let desired = Double(span) * (compact ? 76 : 112) / plot.width
        let tick = [5, 10, 15, 30, 60, 120, 180, 300, 600, 900, 1800, 3600].first { Double($0) >= desired }
            ?? (Int(ceil(desired / 3600)) * 3600)
        let first = max(0, (start + tick - 1) / tick * tick)
        for t in stride(from: first, to: end, by: tick) where x(t) < plot.maxX - 56 {
            context.fill(Path(CGRect(x: x(t), y: plot.minY, width: 1, height: plot.height)), with: .color(Paint.line))
            let labelX = compact ? max(plot.minX + 23, x(t)) : x(t)
            context.draw(label(durationText(t)), at: CGPoint(x: labelX, y: plot.maxY + 11))
        }
        context.draw(label("Now", .white), at: CGPoint(x: plot.maxX, y: plot.maxY + 11), anchor: compact ? .trailing : .center)
        if !compact {
            context.draw(label("\(powerCeiling) W"), at: CGPoint(x: plot.minX - 7, y: plot.minY), anchor: .trailing)
        }

        if columns.isEmpty {
            context.draw(label("Waiting for ride data", .white), at: CGPoint(x: plot.midX, y: plot.midY))
            return
        }
        var bands = Array(repeating: Path(), count: Paint.zones.count)
        var peaks = Path()
        for column in columns {
            let left = x(column.first - 1), width = x(column.last) - left
            let top = y(column.watts)
            let zone = Paint.zone(Double(column.watts) / Double(ftp))
            // A fine hairline preserves the high point of each compressed bar.
            if column.peak > column.watts {
                peaks.addRect(CGRect(x: left, y: y(column.peak), width: width, height: top - y(column.peak)))
            }
            bands[zone].addRect(CGRect(x: left, y: top, width: width + 0.3, height: max(1, plot.maxY - top)))
        }
        for (index, band) in bands.enumerated() where !band.isEmpty {
            let color = Paint.zones[index]
            context.fill(band, with: .linearGradient(.init(colors: [color, color.opacity(0.55)]),
                                                      startPoint: CGPoint(x: 0, y: plot.midY),
                                                      endPoint: CGPoint(x: 0, y: plot.maxY)))
        }
        context.fill(peaks, with: .color(.white.opacity(0.45)))
        let ftpY = y(ftp)
        if !compact {
            context.draw(label("FTP", .white), at: CGPoint(x: plot.minX - 7, y: ftpY), anchor: .trailing)
        }
        let guide = Path {
            $0.move(to: CGPoint(x: plot.minX, y: ftpY))
            $0.addLine(to: CGPoint(x: plot.maxX, y: ftpY))
        }
        context.stroke(guide, with: .color(.white.opacity(0.68)), style: .init(lineWidth: 1, dash: [4, 4]))
        if !compact && (heart || cadence) {
            context.draw(label("\(sensorCeiling)"), at: CGPoint(x: plot.maxX + 6, y: plot.minY), anchor: .leading)
        }

        func trace(_ value: KeyPath<Column, Int?>, _ color: Color, _ dash: [CGFloat]) {
            var path = Path(), dots = Path()
            var previous: Int?
            for column in columns {
                guard let reading = column[keyPath: value] else { previous = nil; continue }
                let point = CGPoint(x: (x(column.first - 1) + x(column.last)) / 2,
                                    y: plot.maxY - plot.height * CGFloat(reading) / CGFloat(sensorCeiling))
                if previous == column.first - 1 {
                    path.addLine(to: point)
                } else {
                    path.move(to: point)
                    dots.addEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
                }
                previous = column.last
                if column.last == end {
                    dots.addEllipse(in: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
                }
            }
            context.stroke(path, with: .color(Paint.ink.opacity(0.88)),
                           style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: dash))
            context.stroke(path, with: .color(color),
                           style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
            context.fill(dots, with: .color(color))
        }
        if cadence { trace(\.cadence, Paint.mint, [5, 5]) }
        if heart { trace(\.heart, Paint.pink, []) }
        if let selection {
            let center = (x(selection.second - 1) + x(selection.second)) / 2
            context.fill(Path(CGRect(x: center - 0.75, y: plot.minY, width: 1.5, height: plot.height)), with: .color(.white))
            let marker = Path(ellipseIn: CGRect(x: center - 4, y: y(selection.watts) - 4, width: 8, height: 8))
            context.fill(marker, with: .color(.white))
            context.stroke(marker, with: .color(Paint.ink), lineWidth: 1.5)
        }
    }
}

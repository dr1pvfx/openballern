import SwiftUI

struct Stats: View {
    @ObservedObject var game: Game
    @State private var period = RiderStats.Period.month
    @State private var metric = TrainingMetric.distance

    var body: some View {
        let data = RiderStats(history: game.library.history, riderID: game.library.rider.id, period: period)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Text(data.totals.count == 1 ? "1 ride" : "\(data.totals.count) rides").digits(21)
                Text(data.activeDays == 1 ? "1 active day" : "\(data.activeDays) active days")
                    .foregroundStyle(Paint.dim)
                if data.totals.laps > 0 {
                    Label(data.totals.laps == 1 ? "1 lap" : "\(data.totals.laps) laps", systemImage: "flag.checkered")
                        .foregroundStyle(Paint.orange)
                        .help("Complete laps across all worlds")
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(RiderStats.Period.allCases, id: \.self) { choice in
                        Button {
                            period = choice
                        } label: {
                            Text(choice == .all ? "All time" : "\(choice.rawValue) days")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 78, height: 31)
                                .foregroundStyle(period == choice ? .white : Paint.dim)
                                .tile(period == choice)
                        }.buttonStyle(.plain)
                    }
                }
            }.font(.system(size: 14, weight: .semibold)).frame(height: 32)
            HStack(spacing: 9) {
                ForEach(TrainingMetric.allCases, id: \.self) { item in
                    Button {
                        metric = item
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Image(systemName: item.icon).foregroundStyle(metric == item ? Paint.orange : Paint.mint)
                                Text(item.rawValue.uppercased()).captionStyle().minimumScaleFactor(0.85)
                            }
                            Text(item.formatted(data.totals)).digits(22).minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .tile(metric == item)
                    }.buttonStyle(.plain).help(item == .calories
                        ? "Estimated from rider power at 22% cycling efficiency"
                        : "Chart \(item.rawValue.lowercased()) over time")
                }
            }
            HStack(spacing: 12) {
                TrainingTrend(data: data, metric: metric, period: period)
                    .id(period)
                PersonalBests(rides: data.rides, world: game.preview ? game.world : game.ride.world).frame(width: 282)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private enum TrainingMetric: String, CaseIterable {
    case distance = "Distance", time = "Ride time", climb = "Climbing", power = "Avg power", work = "Work"
    case calories = "Calories"

    var icon: String {
        switch self {
        case .distance: return "road.lanes"
        case .time: return "stopwatch"
        case .climb: return "mountain.2.fill"
        case .power: return "bolt.fill"
        case .work: return "gearshape.2.fill"
        case .calories: return "flame.fill"
        }
    }

    var unit: String {
        switch self {
        case .distance: return "km"
        case .time: return "min"
        case .climb: return "m"
        case .power: return "W"
        case .work: return "kJ"
        case .calories: return "kcal"
        }
    }

    func value(_ totals: RiderStats.Totals) -> Double {
        switch self {
        case .distance: return totals.meters / 1000
        case .time: return Double(totals.seconds) / 60
        case .climb: return totals.climb
        case .power: return totals.average
        case .work: return Double(totals.work)
        case .calories: return Double(totals.estimatedCalories)
        }
    }

    func formatted(_ totals: RiderStats.Totals) -> String {
        if self == .time { return durationText(totals.seconds) }
        if self == .power && totals.seconds == 0 { return "—" }
        let amount = value(totals)
        let precision = self == .distance ? (amount < 1 ? 2 : 1) : 0
        return amount.formatted(.number.precision(.fractionLength(precision))) + " " + unit
    }
}

private struct TrainingTrend: View {
    let data: RiderStats
    let metric: TrainingMetric
    let period: RiderStats.Period
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(metric.rawValue + (data.daysPerBucket == 1 ? " by day" : " by \(data.daysPerBucket)-day period") + " · " + metric.unit)
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                if period != .all, metric.value(data.previous) > 0, data.totals.count > 0 {
                    let change = (metric.value(data.totals) / metric.value(data.previous) - 1) * 100
                    let delta = change.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always()))
                    Text("\(delta)% vs prior \(period.rawValue)d")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(change > 0 ? Paint.mint : Paint.dim)
                        .help("Previous \(period.rawValue) days · " + metric.formatted(data.previous))
                }
            }
            if data.totals.count > 0 {
                let latest = data.buckets.lastIndex(where: { $0.totals.count > 0 }) ?? 0
                let selected = min(hovered ?? latest, data.buckets.count - 1)
                let bucket = data.buckets[selected]
                GeometryReader { proxy in
                    Canvas { context, size in
                        draw(&context, size: size, selected: selected)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let span = max(1, proxy.size.width - labelWidth)
                            let i = Int((point.x - labelWidth) * Double(data.buckets.count) / span)
                            hovered = max(0, min(data.buckets.count - 1, i))
                        case .ended: hovered = nil
                        }
                    }
                }
                .accessibilityLabel("\(metric.rawValue) trend")
                .accessibilityValue("\(bucketTitle(bucket)), \(metric.formatted(bucket.totals))")
                HStack(spacing: 8) {
                    Circle().fill(Paint.orange).frame(width: 8, height: 8)
                    Text(bucketTitle(bucket))
                    Text(bucket.totals.count == 1 ? "·  1 ride" : "·  \(bucket.totals.count) rides")
                        .foregroundStyle(Paint.dim)
                    Spacer()
                    Text(metric.formatted(bucket.totals)).digits(16)
                }.font(.system(size: 13, weight: .semibold))
            } else {
                VStack(spacing: 9) {
                    Image(systemName: "figure.indoor.cycle").font(.system(size: 34)).foregroundStyle(Paint.mint)
                    Text(data.rides.isEmpty ? "Your first ride starts the chart" : "No rides in this period")
                        .font(.system(size: 17, weight: .bold))
                    Text(data.rides.isEmpty ? "Finish a Bluetooth ride to see your progress." : "Choose All time to see your earlier rides.")
                        .font(.system(size: 13)).foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
    }

    private let labelWidth: CGFloat = 56

    private func bucketTitle(_ bucket: RiderStats.Bucket) -> String {
        if bucket.start == bucket.lastDay {
            return bucket.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return bucket.start.formatted(.dateTime.month(.abbreviated).day()) + " – "
            + bucket.lastDay.formatted(.dateTime.year().month(.abbreviated).day())
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, selected: Int) {
        let values = data.buckets.map { metric.value($0.totals) }
        let maximum = max(0.01, values.max() ?? 0)
        let base = size.height - 23
        let span = max(1, size.width - labelWidth)
        let step = span / CGFloat(values.count)
        let height = max(1, base - 12)
        let width = min(32, step * 0.72)
        func label(_ value: String) -> Text {
            Text(value).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundColor(Paint.dim)
        }
        for tick in 0...3 {
            let ratio = Double(tick) / 3
            let y = base - ratio * height
            let digits = maximum < 0.1 ? 3 : maximum < 1 ? 2 : maximum < 10 ? 1 : 0
            let number = (maximum * ratio).formatted(.number.precision(.fractionLength(0...digits)))
            context.draw(label(number), at: .init(x: labelWidth - 10, y: y), anchor: .trailing)
            let line = CGRect(x: labelWidth, y: y, width: span, height: 1)
            context.fill(Path(line), with: .color(Paint.line))
        }

        let shortWeek = values.count == 7 && data.daysPerBucket == 1
        let tickCount = shortWeek ? 7 : 5
        let ticks = Set((0..<tickCount).map { $0 * (values.count - 1) / (tickCount - 1) })
        for (i, value) in values.enumerated() {
            let x = labelWidth + step * (Double(i) + 0.5)
            let h = value > 0 ? max(2, height * value / maximum) : 0
            let rect = CGRect(x: x - width / 2, y: base - h, width: width, height: h)
            let tint = i == selected ? Paint.orange : Paint.mint
            context.fill(Path(roundedRect: rect, cornerRadius: min(4, width / 4)),
                         with: .linearGradient(.init(colors: [tint, tint.opacity(0.42)]),
                            startPoint: .init(x: x, y: rect.minY), endPoint: .init(x: x, y: base)))
            if i == selected && value == 0 {
                let dot = CGRect(x: x - 3.5, y: rect.minY - 3.5, width: 7, height: 7)
                context.fill(Path(ellipseIn: dot), with: .color(Paint.orange))
            }
            if ticks.contains(i) {
                let date = data.buckets[i].lastDay
                let title: String
                if shortWeek { title = date.formatted(.dateTime.weekday(.abbreviated)) }
                else if data.daysPerBucket >= 91 { title = date.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) }
                else { title = date.formatted(.dateTime.month(.abbreviated).day()) }
                context.draw(label(title), at: .init(x: min(x, size.width - 24), y: base + 15))
            }
        }
    }
}

private struct PersonalBests: View {
    let rides: [RideSummary]
    let world: RideWorld

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Personal bests", systemImage: "trophy.fill").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.yellow)
                Spacer()
                Text("ALL TIME").captionStyle()
            }.padding(.bottom, 8)
            let peak = rides.max { $0.peak < $1.peak }
            record("Peak power", peak, peak.map { "\($0.peak) W" })
            row("5 sec", watts: \.best5s)
            row("1 min", watts: \.best1min)
            row("5 min", watts: \.best5min)
            row("20 min", watts: \.best20min)
            Divider().padding(.vertical, 4)
            let lap = rides.filter { $0.courseID == world.rawValue && $0.assisted != true && $0.analytics?.bestLap != nil }
                .min { ($0.analytics?.bestLap ?? .infinity) < ($1.analytics?.bestLap ?? .infinity) }
            let lapTitle = world.track == nil ? "\(world.name) lap" : "\(world.distanceLabel) lap"
            record(lapTitle, lap, lap?.analytics?.bestLap.map {
                world == .glenmore ? String(format: "%.2f s", $0) : durationText(Int($0.rounded()))
            })
                .help("\(world.name) · \(world.distanceLabel) per lap")
            let distance = rides.max { $0.distance < $1.distance }
            record("Distance", distance, distance.map { ($0.distance / 1000).formatted(.number.precision(.fractionLength(2))) + " km" })
            let time = rides.max { $0.duration < $1.duration }
            record("Ride time", time, time.map { durationText($0.duration) })
            let ascent = rides.max { $0.ascent < $1.ascent }
            record("Most ascent", ascent, ascent.map { "\(Int($0.ascent.rounded())) m" })
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).tile()
    }

    private func row(_ title: String, watts: KeyPath<RideAnalytics, Int?>) -> some View {
        func power(_ ride: RideSummary) -> Int? { ride.analytics?[keyPath: watts] }
        let ride = rides.max { (power($0) ?? -1) < (power($1) ?? -1) }
        let best = ride.flatMap(power)
        return record(title, best == nil ? nil : ride, best.map { "\($0) W" })
    }

    private func record(_ title: String, _ ride: RideSummary?, _ value: String?) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            Text(ride?.date.formatted(.dateTime.month(.abbreviated).day()) ?? "")
                .foregroundStyle(Paint.dim).font(.system(size: 12))
            Text(value ?? "—").digits(15).minimumScaleFactor(0.7)
                .foregroundStyle(value == nil ? Paint.dim : .white)
                .frame(width: 84, alignment: .trailing)
        }
        .frame(maxHeight: .infinity)
        .help(ride.map { $0.title + " · " + $0.date.formatted(date: .abbreviated, time: .shortened) }
               ?? "Complete this effort during a Bluetooth ride to set a record.")
    }
}

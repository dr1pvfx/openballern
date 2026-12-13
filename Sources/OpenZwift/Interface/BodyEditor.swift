import SwiftUI

/// Keep partial edits out of the saved profile and let comma-decimal and
/// point-decimal keyboards both work without a formatter swallowing input.
struct BodyDraft: Equatable {
    var height, weight, percent, age: String
    var source: BodyProfile.Source
    var sex: BodyProfile.Sex?

    init(_ rider: Rider) {
        let saved = rider.bodyProfile ?? BodyProfile()
        func number(_ value: Double) -> String {
            value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        }
        height = String(saved.height)
        weight = number(rider.weight)
        source = saved.source
        percent = saved.percent.map(number) ?? ""
        age = saved.age.map(String.init) ?? ""
        sex = saved.sex
    }

    private func number(_ text: String) -> Double? {
        let decimal = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard decimal.allSatisfy({ $0.isNumber || $0 == "." }), let n = Double(decimal), n.isFinite else { return nil }
        return n
    }

    var kg: Double? {
        guard let value = number(weight), (25...250).contains(value) else { return nil }
        return value
    }

    var profile: BodyProfile? {
        guard let cm = Int(height), (120...225).contains(cm) else { return nil }
        return BodyProfile(height: cm, source: source,
                           age: source == .estimate ? Int(age) : nil,
                           sex: source == .estimate ? sex : nil,
                           percent: source == .entered ? number(percent) : nil)
    }

    var message: String? {
        guard let kg else { return "Enter a weight from 25 to 250 kg." }
        guard let profile else { return "Enter a height from 120 to 225 cm." }
        switch source {
        case .proportions: return nil
        case .entered: return profile.ready(weight: kg) ? nil : "Enter a body fat value from 1 to 75%."
        case .estimate:
            guard let age = profile.age, (18...83).contains(age), sex != nil else {
                return "For the adult estimate, enter age 18–83 and select the formula sex."
            }
            return profile.ready(weight: kg) ? nil : "Outside the estimate range. Use Height & weight or enter your own %."
        }
    }

    var previewBody: RiderBody? {
        guard let kg, let profile else { return nil }
        return profile.model(weight: kg)
    }

    @discardableResult
    func apply(to rider: inout Rider) -> Bool {
        guard message == nil, let kg, let profile else { return false }
        rider.bodyProfile = profile
        rider.weight = kg
        return true
    }
}

struct BodyEditor: View {
    @Binding var draft: BodyDraft
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            HStack(spacing: 12) {
                field("HEIGHT  /  CM", "cm", $draft.height)
                field("WEIGHT  /  KG", "kg", $draft.weight)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("BODY FAT").captionStyle()
                    Spacer()
                    if let kg = draft.kg, let value = draft.profile?.fatPercent(weight: kg) {
                        Text(draft.source == .estimate ? "≈ \(Int(value.rounded()))% estimated" :
                             value.formatted(.number.precision(.fractionLength(0...2))) + "% entered")
                            .digits(15).foregroundStyle(Paint.mint)
                    }
                }
                Picker("Body fat", selection: $draft.source) {
                    ForEach(BodyProfile.Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            switch draft.source {
            case .estimate:
                HStack(alignment: .top, spacing: 14) {
                    field("AGE  /  YEARS", "Years", $draft.age).frame(width: 105)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SEX FOR FORMULA").captionStyle()
                        Picker("Sex for formula", selection: $draft.sex) {
                            Text("Choose").tag(BodyProfile.Sex?.none)
                            ForEach(BodyProfile.Sex.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                        }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading).frame(height: 37)
                    }
                }
            case .entered:
                field("YOUR VALUE  /  %", "Body fat percentage", $draft.percent)
            case .proportions: EmptyView()
            }
            Text(draft.message ?? hint)
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(draft.message == nil ? Paint.dim : Paint.gold)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if !compact {
                Label("Measurements stay on this Mac. Weight affects climbing speed. Body fat only changes the model.",
                      systemImage: "lock.fill")
                    .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                if draft.source == .estimate {
                    Link("Deurenberg et al. · Adult equation", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/2043597/")!)
                        .font(.caption).foregroundStyle(Paint.mint)
                }
            }
        }.font(.system(size: 14, weight: .medium))
    }

    private func field(_ label: String, _ hint: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).captionStyle()
            TextField(hint, text: value).fieldStyle().accessibilityLabel(label)
        }
    }

    private var hint: String {
        switch draft.source {
        case .proportions:
            return "Height and weight shape the rider and bike fit. They can’t tell muscle from fat."
        case .estimate:
            return "Rough adult estimate for the avatar. Individual results can differ by several percentage points, especially for muscular riders."
        case .entered:
            return "Use your own measurement or adjust the avatar’s appearance at the same weight."
        }
    }
}

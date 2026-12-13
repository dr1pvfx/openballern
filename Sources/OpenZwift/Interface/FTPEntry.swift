import SwiftUI

/// A text binding keeps partial or invalid edits visible. A numeric formatter
/// would leave the last accepted value available to save after deleting it.
enum FTPValue {
    static let limits = Rider.ftpRange

    static func parse(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...3).contains(digits.utf8.count),
              digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let watts = Int(digits), limits.contains(watts) else { return nil }
        return watts
    }

    /// The HUD advances at the threshold, so a fractional boundary always
    /// starts at the next whole watt. These starts also work at low FTP.
    static func zoneStarts(_ ftp: Int) -> [Int] {
        guard limits.contains(ftp) else { return [] }
        return [0, 55, 75, 90, 105, 120, 150].map { (ftp * $0 + 99) / 100 }
    }

    static func relative(_ watts: Int, kg: Double) -> String {
        String(format: "%.2f W/kg", Double(watts) / kg)
    }
}

struct FTPEntry: View {
    @ObservedObject var game: Game
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var riderID: UUID
    @State private var text: String

    @MainActor init(game: Game) {
        self.game = game
        _riderID = State(initialValue: game.library.active)
        _text = State(initialValue: String(game.library.rider.ftp))
    }

    private var watts: Int? { FTPValue.parse(text) }

    var body: some View {
        let rider = game.library.rider
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Functional threshold power")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                HStack(spacing: 5) {
                    Text(rider.name).lineLimit(1)
                    Text("·  Current \(rider.ftp) W").fixedSize()
                }.font(.system(size: 13)).foregroundStyle(Paint.dim)
            }
            HStack(spacing: 8) {
                TextField("FTP", text: $text)
                    .font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                    .multilineTextAlignment(.trailing).fieldStyle().frame(width: 86)
                    .focused($editing).accessibilityLabel("FTP in watts")
                    .onSubmit { save() }
                Text("W").digits(17)
                Spacer()
                if let watts {
                    Text(FTPValue.relative(watts, kg: rider.weight)).digits(18).foregroundStyle(Paint.mint)
                } else {
                    Text("Enter 40–600 W").font(.headline).foregroundStyle(Paint.gold)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("ZONE STARTS  /  W").captionStyle()
                let starts = watts.map(FTPValue.zoneStarts) ?? []
                HStack(spacing: 4) {
                    ForEach(Paint.zones.indices, id: \.self) { i in
                        VStack(spacing: 5) {
                            Capsule().fill(Paint.zones[i]).frame(height: 4)
                            Text("Z\(i + 1)").font(.caption.weight(.medium)).foregroundStyle(Paint.dim)
                            Text(starts.indices.contains(i) ? String(starts[i]) : "–").digits(14)
                        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                    }
                }
            }
            Text("Sets power zones and percentage-based targets for your next ride.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(Press(small: true))
                Spacer()
                Button("Save FTP") { save() }
                    .buttonStyle(Press(accent: true, small: true))
                    .disabled(watts == nil || watts == rider.ftp || riderID != game.library.active)
            }
        }
        .padding(18).frame(width: 328)
        .foregroundStyle(.white).background(Paint.panel).preferredColorScheme(.dark)
        .onAppear { editing = true }
        .onChange(of: game.library.active) { _, _ in dismiss() }
    }

    @MainActor private func save() {
        guard let watts, riderID == game.library.active, watts != game.library.rider.ftp else { return }
        if game.setFTP(watts, for: riderID) { dismiss() }
    }
}

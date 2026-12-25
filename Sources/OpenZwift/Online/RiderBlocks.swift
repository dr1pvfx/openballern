import SwiftUI

/// A confirmation can outlive a position update or a rider leaving the pack.
/// Keep the selected identity fixed until the user confirms or cancels.
struct BlockTarget: Identifiable {
    let id, name: String
    let session: UUID
}

/// Local moderation is independent of permission to use voice. Server account
/// IDs survive name and room changes. LiveKit identities rotate on reconnect.
struct RiderBlocks {
    private let profile: UUID
    private let defaults: UserDefaults?
    private var key: String?
    private(set) var names = [String: String]()

    init(profile: UUID = UUID(), defaults: UserDefaults? = nil) {
        self.profile = profile
        self.defaults = defaults
    }

    mutating func connect(to server: OnlineServer?) {
        guard let url = server?.url, let scheme = url.scheme, let host = url.host else {
            key = nil
            names = [:]
            return
        }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        let key = "blockedRiders.\(profile.uuidString).\(scheme).\(host.lowercased()).\(port)"
        self.key = key
        names = defaults?.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    mutating func block(_ target: BlockTarget) {
        guard let key else { return }
        names[target.id] = target.name
        defaults?.set(names, forKey: key)
    }

    mutating func unblock(_ id: String) {
        guard let key, names.removeValue(forKey: id) != nil else { return }
        defaults?.set(names, forKey: key)
    }

    /// Older servers omit IDs on cheers and sprint results.
    /// Once a block exists, omit unattributable notices instead of guessing by name.
    func allows(_ id: String?) -> Bool {
        guard let id, !id.isEmpty else { return names.isEmpty }
        return names[id] == nil
    }

    func filter(_ state: inout OnlineState) {
        guard !names.isEmpty else { return }
        state.riders?.removeAll { !allows($0.id) }
        if let pacer = state.pacer, !allows(pacer.id) { state.pacer = nil }
        state.locations?.removeAll { !allows($0.id) }
        if !state.green && !allows(state.leaderID) {
            state.leader = ""
            state.leaderID = nil
            state.best = 0
        }
    }
}

struct BlockedRiders: View {
    @ObservedObject var online: Multiplayer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Blocked riders", systemImage: "hand.raised.fill")
            Text("Hidden from your rides and map. Voice and video are blocked in both directions. Saved for this profile and server on this device.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                .fixedSize(horizontal: false, vertical: true)
            if online.blocks.names.isEmpty {
                Spacer()
                Text("No blocked riders")
                    .frame(maxWidth: .infinity)
                Text("Click a rider, their name or their video during a ride to block them.")
                    .multilineTextAlignment(.center).foregroundStyle(Paint.dim)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(online.blocks.names.sorted(by: {
                            $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
                        }), id: \.key) { id, name in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(name).lineLimit(1)
                                    Text("ID \(id.prefix(8))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Paint.dim)
                                }
                                Spacer()
                                Button("Unblock") { online.unblock(id) }
                                    .buttonStyle(Press(small: true))
                                    .accessibilityLabel("Unblock \(name)")
                            }.padding(.vertical, 7)
                            Divider()
                        }
                    }
                }
            }
        }.font(.system(size: 14, weight: .semibold))
    }
}

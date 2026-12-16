import SwiftUI

struct ConnectionsPane: View {
    let ride: RideSummary
    @ObservedObject var online: Multiplayer
    @Environment(\.dismiss) private var dismiss
    @State private var providers: [ConnectedUpload.Provider] = []
    @State private var receipts: [String: ConnectedUpload.Receipt] = [:]
    @State private var title = "openballern · Indoor ride"
    @State private var busy = false
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Connected apps").font(.system(size: 24, weight: .heavy, design: .rounded))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                IconButton(icon: "xmark", label: "Close", size: 33) { dismiss() }
                    .disabled(busy || online.connecting)
            }
            if let client = online.connectedUpload {
                destinations(client)
                    .disabled(busy)
                    .task(id: client.identity.id) { refresh(client) }
            } else if online.identity?.guest == true {
                Text("Sharing requires an openballern account. Leave your guest session to sign in.")
                if online.riding {
                    Text("Finish your ride before leaving.").foregroundStyle(Paint.dim)
                } else {
                    Button("Leave guest session") {
                        let address = online.address
                        online.reset()
                        online.address = address
                    }.buttonStyle(Press())
                }
            } else {
                Text("Sign in with the openballern account you use on the website.")
                ServerOptions(online: online)
                OnlineSignIn(online: online, membersOnly: true, participateOnJoin: false)
                    .frame(height: 350)
            }
            if !issue.isEmpty {
                Text(issue).foregroundStyle(Paint.gold).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24).font(.system(size: 14)).frame(width: 540).background(Paint.panel)
        .foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange)
        .interactiveDismissDisabled(busy || online.connecting)
    }

    private func destinations(_ client: ConnectedUpload) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(client.identity.name)  ·  \(client.server.url.absoluteString)")
                .foregroundStyle(Paint.dim).lineLimit(2)
            Text("\(durationText(ride.duration))  ·  \(String(format: "%.2f km", ride.distance / 1000))  ·  \(ride.average) W average")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Paint.mint)
            TextField("Activity name", text: $title).fieldStyle()
            Text("Uploads send the name and a map-free FIT through this server to the selected app. It includes time, distance, speed, power, cadence and recorded heart rate. Strava uploads request “Only Me”. Other apps use their own privacy settings.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Paint.dim)
            if !providers.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(providers) { provider in
                            row(provider, client: client)
                        }
                    }
                }.frame(height: min(230, CGFloat(providers.count) * 74 - 8))
            }
            if let p = providers.first(where: { $0.writableStrava }), let enabled = p.autoUpload {
                Toggle("Auto-upload future trainer rides to Strava while signed in", isOn: Binding(
                    get: { enabled },
                    set: { value in
                        run(client) {
                            try await client.setAutoUpload(value, for: p)
                            if let index = providers.firstIndex(where: { $0.id == p.id }) { providers[index].autoUpload = value }
                        }
                    }
                )).toggleStyle(.switch).controlSize(.small)
            }
            Text("Link your accounts on the website, then refresh here.")
                .foregroundStyle(Paint.dim)
            HStack {
                Link("Manage connections ↗", destination: client.website)
                Spacer()
                Button("Refresh") { refresh(client) }.buttonStyle(Press(small: true))
            }
        }
    }

    private func row(_ provider: ConnectedUpload.Provider, client: ConnectedUpload) -> some View {
        let receipt = receipts[provider.id]
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(provider.name).font(.headline)
                Text(!provider.available ? "Unavailable on this server" : provider.connected ? "Account \(provider.account)" : "Not linked")
                    .font(.system(size: 13)).foregroundStyle(Paint.dim)
            }.lineLimit(1)
            Spacer()
            if provider.importOnly == true && provider.available {
                Text("Ride import only").foregroundStyle(Paint.mint)
            } else if provider.connected && provider.available {
                if let receipt, receipt.status != .processing {
                    Text(receipt.status == .duplicate ? "Already shared" : "Uploaded").foregroundStyle(Paint.mint)
                    if let link = receipt.link(for: provider) {
                        Link("View activity ↗", destination: link)
                    }
                } else {
                    Button(receipt == nil ? "Upload" : "Check status") {
                        upload(to: provider, client: client, check: receipt != nil)
                    }
                    .buttonStyle(Press(accent: true, small: true))
                    .accessibilityLabel((receipt == nil ? "Upload to " : "Check status on ") + provider.name)
                    .disabled(receipt == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 14).frame(height: 66).tile()
    }

    private func refresh(_ client: ConnectedUpload) {
        run(client) {
            providers = []
            receipts = [:]
            let list = try await client.fetch()
            guard online.identity?.token == client.identity.token else { return }
            for item in list where item.connected {
                receipts[item.id] = try client.receipt(for: ride, provider: item)
            }
            providers = list
        }
    }

    private func upload(to provider: ConnectedUpload.Provider, client: ConnectedUpload, check: Bool) {
        run(client, uploading: true) {
            defer { receipts[provider.id] = try? client.receipt(for: ride, provider: provider) }
            let receipt = try await client.submit(ride, provider: provider, name: title, check: check)
            if !check, receipt.status == .processing {
                try await Task.sleep(for: .seconds(2))
                guard online.identity?.token == client.identity.token else { return }
                _ = try await client.submit(ride, provider: provider, name: title, check: true)
            }
        }
    }

    private func run(_ client: ConnectedUpload, uploading: Bool = false,
                     _ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, online.identity?.token == client.identity.token else { return }
        busy = true
        issue = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() }
            catch OnlineError.expired {
                guard online.identity?.token == client.identity.token else { return }
                online.reset()
                online.address = client.server.url.absoluteString
                issue = "Session expired. Sign in again."
            }
            catch {
                guard online.identity?.token == client.identity.token else { return }
                issue = (error as? OnlineError)?.localizedDescription ?? "Couldn’t load the ride or contact the server."
                if uploading { issue += " Check your activities before retrying." }
            }
        }
    }
}

import SwiftUI

struct ClubsPane: View {
    @ObservedObject var online: Multiplayer
    @State private var list: OnlineClubs?
    @State private var roster: OnlineClubRoster?
    @State private var selection: String?
    @State private var name = ""
    @State private var linkInput = ""
    @State private var recipient = ""
    @State private var emailLink: URL?
    @State private var busy = false
    @State private var notice: String?
    @State private var issue: String?
    @State private var confirmation: ClubChange.Action?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 14) {
                overview.frame(width: 350)
                detail.frame(maxWidth: .infinity, maxHeight: .infinity).padding(14).tile()
            }
            if let message = issue ?? notice {
                Label(message, systemImage: issue == nil ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(issue == nil ? Paint.mint : Paint.gold)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(2)
            }
        }
        .task {
            while !Task.isCancelled {
                if !busy {
                    busy = true
                    await refresh()
                    busy = false
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onDisappear { operation?.cancel() }
        .alert(confirmation == .leave ? "Leave this club?" : "Revoke all invite links?",
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { action in
            Button(action == .leave ? "Leave club" : "Revoke links", role: .destructive) {
                confirmation = nil
                guard let id = selection else { return }
                change(ClubChange(action: action, id: id), message: action == .leave ? "You left the club." : "Invite links revoked.")
            }
            Button("Cancel", role: .cancel) { confirmation = nil }
        } message: { action in
            Text(action == .leave ? "You’ll need another invitation to rejoin." :
                 "This invalidates shared and email links. Invitations sent to usernames still work.")
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Your clubs").font(.system(size: 20, weight: .heavy, design: .rounded))
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Updating clubs") }
                IconButton(icon: "arrow.clockwise", label: "Refresh clubs", size: 29) {
                    perform { await refresh() }
                }.disabled(busy)
            }
            HStack {
                TextField("Club name", text: $name).fieldStyle().onSubmit(create)
                Button("Create", action: create).buttonStyle(Press(small: true))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(busy)
            HStack {
                TextField("Paste a club invite link", text: $linkInput).fieldStyle().onSubmit(join)
                Button("Join", action: join).buttonStyle(Press(small: true))
                    .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(busy)
            if let list {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !list.invitations.isEmpty {
                            Text("INVITATIONS").captionStyle().padding(.top, 4)
                            ForEach(list.invitations) { invite in invitation(invite) }
                        }
                        ForEach(list.clubs) { club in
                            Button { open(club.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: club.owned ? "flag.fill" : "person.3.fill")
                                        .foregroundStyle(Paint.mint).frame(width: 21)
                                    Text(club.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(club.memberCount.formatted()).foregroundStyle(Paint.dim)
                                        .accessibilityLabel("\(club.memberCount) members")
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paint.dim)
                                }.padding(9).tile(selection == club.id)
                            }.buttonStyle(.plain)
                        }
                    }
                }.disabled(busy)
            } else if issue == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func invitation(_ invite: OnlineClubInvitation) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(invite.name).lineLimit(1)
                Text("From @\(invite.owner)").font(.caption).foregroundStyle(Paint.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Decline") { change(ClubChange(action: .decline, id: invite.id), message: "Invitation declined.") }
                .buttonStyle(Press(small: true))
            Button("Accept") { change(ClubChange(action: .accept, id: invite.id), message: "You joined the club.", select: true) }
                .buttonStyle(Press(accent: true, small: true))
        }.padding(7).tile()
    }

    @ViewBuilder private var detail: some View {
        if let roster {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(roster.name).font(.system(size: 21, weight: .heavy, design: .rounded)).lineLimit(1)
                    Spacer(minLength: 0)
                    if !roster.owned {
                        Button("Leave") { confirmation = .leave }.buttonStyle(Press(small: true)).disabled(busy)
                    }
                }
                if roster.owned { inviteControls(roster) }
                Text("\(roster.members.count) members").captionStyle()
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(roster.members) { member in
                            HStack {
                                Text(member.name).lineLimit(1)
                                Text("@" + member.username).foregroundStyle(Paint.dim).lineLimit(1)
                                Spacer(minLength: 0)
                                if member.username == roster.owner {
                                    Text("Owner").font(.caption.weight(.bold)).foregroundStyle(Paint.mint)
                                }
                            }.font(.system(size: 13))
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 9) {
                Image(systemName: "flag.2.crossed.fill").font(.system(size: 30)).foregroundStyle(Paint.mint)
                Text(selection == nil ? "Ride as a club" : "Club details unavailable").font(.headline)
                if selection == nil {
                    Text("Create a club or accept an invitation to get started.")
                        .foregroundStyle(Paint.dim).multilineTextAlignment(.center)
                }
            }.padding(14)
        }
    }

    private var invitingByEmail: Bool {
        let input = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        return input.contains("@") && !input.hasPrefix("@")
    }

    private func inviteControls(_ roster: OnlineClubRoster) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField("Username or email", text: $recipient).fieldStyle().onSubmit { invite(roster) }
                Button(invitingByEmail ? "Draft email" : "Invite") { invite(roster) }
                    .buttonStyle(Press(small: true)).disabled(recipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(spacing: 6) {
                Button { share() } label: { Label("Copy invite link", systemImage: "link") }
                    .buttonStyle(Press(small: true))
                if let emailLink {
                    Button("Copy email link") { copy(emailLink, message: "Single-use link copied.") }.buttonStyle(Press(small: true))
                }
                Spacer(minLength: 0)
                Button("Revoke links") { confirmation = .revoke }.buttonStyle(Press(small: true))
            }
        }.disabled(busy)
    }

    private func create() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(ClubChange(action: .create, name: title), message: "Club created.", select: true) { name = "" }
    }

    private func join() {
        guard !linkInput.isEmpty else { return }
        let input = linkInput
        perform {
            let result = try await online.clubRequest { try await $0.joinClub(input) }
            linkInput = ""
            notice = "You joined the club."
            await refresh(prefer: result.id)
        }
    }

    private func open(_ id: String) {
        guard id != selection || roster == nil else { return }
        perform { await refresh(prefer: id) }
    }

    private func change(_ request: ClubChange, message: String, select: Bool = false,
                        onSuccess: @escaping () -> Void = {}) {
        perform {
            let result = try await online.clubRequest { try await $0.changeClub(request) }
            if request.action == .revoke { emailLink = nil }
            onSuccess()
            notice = message
            await refresh(prefer: select ? result.id : nil)
        }
    }

    private func share() {
        guard let id = selection else { return }
        perform {
            let link = try await online.clubRequest { try await $0.makeClubLink(id, singleUse: false) }
            copy(link, message: "Invite link copied. It expires in 7 days.")
        }
    }

    private func invite(_ roster: OnlineClubRoster) {
        guard let id = selection else { return }
        let input = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        guard input.contains("@"), !input.hasPrefix("@") else {
            change(ClubChange(action: .invite, id: id, username: input), message: "Invitation sent.") { recipient = "" }
            return
        }
        perform {
            let draft = try ClubEmailDraft(input)
            let link = try await online.clubRequest { try await $0.makeClubLink(id, singleUse: true) }
            emailLink = link
            let mail = try draft.url(club: roster.name, invite: link)
            #if os(macOS)
            let opened = NSWorkspace.shared.open(mail)
            #else
            let opened = await UIApplication.shared.open(mail)
            #endif
            if opened {
                recipient = ""
                notice = "Email draft opened. Send it from your mail app."
            } else {
                issue = "Couldn’t open a mail app. Copy the email link to send it."
            }
        }
    }

    private func copy(_ url: URL, message: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(url.absoluteString, forType: .string) {
            notice = message
            issue = nil
        } else {
            issue = "Couldn’t copy the invitation."
        }
        #else
        UIPasteboard.general.string = url.absoluteString
        notice = message
        issue = nil
        #endif
    }

    private func refresh(prefer: String? = nil) async {
        do {
            let updated = try await online.clubRequest { try await $0.clubs() }
            list = updated
            let next = [prefer, selection, updated.clubs.first?.id].compactMap { $0 }
                .first { id in updated.clubs.contains { $0.id == id } }
            if selection != next {
                roster = nil
                recipient = ""
                emailLink = nil
            }
            selection = next
            if let next { roster = try await online.clubRequest { try await $0.club(next) } }
        } catch is CancellationError {
            return
        } catch {
            if issue == nil { issue = error.localizedDescription }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = nil
        notice = nil
        operation = Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError { return }
            catch { issue = error.localizedDescription }
        }
    }
}

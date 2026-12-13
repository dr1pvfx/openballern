import SwiftUI

/// The same one-ride consent is exposed in setup and in the multiplayer lobby.
struct FriendSharing: View {
    @ObservedObject var online: Multiplayer
    let world: RideWorld

    private var roaming: Bool { world.track?.isRoaming == true }
    private var available: Bool {
        !roaming || (!online.room.isEmpty && online.shareLocation &&
            (!online.riding || online.state?.roamJoin == true))
    }

    var body: some View {
        if online.enabled && online.identity?.guest == false && !online.inScheduledRide {
            Toggle(isOn: $online.allowFriendsToJoin) {
                Label(roaming ? "Join at my position" : "Let friends join", systemImage: "person.2.fill")
            }
            .font(.system(size: 13, weight: .semibold)).toggleStyle(.switch).controlSize(.small)
            .tint(Paint.mint).disabled(!available && !online.allowFriendsToJoin)
            .help(!available ? "Free roam needs a room code, map sharing and a compatible server."
                  : roaming ? "Friends can join this room at your virtual map position for this ride."
                  : "Friends can see this ride and join your room until you finish or turn this off.")
        }
    }
}

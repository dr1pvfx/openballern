import SwiftUI

/// A status, never a second permission to ride with friends.
struct FriendSharing: View {
    @ObservedObject var online: Multiplayer

    var body: some View {
        if online.enabled {
            if online.inScheduledRide {
                Label("Invite-only ride", systemImage: "lock.fill")
            } else if online.signedIn {
                Label("Public map · Friends can join", systemImage: "person.2.fill")
                    .help("Your virtual position is public, even when paused. Confirmed friends can join from Friends.")
            } else {
                Label(online.room.isEmpty ? "Public map" : "Room " + online.roomLabel, systemImage: "map.fill")
            }
        }
    }
}

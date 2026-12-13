import AVFoundation
import LiveKit

/// One room per ticket. Never reuse callbacks, subscriptions or permissions
/// across ride sockets. https://docs.livekit.io/transport/media/subscribe/
@MainActor
final class RideMedia: NSObject, RoomDelegate {
    private weak var owner: VoiceChat?
    private lazy var room = Room(delegate: self, connectOptions: ConnectOptions(autoSubscribe: false))
    private var joining: Task<Void, Never>?
    private var capture: Task<Void, Never>?
    private var permissions = Set<String>()
    // TrackPublication.hash depends on mutable SDK state, including whether
    // it has a track. A subscribe or mute can change it during an await.
    private var subscriptions = [ObjectIdentifier: RemoteTrackPublication]()
    private var routing = false, dirty = false
    private var levels = [RemoteAudioTrack: Double]()

    init(owner: VoiceChat) { self.owner = owner }

    func join(_ ticket: VoiceTicket) {
        joining = Task { [room] in
            do {
                try await room.connect(url: ticket.url, token: ticket.token)
                guard owner != nil, room.localParticipant.identity?.stringValue == ticket.identity else {
                    await room.disconnect()
                    owner?.failed(self)
                    return
                }
                // Publishers default to allowing everyone. Start closed, before
                // any device can open. https://docs.livekit.io/transport/media/publish/
                try await room.localParticipant.setTrackSubscriptionPermissions(allParticipantsAllowed: false)
                owner?.joined(self)
            } catch {
                owner?.failed(self)
            }
        }
    }

    func leave() {
        owner = nil
        joining?.cancel()
        capture?.cancel()
        for track in levels.keys { track.volume = 0 }
        levels.removeAll()
        subscriptions.removeAll()
        Task { [room] in
            for pub in room.localParticipant.localAudioTracks { try? await pub.mute() }
            await room.disconnect()
        }
    }

    // Serialize device changes. A key-up during a permission prompt or camera
    // startup must also revoke the audience without waiting for capture.
    func transmit(_ down: Bool) {
        let previous = capture
        previous?.cancel()
        if !down {
            owner?.broadcasting = false
            owner?.cameraLive = false
            update()
        }
        capture = Task { [room] in
            let local = room.localParticipant
            if !down {
                for pub in local.localAudioTracks { try? await pub.mute() }
            }
            await previous?.value
            guard owner != nil, !Task.isCancelled else { return }
            do {
                guard down else {
                    for pub in local.localAudioTracks + local.localVideoTracks { try await pub.mute() }
                    return
                }
                let allowed = await Self.permission(.audio)
                guard !Task.isCancelled, owner?.pressed == true else { return }
                guard allowed else {
                    owner?.notice = "Allow mic in System Settings"
                    return
                }
                let camera = owner?.preferences.shareCamera == true
                let videoAllowed = camera ? await Self.permission(.video) : false
                guard !Task.isCancelled, owner?.pressed == true else { return }
                if camera && !videoAllowed { owner?.notice = "Camera blocked · Voice only" }
                // Keep the publications across presses. The SDK's convenience
                // setter can crash in its Objective-C async completion bridge.
                let microphone: LocalTrackPublication
                if let existing = local.localAudioTracks.first {
                    microphone = existing
                    try await microphone.unmute()
                } else {
                    // Release the physical input between presses, including
                    // while another rider's audio is still playing.
                    if !AudioManager.shared.isManualRenderingMode {
                        try AudioManager.shared.set(microphoneMuteMode: .restart)
                    }
                    let track = await LocalAudioTrack.createTrack()
                    guard !Task.isCancelled, owner?.pressed == true else { return }
                    microphone = try await local.publish(audioTrack: track)
                }
                guard !Task.isCancelled, owner?.pressed == true else {
                    try await microphone.mute()
                    return
                }
                owner?.broadcasting = true
                update()
                if videoAllowed {
                    do {
                        let camera: LocalTrackPublication
                        if let existing = local.localVideoTracks.first {
                            camera = existing
                            try await camera.unmute()
                        } else {
                            let track = await LocalVideoTrack.createCameraTrack(
                                options: CameraCaptureOptions(dimensions: .h360_169, fps: 30))
                            guard !Task.isCancelled, owner?.pressed == true else { return }
                            let options = VideoPublishOptions(encoding: VideoEncoding(maxBitrate: 500_000, maxFps: 30),
                                                              simulcast: false)
                            camera = try await local.publish(videoTrack: track, options: options)
                        }
                        guard !Task.isCancelled, owner?.pressed == true else {
                            try await camera.mute()
                            return
                        }
                        owner?.cameraLive = true
                    } catch {
                        if !Task.isCancelled { owner?.notice = "Camera unavailable · Voice only" }
                    }
                }
            } catch {
                // In particular, do not remain in the room after a failed mute.
                if !Task.isCancelled { owner?.failed(self) }
            }
        }
    }

    private static func permission(_ media: AVMediaType) async -> Bool {
        // LiveKit's manual renderer supplies synthetic buffers without a
        // capture device (used by the two-rider loopback test).
        if media == .audio && AudioManager.shared.isManualRenderingMode { return true }
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: media)
        default: return false
        }
    }

    /// Run on ride snapshots and track events. Look up only the (at most 12)
    /// server-approved identities. Drop audio locally before awaiting signaling.
    func update() {
        guard let owner, owner.phase == .ready else { return }
        guard room.connectionState == .connected else { owner.failed(self); return }
        let participants = room.remoteParticipants
        var allowed = Set<String>()
        var wanted = [ObjectIdentifier: RemoteTrackPublication]()
        var levels = [RemoteAudioTrack: Double]()
        var videos = [String: RemoteVideoTrack]()
        var speakers = Set<String>()
        for (id, peer) in owner.nearby {
            guard let participant = participants[Participant.Identity(from: id)],
                  let sid = participant.sid?.stringValue else { continue }
            if owner.broadcasting { allowed.insert(sid) }
            guard let mic = participant.audioTracks.first(where: { $0.source == .microphone })
                as? RemoteTrackPublication else { continue }
            wanted[ObjectIdentifier(mic)] = mic
            if let audio = mic.track as? RemoteAudioTrack { levels[audio] = peer.gain }
            guard !mic.isMuted else { continue }
            if mic.isSubscribed { speakers.insert(peer.riderID) }
            guard owner.preferences.showVideo,
                  let camera = participant.videoTracks.first(where: { $0.source == .camera })
                    as? RemoteTrackPublication, !camera.isMuted else { continue }
            wanted[ObjectIdentifier(camera)] = camera
            if mic.isSubscribed, camera.isSubscribed, let track = camera.track as? RemoteVideoTrack {
                videos[peer.riderID] = track
            }
        }
        for track in self.levels.keys where levels[track] == nil { track.volume = 0 }
        for (track, gain) in levels where self.levels[track] != gain { track.volume = gain }
        self.levels = levels
        if videos != owner.videos { owner.videos = videos }
        if speakers != owner.speakers { owner.speakers = speakers }

        // Coalesce updates while awaiting the signal client. Always apply the
        // latest list after a change, never let an old grant overtake a revoke.
        if routing { dirty = true; return }
        guard permissions != allowed || subscriptions.keys != wanted.keys else { return }
        routing = true
        Task {
            defer {
                routing = false
                if dirty { dirty = false; update() }
            }
            guard self.owner != nil, !dirty else { return }
            do {
                if permissions != allowed {
                    let grants = allowed.map { ParticipantTrackPermission(participantSid: $0, allTracksAllowed: true) }
                    try await room.localParticipant.setTrackSubscriptionPermissions(
                        allParticipantsAllowed: false, trackPermissions: grants)
                    permissions = allowed
                }
                for (id, pub) in subscriptions where wanted[id] == nil {
                    guard self.owner != nil, !dirty else { return }
                    try? await pub.set(subscribed: false)
                    subscriptions[id] = nil
                }
                for (id, pub) in wanted where subscriptions[id] == nil {
                    guard self.owner != nil, !dirty else { return }
                    try await pub.set(subscribed: true)
                    subscriptions[id] = pub
                }
            } catch {
                self.owner?.failed(self)
            }
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        Task { @MainActor in
            guard let owner, let id = participant.identity?.stringValue, owner.nearby[id] != nil else {
                (publication.track as? RemoteAudioTrack)?.volume = 0
                return
            }
            update()
        }
    }

    nonisolated func room(_ room: Room, participant: Participant, trackPublication: TrackPublication,
                          didUpdateIsMuted isMuted: Bool) {
        Task { @MainActor in update() }
    }

    nonisolated func room(_ room: Room, didStartReconnectWithMode reconnectMode: ReconnectMode) {
        // Rejoin with a fresh ride ticket and empty permissions. Require a new press.
        Task { @MainActor in owner?.failed(self) }
    }
}

import LiveKit
import SwiftUI

struct VoiceSettings: View {
    @ObservedObject var voice: VoiceChat
    let roaming, unavailable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Proximity voice chat", systemImage: "waveform")
                Spacer()
                Toggle("Proximity voice chat", isOn: $voice.preferences.enabled).labelsHidden()
            }
            Text("Hear riders within 50 m in your room. Switch off to stop all incoming and outgoing voice and video.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Paint.dim)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Show video above riders", systemImage: "person.crop.rectangle")
                    Spacer()
                    Toggle("Show video above riders", isOn: $voice.preferences.showVideo).labelsHidden()
                }
                HStack {
                    Label("Share my camera while talking", systemImage: "video")
                    Spacer()
                    Toggle("Share my camera while talking", isOn: $voice.preferences.shareCamera).labelsHidden()
                }
            }.disabled(!voice.preferences.enabled)
            HStack(spacing: 10) {
                #if os(macOS)
                Text("K").digits(17).frame(width: 31, height: 31).tile(true)
                #else
                Image(systemName: "mic.fill").frame(width: 40, height: 40).tile(true)
                #endif
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hold to talk · Release to mute").fontWeight(.bold)
                    Text("Click v2  A    /    Click v1  + and − together")
                        .foregroundStyle(Paint.dim).font(.system(size: 12, weight: .medium))
                }
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).tile()
            Text(roaming ? "Chat needs a fixed route. Free roam is silent." :
                unavailable ? "This server doesn’t offer voice chat." :
                "Video targets 360p at 30 fps. The first press may ask for access. Press again after granting it.")
                .foregroundStyle(roaming || unavailable ? Paint.orange : Paint.dim)
                .font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.font(.system(size: 13, weight: .semibold)).toggleStyle(.switch).controlSize(.small)
    }
}

struct VoiceStatus: View {
    @ObservedObject var voice: VoiceChat
    let available: Bool
    var compact = false

    private var title: String {
        if let message = voice.notice { return message }
        if !available { return "Voice unavailable" }
        switch voice.phase {
        case .idle: return "Voice paused"
        case .joining: return "Joining voice…"
        case .retrying: return "Retrying voice…"
        case .ready:
            if voice.broadcasting { return voice.cameraLive ? "Mic and camera live" : "Mic live" }
            if voice.pressed { return "Opening mic…" }
            #if os(macOS)
            return voice.preferences.shareCamera ? "Hold K · Mic + camera" : "Hold K to talk"
            #else
            return voice.preferences.shareCamera ? "Hold mic for voice and video" : "Hold mic to talk"
            #endif
        }
    }

    var body: some View {
        if voice.preferences.enabled && (!compact || voice.pressed || voice.notice != nil) {
            HStack(spacing: 7) {
                Image(systemName: voice.cameraLive ? "video.fill" : voice.broadcasting ? "mic.fill" : "mic.slash.fill")
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
                if !compact {
                    Spacer(minLength: 0)
                    Button { voice.preferences.enabled = false } label: {
                        Image(systemName: "speaker.slash.fill").frame(width: 24, height: 22)
                    }.buttonStyle(.plain).foregroundStyle(Paint.dim)
                    .help("Turn off voice and video").accessibilityLabel("Turn off voice and video")
                }
            }.font(.system(size: 12, weight: .bold))
             .foregroundStyle(voice.broadcasting ? Paint.mint : voice.notice == nil ? Paint.dim : Paint.orange)
        }
    }
}

struct RiderTags: View {
    let game: Game
    let voice: VoiceChat

    var body: some View {
        GeometryReader { geo in
            RiderTagButtons(game: game, voice: voice, size: geo.size)
        }
        .transaction { $0.animation = nil }
    }
}

private struct RiderTagButtons: View {
    @ObservedObject var game: Game
    @ObservedObject var voice: VoiceChat
    let size: CGSize

    var body: some View {
        // Observe the scene frame independently of Game's throttled stats.
        let overlay = game.scene?.riderOverlay(in: size, workout: game.ride.current != nil,
                                               videoIDs: Set(voice.videos.keys))
        ZStack(alignment: .topLeading) {
            // Farther cyclists come first. The nearest button wins when they overlap.
            ForEach(overlay?.targets ?? []) { target in
                Button { game.online.requestBlock(target.id) } label: {
                    Rectangle().fill(.clear).frame(width: target.frame.width, height: target.frame.height)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel("Block \(target.name)").help("Block \(target.name)")
                 .position(x: target.frame.midX, y: target.frame.midY)
            }
            ForEach(overlay?.tags ?? []) { tag in
                Button { game.online.requestBlock(tag.id) } label: {
                    Group {
                        if let track = voice.videos[tag.id] {
                            Rectangle().fill(.clear).frame(width: 128, height: 72)
                                .contentShape(Rectangle())
                                .overlay {
                                    SwiftUIVideoView(track)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Paint.mint, lineWidth: 1.5))
                                        .shadow(color: .black.opacity(0.32), radius: 5, y: 2)
                                        .allowsHitTesting(false)
                                }
                        } else {
                            HStack(spacing: 5) {
                                if voice.speakers.contains(tag.id) {
                                    Image(systemName: "waveform").foregroundStyle(Paint.mint)
                                } else {
                                    Circle().fill(RiderKit.color(tag.color)).frame(width: 8, height: 8)
                                }
                                Text(tag.name).font(.system(size: 12, weight: .bold)).lineLimit(1).frame(maxWidth: 99)
                            }.padding(.horizontal, 8).frame(height: 23).background(Paint.ink.opacity(0.82), in: Capsule())
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel("Block \(tag.name)").help("Block \(tag.name)")
                 .position(tag.point)
            }
        }
    }
}

import SwiftUI

struct MenuHelp: View {
    let title: String
    let tips: [(String, String)]
    @State private var open = false

    var body: some View {
        IconButton(icon: "questionmark.circle", label: "Help with \(title)", size: 38) { open = true }
            .popover(isPresented: $open) {
                SetupTips(title: title, tips: tips)
            }
    }
}

struct SetupTips: View {
    let title: String
    let tips: [(String, String)]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(title).font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                IconButton(icon: "xmark", label: "Close help", size: 28) { dismiss() }
            }
            ForEach(tips.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tips[i].0).fontWeight(.bold).foregroundStyle(Paint.mint)
                    Text(tips[i].1).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.system(size: 14)).padding(20).frame(width: 360)
            .foregroundStyle(.white).preferredColorScheme(.dark)
    }
}

extension Panel {
    static let profilePages: [Panel] = [.riders, .career, .history]
    static let settingsPages: [Panel] = [.devices, .speed, .coach]

    var setupHelp: String { tips.first?.1 ?? rawValue }

    var tips: [(String, String)] {
        switch self {
        case .setup:
            return [
                ("Free ride", "Choose a world or a real route. Pair a trainer in Devices, then choose Start ride."),
                ("Gears or ERG?", "Shift with − and + to ride at your own pace. ERG adjusts trainer resistance to hold a target in watts."),
                ("Workouts and tests", "Choose a workout for timed intervals. A ramp or 20 min test estimates your functional threshold power (FTP), which sets your training zones."),
                ("Advanced options", "Adjust shifting, target watts or traffic. Real-world rides also have a weather selector below Location."),
                ("Ride stats", "Select Graph for ride history or Stats for extra readings. Right-click or hold an upper reading to customize it. Use the lower-right pencil to edit pages or map buttons and keys."),
                ("Navigation", "Use the arrow keys or a gamepad to highlight choices. Return or A selects. Delete or B goes back from Worlds and Workouts.")
            ]
        case .training:
            return [
                ("Library", "Filter by focus, intensity and duration. Heart rate sessions use your cycling threshold and a paired heart sensor."),
                ("Intensity", "The highest planned target sets the rating. Easy goes up to 75% of FTP, Medium up to 95% and Hard above 95%."),
                ("My Workouts", "Choose Add to My Workouts in the Library to save a ride for this rider on this device."),
                ("Winter plan", "Ride all four 45-minute sessions each week from January 1 through April 1 to earn Winter Madness."),
                ("FTP tests", "Choose a ramp or a 20 minute test to estimate your functional threshold power. Use Bluetooth for a result."),
                ("Builder", "Create a workout or edit a saved session.")
            ]
        case .advanced:
            var options = [
                ("Power", "Free rides allow shifting or holding a target power. Change the gear range to adjust resistance when shifting."),
                ("Location", "Map, weather and steering options depend on your location.")
            ]
            #if os(macOS)
            options.append(("Graphics", "Auto selects UHD on capable Macs and can switch to Standard if frames slow down. Choose UHD for soft shadows and richer light, or Standard to reduce GPU load. Your choice applies to every rider on this Mac."))
            #endif
            return options
        case .devices:
            return [
                ("Trainer", "Close other cycling apps, pedal to wake the trainer, then scan and connect. Pairing alone won’t change resistance."),
                ("Optional sensors", "Connect a heart monitor for pulse or a Click for shifting. The Cog is mechanical and doesn’t pair."),
                ("Saved devices", "At startup the app looks for your last trainer, heart monitor and shifter for 30 seconds. Disconnect keeps a device saved. Choose Forget to remove it."),
                ("Missing readings?", "Hardware Support checks what your device reports. Rides need FTMS control and power. ERG also needs live cadence.")
            ]
        case .riders:
            return [
                ("Local profiles", "Save and use switches to that rider and checks their saved login. Use Profile → Switch rider to choose again."),
                ("Measurements", "Height and weight affect your speed. Enter your own measurements before comparing results."),
                ("FTP", "Functional threshold power sets your zones and workout targets. Estimate it here or take a test in Ride setup.")
            ]
        case .workouts:
            return [
                ("Build a workout", "Set each interval’s duration and power. Repeat a group of intervals to build a longer session."),
                ("Watts or % FTP?", "Watts stay fixed. Percentage targets scale when you change your functional threshold power."),
                ("Ride it", "Save the workout and choose it under ERG workout in Ride setup. The trainer adjusts resistance for each interval.")
            ]
        case .friends:
            return [
                ("Ride together", "Signed-in rides appear on the public map. Choose Join beside a friend, even when they’re paused."),
                ("Routes", "For a shared GPX ride, import the same track and check its direction. In free roam you steer independently.")
            ]
        case .history:
            return [
                ("Recorded rides", "Review or export saved rides. Use Connected apps to link Strava. Demos stay out of history."),
                ("Interrupted ride", "Reconnect your trainer and choose Continue ride. The ride opens paused. Save FIT exports the recorded part and keeps recovery available. Save to History ends it."),
                ("Saved early", "If your last workout ended unexpectedly, look for Resume workout on its History entry. The app checks the saved samples against the plan before resuming.")
            ]
        case .speed:
            return [
                ("Speed preset", "Virtual Racing uses road tyres on pavement and reduces the effect of rider size on drag. Realistic follows your fitted tyres and body size."),
                ("Compare speeds", "Change posture, surface or power source and use the slider to preview speed. The slider has no effect on your trainer."),
                ("Calibration", "CdA measures air drag and Crr describes rolling resistance. Leave the fields blank to calculate them from your setup."),
                ("Save settings", "Changes apply to the next ride for this profile.")
            ]
        case .coach:
            let speech = ("Spoken cues", "Enable Coach and spoken cues to hear workout targets, interval changes and ten-second warnings.")
            #if os(macOS)
            return [
                ("MCP coaching", "Enable coaching for this ride and ask a connected MCP client to send tips. Only you can change workout intensity."),
                speech
            ]
            #else
            return [speech]
            #endif
        case .worlds:
            return [
                ("Pick a route", "Distance and ascent are per lap. Select a route to return to setup."),
                ("Base miles", "Choose Flat · 0% for eight winding roads from 3 to 40 km. Every bend stays level and you carry your speed through it."),
                ("Real world", "Go back and choose Real world for GPX routes and free roam.")
            ]
        case .realLife:
            return [
                ("Route", "Browse Atlas classics, RSVE and saved routes or choose Use own GPX. Use route takes you back to setup. Steering is automatic."),
                ("Direction", "Reverse swaps the ends of the route. An out-and-back ride finishes at the start after the gold turn marker."),
                ("Free roam", "Choose a city or enter a GPS point, allow online maps and steer at junctions. You can finish anywhere."),
                ("Stream or preload?", MapHelp.maps + " Choose Preload route to save the whole map before riding."),
                ("Weather", "Set weather below Location in ride setup or in Advanced options. " + MapHelp.weather)
            ]
        case .online, .welcome:
            return [
                ("Shared devices", "Remember me saves this rider’s session in Keychain. Anyone using this device profile can choose a remembered rider. Sign out to forget that login."),
                ("Multiplayer", "Signed-in rides are public. Room codes group riders on the road. Only scheduled events require an invitation."),
                ("Companion", "Use your website setup to bring in your profile and kit. Review routes, plans and workouts before your next ride.")
            ]
        case .career:
            return [
                ("Progress", "Earn experience points (XP) on recorded rides to level up and unlock equipment in the Garage."),
                ("Missions and badges", "Choose a weekly goal in Missions. Open Badges to see what you’ve earned and what to try next."),
                ("Stats", "Review your training over time using saved rides for this rider.")
            ]
        }
    }
}

enum MapHelp {
    static let maps = "Load nearby streets, buildings and terrain as you ride. Map providers and the game server receive area IDs. Leave off to use only local maps."
    static let weather = "Live sends your approximate virtual position to Open-Meteo. Manual sets wind, rain and time without an internet connection. Wind affects speed. Rain reduces grip."
    static let roam = "Free roam needs an internet connection to load streets as you steer. Map providers and the game server receive area IDs."
}

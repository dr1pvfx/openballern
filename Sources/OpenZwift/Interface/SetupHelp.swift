import SwiftUI

struct MenuHelp: View {
    let title: String
    let tips: [(String, String)]
    @State private var open = false

    var body: some View {
        IconButton(icon: "questionmark.circle", label: "Help with \(title)", size: 38) { open = true }
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Text(title).font(.system(size: 20, weight: .bold, design: .rounded))
                        Spacer()
                        IconButton(icon: "xmark", label: "Close help", size: 28) { open = false }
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
}

extension Panel {
    static let setupTabs: [Panel] = [.setup, .devices, .riders, .workouts, .friends]
    static let moreTabs: [Panel] = [.history, .coach, .speed]

    var setupHelp: String { tips.first?.1 ?? rawValue }

    var tips: [(String, String)] {
        switch self {
        case .setup:
            return [
                ("Free ride", "Choose a world or a real route. Pair a trainer in Devices, then start and pedal above 45 rpm."),
                ("Gears or ERG?", "Shift with − and + to ride at your own pace. ERG adjusts trainer resistance to hold a target in watts."),
                ("Workouts and tests", "Choose a workout for timed intervals. A ramp or 20 min test estimates your functional threshold power (FTP), which sets your training zones."),
                ("Ride options", "Change gear feel and traffic before you start. On a loop, race the green sprint from 250 to 450 m.")
            ]
        case .devices:
            return [
                ("Trainer", "Close other cycling apps, pedal to wake the trainer, then scan and connect. Pairing alone won’t change resistance."),
                ("Optional sensors", "Connect a heart monitor for pulse or a Click for shifting. The Cog is mechanical and doesn’t pair."),
                ("Missing readings?", "Hardware Support checks what your device reports. A trainer needs FTMS control, power and cadence to start a ride.")
            ]
        case .riders:
            return [
                ("Local profiles", "Select a rider or create one. Save and use makes that profile active. Switching profiles signs you out."),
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
                ("Ride together", "Sign in to find friends, plan rides and join a friend who allows others to join."),
                ("Routes", "For a shared GPX ride, import the same track and check its direction. In free roam you steer independently.")
            ]
        case .history:
            return [
                ("Recorded rides", "Review or export saved rides. Use Connected apps to link Strava. Demos stay out of history."),
                ("Interrupted ride", "If a recovery appears, resume it before starting a new ride or save the recorded portion.")
            ]
        case .speed:
            return [
                ("Compare speeds", "Change posture, surface or power source and use the slider to preview speed. The slider has no effect on your trainer."),
                ("Calibration", "CdA measures air drag and Crr describes rolling resistance. Leave the fields blank to calculate them from your setup."),
                ("Save settings", "Changes apply to the next ride for this profile.")
            ]
        case .coach:
            return [
                ("Coaching", "Enable coaching for this ride to get pacing tips. Choose spoken cues if you want to hear them."),
                ("Automatic cues", "Set the time between checks. Review the data sharing details here before enabling automatic coaching.")
            ]
        case .worlds:
            return [
                ("Pick a loop", "Select a world to return to setup. Distance and ascent are for one lap. Suncrest Dunes is the shortest."),
                ("Real Life", "Follow a real route or steer freely through mapped streets.")
            ]
        case .realLife:
            return [
                ("Route", "Pick a premade course for offline riding or import a GPX file. Use route takes you back to setup. Steering is automatic."),
                ("Free roam", "Pick a start, allow online maps and steer at junctions. You can finish anywhere."),
                ("Stream or preload?", MapHelp.maps + " Choose Preload route to save the whole map before riding."),
                ("Weather", MapHelp.weather)
            ]
        case .online, .welcome:
            return [
                ("Multiplayer", "Sign in to ride with others. Leave the room blank for public riding or agree on a code to ride together."),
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

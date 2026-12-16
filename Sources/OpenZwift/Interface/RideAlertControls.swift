import SwiftUI

struct RideAlertButton: View {
    @ObservedObject var alerts: RideAlerts
    var compact = false
    var onPresentation: (Bool) -> Void = { _ in }
    @State private var showAlerts = false

    private var symbol: String {
        alerts.settings.audible ? "speaker.wave.2.fill" : "speaker.slash.fill"
    }

    var body: some View {
        Group {
            if compact {
                Button { showAlerts.toggle() } label: {
                    Label("Sound",systemImage:symbol)
                        .font(.system(size:13,weight:.bold)).foregroundStyle(Paint.mint)
                        .padding(.horizontal,7).frame(height:30).tile()
                }.buttonStyle(.plain)
            } else {
                IconButton(icon:symbol,label:"Ride alert settings") { showAlerts.toggle() }
            }
        }
        .onChange(of: showAlerts) { _, open in onPresentation(open) }
        .popover(isPresented:$showAlerts) {
            VStack(alignment:.leading,spacing:13) {
                Toggle("Ride alerts",isOn:$alerts.settings.enabled).font(.headline).toggleStyle(.switch)
                Text("Three notes mark a sprint start. Two notes rise or fall with your workout target.")
                    .fixedSize(horizontal:false,vertical:true)
                HStack {
                    Text("Volume")
                    Slider(value:$alerts.settings.volume,in:0...1).accessibilityLabel("Alert volume")
                    Text(alerts.settings.volume.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().frame(width:44,alignment:.trailing)
                }.disabled(!alerts.settings.enabled)
                #if os(macOS)
                Toggle("Play alerts in Desktop HUD",isOn:$alerts.settings.desktop)
                    .disabled(!alerts.settings.enabled)
                #endif
                Divider()
                Toggle("Workout callouts", isOn: $alerts.workoutCallouts).toggleStyle(.switch)
                Text("Show pacing tips, encouragement and drink reminders on screen.")
                    .font(.caption).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
                Divider()
                Text("Traffic horns, coach voice and voice chat have separate controls.")
                    .font(.caption).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
            }
            .tint(Paint.orange).padding(18).frame(width:332)
            .foregroundStyle(.white).background(Paint.ink).environment(\.colorScheme,.dark)
        }
    }
}

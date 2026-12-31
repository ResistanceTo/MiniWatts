import SwiftUI

/// The live activity, and what to expect of the widget.
struct GlancesPanel: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Panel("Lock Screen and widgets", systemImage: "rectangle.on.rectangle") {
            VStack(alignment: .leading, spacing: 12) {
                SettingToggle("Live Activity while charging", isOn: $settings.showsLiveActivity)
                SettingMenu("Primary readout", selection: $settings.liveActivityMetric) {
                    ForEach(LiveActivityMetric.allCases) { metric in
                        Text(metric.title).tag(metric)
                    }
                }
                Text("The compact Dynamic Island shows this reading. Press and hold it to see power, SoC, battery and hottest-component temperatures together.")
                    .mwNote()
                Text("The activity starts while a charger is connected and MiniWatts is in front, and refreshes while MiniWatts is open. In the background iOS may stop it from updating, and the reading is then marked paused. Unplug with MiniWatts open and it ends two minutes later; unplug while it is suspended and it stays until MiniWatts runs again. Tap End on the activity to close it at any time.")
                    .mwNote()
                Text("Widgets read the sensors themselves whenever iOS refreshes them — usually every 15 to 60 minutes — and straight away when you plug in or unplug with MiniWatts open. Each one says when its numbers were taken.")
                    .mwNote()
            }
        }
    }
}

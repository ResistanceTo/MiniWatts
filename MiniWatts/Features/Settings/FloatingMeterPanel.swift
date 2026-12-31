import SwiftUI

/// The one surface that can show a number that moves while the app is off
/// screen. Manual on purpose: it is a window over everything else, it keeps the
/// app running, and none of that should happen because a charger was plugged in.
struct FloatingMeterPanel: View {
    @Environment(AppSettings.self) private var settings
    @Environment(FloatingMeterController.self) private var meter

    var body: some View {
        @Bindable var settings = settings
        let options = settings.floatingMeter
        Panel("Floating meter", systemImage: "pip") {
            VStack(alignment: .leading, spacing: 12) {
                LivePreview()

                Toggle("Charging power", isOn: $settings.floatingMeter.showsPower)
                    .tint(.mwAccent)
                Toggle("Component temperatures", isOn: $settings.floatingMeter.showsTemperatures)
                    .tint(.mwAccent)
                if options.showsTemperatures {
                    SettingMenu("Temperature display", selection: $settings.floatingMeter.temperatures) {
                        ForEach(FloatingMeterOptions.Temperatures.allCases) { choice in
                            Text(choice.settingTitle).tag(choice)
                        }
                    }
                }
                if options.showsPower && options.showsTemperatures {
                    Picker("Layout", selection: $settings.floatingMeter.layout) {
                        Text("Together").tag(FloatingMeterOptions.Layout.together)
                        Text("Separate pages").tag(FloatingMeterOptions.Layout.separatePages)
                    }
                    .pickerStyle(.segmented)
                }
                if options.isEmpty {
                    EmptyNote(text: "Select at least one item to display.", systemImage: "exclamationmark.circle")
                }

                switch meter.status {
                case .unsupported:
                    EmptyNote(text: "This device does not support Picture in Picture.")
                case .notReady:
                    EmptyNote(text: "iOS will not open the window yet. Leave MiniWatts on screen for a moment and try again.",
                              systemImage: "clock")
                    windowButton
                default:
                    windowButton
                }

                Text("Puts the reading in a floating window that stays on top of other apps and keeps updating once a second. It is the only place iOS lets an app keep a number moving while it is off screen: a widget is refreshed a few times an hour, and the Lock Screen activity only moves while MiniWatts itself is running.")
                    .mwNote()
                Text("Choose all temperatures or one component; the iOS system thermal state is always shown. Together shows power and temperatures at the same time; Separate pages alternates between them every four seconds.")
                    .mwNote()
                Text("While the window is open MiniWatts keeps running, so it also records the charge with the screen locked — and it draws more power than being suspended. Close the window when you are done with it. The app declares audio playback for two things, and neither makes a sound: this window, which uses the same system feature as a video playing in the corner, and “Keep running in the background while charging”, which plays silence.")
                    .mwNote()
                if case .failed(let message) = meter.status {
                    ErrorText(message)
                }
            }
        }
    }

    private var windowButton: some View {
        Button {
            meter.isRunning ? meter.stop() : meter.start()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: meter.isRunning ? "stop.fill" : "pip.enter")
                    .font(.system(size: 13, weight: .semibold))
                Group {
                    if meter.isRunning {
                        Text("Close the floating meter")
                    } else {
                        Text("Open the floating meter")
                    }
                }
                .font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.mwAccent.opacity(0.16))
            )
        }
        .tint(.mwAccent)
        .disabled(meter.status == .starting || (!meter.isRunning && settings.floatingMeter.isEmpty))
    }
}

/// What the window would show. A view of its own because it changes every second and the
/// switches under it do not.
private struct LivePreview: View {
    @Environment(AppSettings.self) private var settings
    @Environment(FloatingMeterController.self) private var meter

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        FloatingMeterPreview(data: meter.latest, options: settings.floatingMeter)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.stroke(Color.mwCardStroke, lineWidth: 1))
    }
}

private extension FloatingMeterOptions.Temperatures {
    var settingTitle: LocalizedStringResource {
        switch self {
        case .all: "All components"
        case .soc: "SoC temperature"
        case .battery: "Battery temperature"
        case .charger: "Charger temperature"
        case .hottest: "Hottest component"
        }
    }
}

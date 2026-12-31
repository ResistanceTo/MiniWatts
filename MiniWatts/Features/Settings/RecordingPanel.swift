import SwiftUI

/// What keeps the tick alive through a charge: the screen held on, or silent playback in
/// the background. See `AppSettings` and `BackgroundKeepAlive`.
struct RecordingPanel: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Panel("Recording", systemImage: "record.circle") {
            VStack(alignment: .leading, spacing: 12) {
                SettingToggle("Keep the screen on while charging", isOn: $settings.keepsScreenAwake)
                Text("Sensors can only be read while MiniWatts is on screen, so a charge is only recorded for as long as the phone stays awake. With this on, the screen is held on — but only while a charger is connected, never on battery.")
                    .mwNote()
                SettingToggle("Keep running in the background while charging", isOn: $settings.keepsRunningInBackground)
                Text("Plays silence, mixed with whatever else is playing, so the readings, the paired battery gauge and the session recording carry on with the app in the background or the screen locked. The Live Activity may still show as paused: iOS can refuse updates from an app that is only playing audio. It starts when you open MiniWatts with a charger connected, and stops five seconds after you unplug, or after three minutes plugged in without charging — full or held. iOS will not let it start from the background, so plugging in later needs MiniWatts opened once.")
                    .mwNote()
                KeepAliveStatus()
                Text("A charge session survives the app being backgrounded: it ends when you unplug, not when you switch away. Any stretch the app missed is left out of the totals rather than estimated, and the session says how much of itself was actually measured.")
                    .mwNote()
            }
        }
    }
}

private struct KeepAliveStatus: View {
    @Environment(BackgroundKeepAlive.self) private var keepAlive

    var body: some View {
        Group {
            switch keepAlive.playback {
            case .running:
                Label("Background: keeping MiniWatts running", systemImage: "waveform")
                    .foregroundStyle(Color.mwAccent)
            case .interrupted:
                Label("Background: interrupted by another audio session", systemImage: "waveform.slash")
                    .foregroundStyle(Color.mwMuted)
            case .off:
                if let error = keepAlive.lastError {
                    Label("Background: could not start — \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.mwMuted)
                }
            }
        }
        .font(.caption)
    }
}

import SwiftUI

/// The Power tab. The page itself reads nothing that moves with the tick: each panel reads
/// what it shows, so a tick re-runs panels and not the page. See `PageScaffold`.
struct DashboardView: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var showsSettings = false

    var body: some View {
        PageScaffold("MiniWatts", glow: monitor.powerTint) {
            PowerDialPanel()
            if monitor.thermal.state.isThrottling { ThrottleBanner() }
            BatteryPanel()
            ForecastPanel()
            PowerPathPanel()
            LivePowerPanel()
            CurrentChargePanel()
            if !monitor.sensorsAvailable {
                Panel("Sensors", systemImage: "sensor") {
                    EmptyNote(text: "No HID power sensors were found. On the simulator this is expected — IOKit reads the Mac's battery and the phone's PMU sensors do not exist. Run on the device for real numbers.",
                              systemImage: "exclamationmark.triangle")
                }
            }
        } toolbar: {
            Button("Settings", systemImage: "gearshape") { showsSettings = true }
                .tint(.mwAccent)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }
}

extension PowerMonitor {
    /// The colour of the dial and of the light behind the page: red while iOS is throttling,
    /// otherwise by where the power comes from.
    var powerTint: Color {
        if thermal.state.isThrottling { return .mwDanger }
        if snapshot.isWireless { return .mwWireless }
        return snapshot.externalConnected ? .mwAccent : .mwLoss
    }
}

extension RemoteBattery.State {
    /// The transport paired readings come over. A product name, so never translated.
    var sourceName: String { pairingKind?.rawValue ?? Formatting.placeholder }
}

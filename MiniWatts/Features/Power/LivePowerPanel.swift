import SwiftUI

/// The last three minutes, on both sides of the charge IC.
struct LivePowerPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let window = monitor.live
        Panel("Last 3 minutes", systemImage: "waveform.path.ecg",
              trailing: Text("\(window.samples.count) samples")) {
            VStack(alignment: .leading, spacing: 8) {
                LivePowerChart(window: window)
                HStack(spacing: 14) {
                    LegendDot(color: .mwAccent, text: "From charger")
                    LegendDot(color: .mwBattery, text: "Into battery", dashed: true)
                }
            }
        }
    }
}

import SwiftUI

/// Why charging may have slowed down. The page shows it only while iOS is throttling.
struct ThrottleBanner: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let state = monitor.thermal.state
        Panel(accent: .mwDanger) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "thermometer.high")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.mwDanger)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("High system thermal pressure")
                        .font(.system(size: 14, weight: .semibold))
                    Text(state.chargingEffect).mwNote()
                    Text("\(Text(state.title)) for \(Formatting.duration(monitor.thermalStateDuration))")
                        .mwMono(size: 10)
                        .foregroundStyle(Color.mwMuted)
                }
            }
        }
    }
}

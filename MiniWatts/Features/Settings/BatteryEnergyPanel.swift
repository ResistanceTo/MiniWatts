import SwiftUI

/// The pack energy that turns percent per hour into watts. See `PackEnergy`.
struct BatteryEnergyPanel: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Panel("Battery energy", systemImage: "battery.100.bolt") {
            VStack(alignment: .leading, spacing: 12) {
                BatteryEnergyField(wattHours: $settings.batteryWattHours)
                Text("Used for the %-rate estimate, which is the sole way to see discharge power — no discharge-current sensor is exposed to a sandboxed app — and for checking the charging sensors against how fast the battery level rises. Look up your model's rating and enter it here.")
                    .mwNote()
                if let rating = PackEnergy.modelRating {
                    EnergySuggestion(text: "Rated for this model: \(Formatting.number(rating.wattHours, decimals: 2)) Wh (\(rating.source))",
                                     suggested: rating.wattHours, wattHours: $settings.batteryWattHours)
                }
                ReportedEnergy(wattHours: $settings.batteryWattHours)
            }
        }
    }
}

/// What the gauge, or the newest log that carries a full charge capacity, says about the
/// pack; not every log does. A view of its own because it reads the snapshot, which would
/// otherwise re-run the field above it every second.
private struct ReportedEnergy: View {
    @Binding var wattHours: Double
    @Environment(PowerMonitor.self) private var monitor
    @Environment(BatteryArchive.self) private var archive

    var body: some View {
        if let design = monitor.snapshot.gauge.designMilliampHours, design > 0 {
            EmptyNote(text: "IOKit reported a design capacity of \(design) mAh on this system, so that value is being used instead.",
                      systemImage: "checkmark.circle")
        } else if let (day, estimate) = estimateFromLogs {
            EnergySuggestion(text: "Estimate from \(day) at 3.87 V: \(Formatting.number(estimate, decimals: 2)) Wh",
                             suggested: estimate, wattHours: $wattHours)
        }
    }

    private var estimateFromLogs: (day: String, wattHours: Double)? {
        for day in archive.days {
            if let estimate = PackEnergy.suggestion(from: day) { return (day.id, estimate) }
        }
        return nil
    }
}

/// A figure on offer, with a button while it is not the one in use.
private struct EnergySuggestion: View {
    let text: LocalizedStringResource
    let suggested: Double
    @Binding var wattHours: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).mwNote()
            Spacer()
            if abs(wattHours - suggested) > 0.005 {
                Button("Use") { wattHours = suggested }
                    .font(.caption.weight(.semibold))
                    .tint(.mwAccent)
            }
        }
    }
}

import SwiftUI

/// The battery as it is now: the level, the cell's own voltage, current and temperature, and
/// what the gauge adds through a paired reading.
struct BatteryPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let snapshot = monitor.snapshot
        let unit = settings.temperatureUnit
        Panel("Battery", systemImage: "battery.100") {
            VStack(spacing: 12) {
                if let percent = snapshot.percent {
                    BarRow(title: Text("Charge level"),
                           detail: Formatting.percent(Double(percent)),
                           fraction: Double(percent) / 100,
                           tint: .mwLevel(percent),
                           subtitle: DashboardFigures.timeRemaining(snapshot, forecast: monitor.rate?.forecast)
                               .map(Self.text))
                }
                HStack(alignment: .top, spacing: 10) {
                    Metric(caption: "Cell voltage", value: Formatting.number(snapshot.batteryVolts, decimals: 2),
                           unit: "V", size: 20)
                    Metric(caption: "Cell current", value: Formatting.number(snapshot.batteryAmps, decimals: 2),
                           unit: "A", tint: (snapshot.batteryAmps ?? 0) > 0 ? .mwBattery : .primary, size: 20)
                    Metric(caption: "Cell temp", value: unit.number(snapshot.batteryTemperature),
                           unit: unit.symbol, tint: .mwTemperature(snapshot.batteryTemperature, missing: .primary),
                           size: 20)
                }
                GaugeMetrics(gauge: snapshot.gauge)
                if let readAt = snapshot.pairedReadAt {
                    PairedSource(name: monitor.pairing.sourceName, updated: snapshot.registryUpdatedAt ?? readAt)
                }
            }
        }
    }

    /// Two whole sentences rather than a fragment glued to a number: word order around the
    /// duration is not the same in every language.
    private static func text(_ remaining: DashboardFigures.TimeRemaining) -> Text {
        switch remaining {
        case .toFull(let seconds): Text("full in \(Formatting.countdown(seconds))")
        case .toEmpty(let seconds): Text("empty in \(Formatting.countdown(seconds))")
        }
    }
}

/// The gauge's mAh, health and cycles. Nothing at all where the sandbox hides them, which on
/// a phone is wherever there is no paired reading.
private struct GaugeMetrics: View {
    let gauge: BatteryGauge

    var body: some View {
        if gauge.remainingMilliampHours != nil || gauge.cycleCount != nil || gauge.healthPercent != nil {
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Remaining", value: Formatting.number(gauge.remainingMilliampHours), unit: "mAh",
                       tint: .mwBattery, footnote: gauge.fullMilliampHours.map { Text("of \($0) mAh") }, size: 20)
                Metric(caption: "Health", value: Formatting.number(gauge.healthPercent, decimals: 1), unit: "%",
                       footnote: gauge.designMilliampHours.map { Text("design \($0) mAh") }, size: 20)
                Metric(caption: "Cycles", value: Formatting.number(gauge.cycleCount), size: 20)
            }
        }
    }
}

/// Where the paired numbers came from, and how old they are.
private struct PairedSource: View {
    let name: String
    let updated: Date

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text("Source: \(name) · gauge updated \(Formatting.clock(updated))")
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(Color.mwMuted)
    }
}

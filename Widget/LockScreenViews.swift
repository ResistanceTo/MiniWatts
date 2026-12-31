import SwiftUI
import WidgetKit

struct CircularBatteryView: View {
    let reading: ChargeReading?

    var body: some View {
        Gauge(value: Double(reading?.percent ?? 0), in: 0...100) {
            Image(systemName: reading?.symbolName ?? "battery.0percent")
        } currentValueLabel: {
            // While plugged in the centre shows the power going in and the ring shows
            // the level; on battery the centre is the level itself.
            if let reading, reading.externalConnected, let watts = reading.watts {
                Text(verbatim: "\(Formatting.number(watts, decimals: 0))W")
            } else {
                Text(verbatim: Formatting.number(reading?.percent))
            }
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }
}

struct RectangularBatteryView: View {
    let entry: BatteryEntry

    var body: some View {
        if let reading = entry.reading {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: reading.symbolName)
                        .accessibilityHidden(true)
                    Text(reading.statusTitle)
                        .lineLimit(1)
                }
                .font(.headline)
                .widgetAccentable()
                if let watts = reading.watts, let source = reading.source {
                    HStack(spacing: 4) {
                        Text(verbatim: "\(Formatting.watts(watts)) W")
                            .monospacedDigit()
                        Text(source.caption)
                    }
                    .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(verbatim: reading.percentText)
                        .monospacedDigit()
                    FreshnessLabel(entry: entry)
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No reading")
        }
    }
}

struct InlineBatteryView: View {
    let reading: ChargeReading?

    var body: some View {
        if let reading {
            Label {
                if let watts = reading.watts {
                    Text(verbatim: "\(Formatting.watts(watts)) W · \(reading.percentText)")
                } else {
                    Text(verbatim: reading.percentText)
                }
            } icon: {
                Image(systemName: reading.symbolName)
            }
        } else {
            Text("No reading")
        }
    }
}

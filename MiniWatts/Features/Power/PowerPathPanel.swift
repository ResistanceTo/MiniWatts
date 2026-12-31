import SwiftUI

/// What comes in, what reaches the cell, and what is left between the two.
struct PowerPathPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let snapshot = monitor.snapshot
        Panel("Power path", systemImage: "arrow.triangle.branch",
              trailing: snapshot.adapterUtilisation.map { Text("\(Int(($0 * 100).rounded()))% of adapter") }) {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Metric(caption: snapshot.isInputAtCoil ? "At charging coil" : "At phone port",
                           value: Formatting.watts(snapshot.inputWatts),
                           unit: "W", tint: .mwAccent, footnote: inputSource(snapshot), size: 22)
                    Metric(caption: "Into cell",
                           value: Formatting.watts(snapshot.batteryWatts.map { max($0, 0) }),
                           unit: "W", tint: .mwBattery, size: 22)
                }
                HStack(alignment: .top, spacing: 10) {
                    Metric(caption: "Load + loss",
                           value: Formatting.watts(snapshot.unaccountedPowerWatts),
                           unit: "W", tint: .mwLoss, size: 22)
                    Metric(caption: "Cell share",
                           value: Formatting.number(snapshot.chargePathEfficiency, decimals: 0),
                           unit: "%", tint: Self.tint(efficiency: snapshot.chargePathEfficiency),
                           footnote: Text("cell watts ÷ measured input watts"), size: 22)
                }
                if let input = snapshot.inputWatts, input > 0.2, let cell = snapshot.batteryWattsBesideInput, cell > 0 {
                    PowerFlowBar(input: input, toBattery: cell)
                }
                notes(snapshot)
            }
        }
    }

    /// Which sensors the input figure was read from.
    private func inputSource(_ snapshot: PowerSnapshot) -> Text {
        if snapshot.inputTelemetry != nil {
            return Text(verbatim: "SystemPowerIn · \(monitor.pairing.sourceName)")
        }
        return snapshot.isWireless ? Text("coil voltage × current") : Text(verbatim: "Charger VQ0u × IQ0u")
    }

    @ViewBuilder
    private func notes(_ snapshot: PowerSnapshot) -> some View {
        if let partial = snapshot.partialInputWatts, let cell = snapshot.batteryWatts {
            PartialInputNote(sensedWatts: partial, cellWatts: cell)
        }
        if snapshot.externalConnected, let shortfall = InputShortfall(snapshot, check: monitor.levelRateCheck) {
            InputShortfallNotes(shortfall: shortfall)
        }
        if snapshot.inputTelemetry != nil {
            Text("Wireless input comes from the battery gauge and updates about every 20 seconds, so it trails the power into the cell. Load, loss and cell share use the gauge's own battery figure from the same moment.")
                .mwNote(.caption2)
        }
        if snapshot.externalConnected, snapshot.isWireless, snapshot.inputWatts == nil, snapshot.partialInputWatts == nil {
            EmptyNote(text: "Charging wirelessly. The charge IC exposes the coil's voltage but no current to pair with it, so the power coming in cannot be measured — only what reaches the cell. The figure the charger reports about itself is a ceiling, not a reading, and does not move.",
                      systemImage: "wave.3.right")
        }
    }

    private static func tint(efficiency: Double?) -> Color {
        switch efficiency {
        case nil: .primary
        case let percent? where percent >= 85: .mwBattery
        case let percent? where percent >= 70: .mwLoss
        default: .mwDanger
        }
    }
}

/// The input-versus-stored split, drawn as one bar so unaccounted power has a size.
private struct PowerFlowBar: View {
    let input: Double
    let toBattery: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geometry in
                let stored = CGFloat(min(toBattery / input, 1))
                HStack(spacing: 2) {
                    Capsule()
                        .fill(Theme.gradient(.mwBattery))
                        .frame(width: max(2, geometry.size.width * stored - 1))
                    Capsule()
                        .fill(Theme.gradient(.mwLoss).opacity(0.7))
                }
            }
            .frame(height: 8)
            HStack {
                Text("stored in cell").font(.caption2).foregroundStyle(Color.mwBattery)
                Spacer()
                Text("system load + losses").font(.caption2).foregroundStyle(Color.mwLoss)
            }
        }
        // The two figures are already read out above it.
        .accessibilityHidden(true)
    }
}

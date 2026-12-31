import SwiftUI

/// What is being drawn, against what the adapter is rated for.
struct AdapterDrawPanel: View {
    let snapshot: PowerSnapshot
    let diagnosis: ChargePathDiagnosis
    let shortfall: InputShortfall?

    var body: some View {
        Panel("Draw vs rating", systemImage: "gauge.with.dots.needle.67percent",
              trailing: Text(verbatim: snapshot.adapter.sourceText(isWireless: snapshot.isWireless))) {
            VStack(alignment: .leading, spacing: 14) {
                figures
                if snapshot.inputTelemetry != nil {
                    Text("Reported by the battery gauge about every 20 seconds.").mwNote()
                } else if snapshot.inputWatts != nil, !snapshot.isWireless {
                    Text("Measured at the phone's USB-C rail (VQ0u × IQ0u). The adapter value is a negotiated ceiling, not a wall-meter reading.")
                        .mwNote()
                }
                if let utilisation = snapshot.adapterUtilisation {
                    BarRow(title: Text("Adapter utilisation"),
                           detail: Formatting.percent(utilisation * 100),
                           fraction: utilisation,
                           tint: utilisation >= ChargePathDiagnosis.ordinaryUtilisation ? .mwBattery : .mwLoss)
                }
                explanation
            }
        }
    }

    private var figures: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Formatting.watts(snapshot.inputWatts))
                .mwReadout(size: snapshot.inputWatts == nil ? 30 : 44)
                .foregroundStyle(snapshot.inputWatts == nil ? Color.mwMuted.opacity(0.55) : .mwAccent)
            Text(verbatim: "W")
                .font(.system(size: 18, weight: .medium, design: .rounded))
                .foregroundStyle(Color.mwMuted)
            Text("of")
                .font(.system(size: 14))
                .foregroundStyle(Color.mwMuted)
                .padding(.horizontal, 2)
            Text(Formatting.number(snapshot.adapter.ratedWatts, decimals: 0))
                .mwReadout(size: 26)
                .foregroundStyle(snapshot.adapter.ratedWatts == nil ? Color.mwMuted : .primary)
            Text("W rated")
                .font(.system(size: 13))
                .foregroundStyle(Color.mwMuted)
        }
        .accessibilityElement(children: .combine)
    }

    /// The interesting question on this page is why the phone is not pulling the full rating,
    /// so the most likely explanation is spelled out rather than left to be inferred from
    /// four separate numbers. One at a time: an input figure known to be short, or that may
    /// be, comes before any reason for a low draw. A half reading looks exactly like a phone
    /// drawing half the rating, and would be blamed on the cable.
    @ViewBuilder
    private var explanation: some View {
        if let partial = snapshot.partialInputWatts, let cell = snapshot.batteryWatts {
            PartialInputNote(sensedWatts: partial, cellWatts: cell)
        } else if let shortfall, shortfall.isWarning {
            InputShortfallNotes(shortfall: shortfall, showsAgreement: false)
        } else if snapshot.inputWatts == nil, snapshot.isWireless {
            EmptyNote(text: "Wireless charging has no input-current sensor, so there is nothing to compare against the rating. The voltage and current below are the profile the pad negotiated — a ceiling that stays put while the actual draw moves.",
                      systemImage: "wave.3.right")
        } else if let cause = diagnosis.cause {
            Text(cause.explanation).mwNote()
        }
    }
}

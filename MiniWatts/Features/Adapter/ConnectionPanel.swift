import SwiftUI

/// What the cable and the two plugs are costing.
///
/// The cable itself cannot be identified from the phone: while charging the phone is the
/// sink, so it is the charger that reads the cable's e-marker, and none of that reaches iOS —
/// `IOPortTransportComponentCCUSBPDSOPp` does not even exist there. What is measurable is the
/// consequence, and there are two ways to get at it, which fail in opposite conditions:
///
/// - `PathResistanceMeter` fits the port voltage against the current and needs no reference
///   voltage, but needs the current to have moved.
/// - `PowerSnapshot.inputPathMilliohms` divides the drop from the negotiated voltage by the
///   current, which answers immediately but trusts a contract figure that is a ceiling rather
///   than a reading.
///
/// The bad-cable case is exactly where the fit goes quiet: a collapsed rail pins the current,
/// so there is nothing to fit a slope to. Hence both, with the panel saying which one it is
/// showing.
struct ConnectionPanel: View {
    let snapshot: PowerSnapshot
    let diagnosis: ChargePathDiagnosis

    var body: some View {
        // On either of these a fit may be left over from earlier in the same connection, and
        // the drop and the share of current beside it would be measured against a contract
        // that no longer holds, or against a cable that is not there.
        let isMeasurable = !snapshot.isWireless && !snapshot.adapter.isOnUnreportedProfile
        let resistance = isMeasurable ? diagnosis.resistance : nil
        Panel("Cable and connection", systemImage: "cable.connector.horizontal",
              trailing: resistance?.fit.map { Text("\($0.sampleCount) samples") }) {
            if let resistance {
                PathFigures(snapshot: snapshot, resistance: resistance, isSagging: diagnosis.isSagging)
            } else if snapshot.isWireless {
                EmptyNote(text: "Wireless charging has no cable and no input-current sensor, so there is nothing to measure.",
                          systemImage: "wave.3.right")
            } else if snapshot.adapter.isOnUnreportedProfile {
                EmptyNote(text: "The charger is on an adjustable profile. The phone sets the voltage as it charges, so there is no fixed contract to measure the drop from and no steady supply to fit a line to. The figures come back on a fixed profile.",
                          systemImage: "slider.horizontal.3")
            } else {
                EmptyNote(text: "Waiting for the phone to draw enough to measure a drop. Below about 150 mA there is nothing to divide.",
                          systemImage: "chart.xyaxis.line")
            }
        }
    }
}

private struct PathFigures: View {
    let snapshot: PowerSnapshot
    let resistance: ChargePathDiagnosis.Resistance
    let isSagging: Bool

    private var band: ResistanceBand { ResistanceBand(milliohms: resistance.milliohms) }

    var body: some View {
        let port = snapshot.rails.usb
        let taking = snapshot.inputCurrentUtilisation
        VStack(alignment: .leading, spacing: 12) {
            if isSagging { SagBanner() }
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Path resistance",
                       value: Formatting.number(resistance.milliohms, decimals: 0),
                       unit: "mΩ",
                       tint: isSagging ? .mwDanger : band.tint,
                       footnote: resistance.fit == nil ? Text("from one sample") : Text("fitted over the whole contract"),
                       size: 22)
                Metric(caption: "Voltage drop",
                       value: Formatting.number(snapshot.inputVoltageDropVolts, decimals: 2),
                       unit: "V",
                       tint: isSagging ? .mwDanger : .primary,
                       // Copy with a measurement inside it, so the sentence is extracted and
                       // the number is not.
                       footnote: port.volts.map { Text("\(Formatting.quantity($0, decimals: 2, "V")) at the port") },
                       size: 22)
            }
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Lost in the path",
                       value: Formatting.watts(port.amps.map {
                           PathResistanceEstimate.lossWatts(milliohms: resistance.milliohms, at: $0)
                       }),
                       unit: "W",
                       tint: .mwLoss,
                       footnote: Text("at the current draw"),
                       size: 22)
                Metric(caption: "Taking",
                       value: Formatting.number(taking.map { $0 * 100 }, decimals: 0),
                       unit: "%",
                       tint: (taking ?? 1) < 0.6 ? .mwLoss : .primary,
                       footnote: Text("of the current on offer"),
                       size: 22)
            }
            // Under the banner only a verdict that agrees with it. 260 mΩ is ordinary for a
            // cable, and saying so beside a collapsed rail told the reader both that the
            // cable was at fault and that it was not.
            if !isSagging || band == .high {
                Text(band.verdict).mwNote()
            }
            Group {
                provenance
                Text("Either way this is the whole path — the charger's own regulation, the cable and both plugs — not the cable alone, so it reads best as a comparison between cables on the same charger.")
            }
            .mwNote(.caption2)
            .opacity(0.75)
        }
    }

    /// Where the number came from, in its own words. Two different sentences because the two
    /// methods have to be trusted differently, and a reader deciding whether to go and buy a
    /// cable deserves to know which one they are looking at.
    private var provenance: Text {
        if let fit = resistance.fit {
            // Both numbers are formatted before they reach the sentence, so each interpolates
            // as a plain %@. An Int would interpolate as %lld and leave the literal percent
            // sign next to it.
            let spread = Formatting.quantity(fit.currentSpread, decimals: 2, "A")
            let quality = Formatting.percent(fit.fitQuality * 100)
            return Text("Fitted over \(spread) of current swing, with \(quality) of it on the line.")
        }
        let contract = Formatting.quantity(snapshot.adapter.contractMillivolts.map { Double($0) / 1000 }, decimals: 2, "V")
        return Text("From one sample, against the negotiated \(contract). That figure is a ceiling rather than a measurement, so read this as an order of magnitude. Once the current moves — the taper past 80%, thermal throttling, the phone's own load — it is replaced by a fit that needs no reference at all.")
    }
}

private struct SagBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.mwDanger)
                .accessibilityHidden(true)
            Text("The rail is collapsing under load. The phone is taking well under what the charger offered, and the voltage at the port is far below what was negotiated — the current is being held down to stop it falling further. Try another cable on this charger: if the drop shrinks, it was the cable.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(Color.mwDanger.opacity(0.12))
        )
    }
}

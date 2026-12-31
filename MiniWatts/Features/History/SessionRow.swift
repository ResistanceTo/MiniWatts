import SwiftUI

/// A finished charge in a list, opening onto its page.
struct SessionLink: View {
    let session: ChargeSession

    var body: some View {
        NavigationLink {
            SessionDetailView(session: session)
        } label: {
            SessionRow(session: session)
        }
        .buttonStyle(.plain)
    }
}

private struct SessionRow: View {
    let session: ChargeSession

    var body: some View {
        let totals = session.totals
        let sparkline = Sparkline(session)
        Panel {
            VStack(spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        session.titleText
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(verbatim: "\(Formatting.timestamp(session.start)) · \(Formatting.duration(session.duration))")
                            .mwMono(size: 10)
                            .foregroundStyle(Color.mwMuted)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        // What came in where that was measured, and what was stored where
                        // it was not, each in its own colour.
                        Text(verbatim: Formatting.quantity(totals.measuredInputWattHours ?? totals.measuredBatteryWattHours,
                                                           decimals: 2, "Wh"))
                            .mwReadout(size: 16)
                            .foregroundStyle(totals.measuredInputWattHours == nil ? Color.mwBattery : Color.mwAccent)
                        Text("\(session.startPercent)% → \(session.endPercent)%")
                            .mwMono(size: 10)
                            .foregroundStyle(Color.mwMuted)
                    }
                }
                HStack(spacing: 10) {
                    SparklineView(sparkline: sparkline)
                        .frame(height: 26)
                    if let efficiency = totals.chargePathEfficiencyPercent {
                        Pill(text: Text(verbatim: Formatting.percent(efficiency)),
                             systemImage: "arrow.triangle.swap", tint: .mwLoss)
                    }
                    if session.throttledFraction > 0.05 {
                        Pill(text: Text("\(Formatting.percent(session.throttledFraction * 100)) hot"),
                             systemImage: "thermometer.high", tint: .mwDanger)
                    }
                    if session.isWireless { Pill.magSafe }
                }
            }
        }
    }
}

import SwiftUI

struct SessionEnergyDetail: View {
    let session: ChargeSession

    var body: some View {
        Panel("Energy", systemImage: "bolt.circle",
              trailing: Text(verbatim: Formatting.duration(session.duration))) {
            VStack(alignment: .leading, spacing: 12) {
                EnergyMetrics(totals: session.totals, gainedPercent: session.gainedPercent, size: 21)
                if session.totals.integratedSeconds < session.duration * 0.9 {
                    Text("Measured for \(Formatting.duration(session.totals.integratedSeconds)) of \(Formatting.duration(session.duration)) — the app was backgrounded for the rest, and those gaps are excluded rather than estimated.")
                        .mwNote(.caption2)
                }
            }
        }
    }
}

struct SessionCurveDetail: View {
    let session: ChargeSession

    var body: some View {
        let peak = session.measuredPeakInputWatts ?? session.measuredPeakBatteryWatts
        Panel("Charge curve", systemImage: "chart.xyaxis.line",
              trailing: peak.map { Text("peak \(Formatting.number($0, decimals: 1)) W") }) {
            if session.samples.isEmpty {
                EmptyNote(text: "This session ended before the first sample was written.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SessionPowerChart(samples: session.samples)
                    HStack(spacing: 14) {
                        LegendDot(color: .mwAccent, text: "From charger")
                        LegendDot(color: .mwBattery, text: "Into battery", dashed: true)
                        if session.throttledFraction > 0 {
                            LegendDot(color: .mwDanger.opacity(0.4), text: "Throttled")
                        }
                    }
                }
            }
        }
    }
}

struct SessionClimateDetail: View {
    let session: ChargeSession
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Panel("Level and temperature", systemImage: "thermometer.variable") {
            if session.samples.isEmpty {
                EmptyNote(text: "No samples recorded.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SessionClimateChart(samples: session.samples, unit: settings.temperatureUnit)
                    HStack(spacing: 14) {
                        LegendDot(color: .mwWireless, text: "Charge %")
                        LegendDot(color: .mwLoss, text: "Battery temperature")
                    }
                }
            }
        }
    }
}

/// Same charger, different cable — the comparison the path resistance exists for: see
/// `ChargeHistory.pathFitsSharingAdapter`. Hidden entirely until there are at least two
/// charges to set against each other.
struct SessionCableDetail: View {
    let session: ChargeSession
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let fits = monitor.history.pathFitsSharingAdapter(with: session)
        if !fits.isEmpty {
            Panel("Cable comparison", systemImage: "cable.connector.horizontal",
                  trailing: Text("\(fits.count) sessions")) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(fits) { fit in
                        let isThis = fit.id == session.id
                        SelectableRow(isActive: isThis) {
                            Text(verbatim: Formatting.timestamp(fit.start))
                                .mwMono(size: 12, weight: isThis ? .semibold : .regular)
                            Spacer(minLength: 8)
                            Text(verbatim: Self.resistance(fit.pathMilliohms))
                                .mwReadout(size: 14, weight: .semibold)
                                .foregroundStyle(isThis ? Color.mwAccent : Color.mwMuted)
                        }
                    }
                    if let note = note(on: fits) { Text(note).mwNote() }
                }
            }
        }
    }

    static func resistance(_ milliohms: Double?) -> String {
        Formatting.quantity(milliohms, decimals: 0, "mΩ")
    }

    /// Where this session landed among the others on the same charger. Only the two
    /// ends are worth a sentence — being the best says the connection is as good as
    /// this charger has seen, and being worse than the best says by how much.
    private func note(on fits: [ChargeSession]) -> LocalizedStringResource? {
        guard let best = fits.first?.pathMilliohms,
              let mine = fits.first(where: { $0.id == session.id })?.pathMilliohms else { return nil }
        guard mine - best >= 25 else {
            return "The lowest path resistance recorded on this charger. Whatever was plugged in here is as good as it has seen."
        }
        return "\(Self.resistance(mine - best)) above the best this charger has recorded. Same charger, so that difference is the cable and the plugs — not the adapter."
    }
}

struct SessionFactsDetail: View {
    let session: ChargeSession
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Panel("Details", systemImage: "list.bullet") {
            VStack(spacing: 0) {
                DetailRow(label: "Started", value: Formatting.timestamp(session.start))
                DetailRow(label: "Ended", value: session.end.map(Formatting.timestamp))
                DetailRow(label: "Adapter", value: session.adapterName)
                DetailRow(label: "Rated", value: watts(session.adapterRatedWatts, decimals: 0))
                DetailRow(label: "Peak from charger", value: watts(session.measuredPeakInputWatts))
                DetailRow(label: "Peak into cell", value: watts(session.measuredPeakBatteryWatts))
                DetailRow(label: "Peak cell temp", value: session.peakBatteryTemperature.map(settings.temperatureUnit.reading))
                DetailRow(label: "Average in", value: watts(session.totals.averageInputWatts))
                DetailRow(label: "Path resistance", value: session.pathMilliohms.map(SessionCableDetail.resistance))
                DetailRow(label: "Throttled", value: Formatting.duration(session.throttledSeconds))
                DetailRow(label: "Samples", value: Formatting.number(session.samples.count))
                DetailRow(label: "Transport", value: DetailRow.transportName(wireless: session.isWireless))
            }
        }
    }

    /// Nil stays nil, which leaves the row out.
    private func watts(_ value: Double?, decimals: Int = 2) -> String? {
        value.map { Formatting.quantity($0, decimals: decimals, "W") }
    }
}

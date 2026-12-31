import Charts
import SwiftUI

/// Log readings are separate from live IOKit values, even when their units match.
struct BatteryDetails: View {
    let day: BatteryDay
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if ["NominalChargeCapacity", "DesignCapacity", "MaximumFCC", "AppleRawMaxCapacity",
            "QmaxCell0"].contains(where: { day.values[$0] != nil }) || day.lastQmaxCycle != nil {
            capacityPanel
        }
        if day.resistance != nil || !day.raIndices.isEmpty {
            resistancePanel
        }
        diagnosticsPanel
    }

    private var capacityPanel: some View {
        Panel("Capacity references", systemImage: "battery.100.bolt") {
            VStack(spacing: 0) {
                DetailRow(label: "Design capacity", value: reading("DesignCapacity", "mAh"))
                DetailRow(label: "Full charge", value: reading("NominalChargeCapacity", "mAh"))
                DetailRow(label: "Peak full charge", value: reading("MaximumFCC", "mAh"))
                DetailRow(label: "Raw maximum", value: reading("AppleRawMaxCapacity", "mAh"))
                DetailRow(label: "Full charge vs. design", value: percent("DesignCapacity"))
                DetailRow(label: "Full charge vs. peak", value: percent("MaximumFCC"))
                DetailRow(label: "Qmax (cell 0)", value: reading("QmaxCell0", "mAh"))
                DetailRow(label: "Last Qmax update at cycle", value: day.lastQmaxCycle.map { Formatting.number($0) })
            }
            EmptyNote(text: "Ratios use the full charge capacity and the reference reported in this log. The system percentage may differ.")
        }
    }

    private var resistancePanel: some View {
        Panel("Cell resistance", systemImage: "waveform.path.ecg") {
            // R15 is the empty end of the table, about 14 times the next highest in the
            // logs checked. On the same axis it flattens every other bar to a line.
            let charted = day.raIndices.filter { $0 < 15 }
            if !charted.isEmpty {
                Chart(charted, id: \.self) { index in
                    if let value = day.values["RaTable_\(index)"] {
                        BarMark(x: .value("Ra", "R\(index)"), y: .value("mΩ", value))
                            .cornerRadius(3)
                            .foregroundStyle(Color.mwAccent)
                    }
                }
                .chartYAxisLabel("mΩ")
                .frame(height: 138)
            }
            DetailRow(label: "R15 (not in the chart)", value: reading("RaTable_15", "mΩ"))
            DetailRow(label: "Weighted Ra", value: reading("WeightedRa", "mΩ"))
            DetailRow(label: "Chemical weighted Ra", value: reading("ChemicalWeightedRa", "mΩ"))
            EmptyNote(text: "The gauge reports resistance by table index. Charger and cable resistance are measured separately.")
        }
    }

    private var diagnosticsPanel: some View {
        Panel("Battery diagnostics", systemImage: "list.bullet.rectangle") {
            VStack(spacing: 0) {
                DetailRow(label: "Unexpected shutdowns", value: reading("LifetimeUPOCount"))
                if !day.safetyCounters.isEmpty {
                    DetailRow(label: "Safety events", value: Formatting.logged(day.safetyCounters.reduce(0, +)))
                    DetailRow(label: "Counters present", value: "\(day.safetyCounters.count) / 19")
                }
                DetailRow(label: "Serial change flag", value: reading("BatterySerialChanged"))
                DetailRow(label: "Manufacturing code", value: day.values["WeekMfd"].map { String(Int($0)) })
                DetailRow(label: "Maximum pack voltage", value: reading("MaximumPackVoltage", "mV"))
                DetailRow(label: "Minimum pack voltage", value: reading("MinimumPackVoltage", "mV"))
                DetailRow(label: "Maximum charge current", value: reading("MaximumChargeCurrent", "mA"))
                DetailRow(label: "Maximum discharge current", value: reading("MaximumDischargeCurrent", "mA"))
                DetailRow(label: "Maximum temperature (est.)",
                          value: temperature("MaximumTemperature") ?? temperature("MaximumPackTemperature"))
                DetailRow(label: "Minimum temperature (est.)",
                          value: temperature("MinimumTemperature") ?? temperature("MinimumPackTemperature"))
            }
            EmptyNote(text: "Extremes may cover the battery’s lifetime. Temperature scaling is estimated. Flags alone cannot verify battery authenticity or safety.")
            DisclosureGroup("Reported fields") {
                VStack(spacing: 0) {
                    ForEach(day.values.keys.sorted(), id: \.self) { key in
                        DetailRow(rawLabel: key, value: Formatting.logged(day.values[key], grouped: false))
                    }
                }
            }
            .font(.subheadline)
        }
    }

    /// Nil, which leaves the row out, when the log does not have the field.
    private func reading(_ field: String, _ unit: String? = nil) -> String? {
        day.values[field].map { Formatting.logged($0, unit) }
    }

    private func percent(_ reference: String) -> String? {
        day.capacityPercent(relativeTo: reference).map { "\(Formatting.number($0, decimals: 1))%" }
    }

    private func temperature(_ key: String) -> String? {
        guard let raw = day.values[key] else { return nil }
        // Gauge extremes are commonly expressed in tenths of a degree. Where
        // that scale is implausible, keep the raw value in Reported fields.
        let celsius = raw / 10
        guard (-40...90).contains(celsius) else { return nil }
        return settings.temperatureUnit.reading(celsius)
    }
}

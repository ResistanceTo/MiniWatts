import SwiftUI

/// The map, and the three temperatures people look for first.
struct HeatMapPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let snapshot = monitor.snapshot
        let temperatures = snapshot.temperatures
        let unit = settings.temperatureUnit
        let form = DeviceForm.current
        Panel("Heat map · schematic", systemImage: form.symbolName,
              trailing: Text("\(temperatures.readings.count) sensors")) {
            VStack(spacing: 12) {
                DeviceHeatMap(readings: Self.zoneReadings(temperatures), form: form, unit: unit,
                              height: form == .phone ? 250 : 320)
                    .frame(maxWidth: .infinity)
                TemperatureScale(unit: unit)
                if let hottest = temperatures.hottest {
                    // All three name the sensor they came from, so the columns are the same
                    // height and their captions and numbers line up. The caption says what the
                    // reading is; the raw name adds which die it was, and on this screen that
                    // is the whole question.
                    HStack(alignment: .top, spacing: 10) {
                        metric("Hottest", hottest.value, source: hottest.sourceText, in: unit)
                        metric("Battery", snapshot.batteryTemperature, source: Self.batterySource(snapshot), in: unit)
                        metric("Charge IC", snapshot.chargerTemperature,
                               source: temperatures.hottest(in: .charger)?.sourceText, in: unit)
                    }
                }
                Text(form.mapCaption).mwNote(.caption2)
            }
        }
    }

    private func metric(_ caption: LocalizedStringResource, _ celsius: Double?, source: Text?,
                        in unit: TemperatureDisplayUnit) -> Metric {
        Metric(caption: caption, value: unit.number(celsius), unit: unit.symbol,
               tint: .mwTemperature(celsius, missing: .primary), footnote: source, size: 22)
    }

    /// One reading per zone, which is what the map draws: the hottest *live* one, or for the
    /// battery the median its readout uses.
    ///
    /// It used to take the zone's first reading, which included `PMU tcal` — a calibration
    /// constant pinned at 51.8 °C. That made the SoC blob permanently red and put a 52° pin on
    /// the map while the "Hottest" readout right underneath said 44°.
    private static func zoneReadings(_ temperatures: TemperatureSummary) -> [(zone: ThermalZone, celsius: Double)] {
        temperatures.byZone.compactMap { group in
            group.representative.map { (group.zone, $0) }
        }
    }

    /// Where the battery figure came from: the sensors, or the registry where there are none
    /// — in the simulator, and on a model whose battery sensors go unrecognised but which has
    /// a paired reading. That is a different provenance and worth saying so.
    private static func batterySource(_ snapshot: PowerSnapshot) -> Text? {
        let readings = snapshot.temperatures.batteryReadings
        if readings.count > 1 { return Text("median of \(readings.count) battery sensors") }
        if let reading = readings.first { return reading.sourceText }
        return snapshot.gauge.celsius == nil ? nil : Text(verbatim: "IOPMPowerSource")
    }
}

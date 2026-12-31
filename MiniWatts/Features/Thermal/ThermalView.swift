import SwiftUI

struct ThermalView: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some View {
        PageScaffold("Thermal", glow: .mwTemperature(monitor.snapshot.temperatures.hottest?.value, missing: .mwAccent)) {
            let temperatures = monitor.snapshot.temperatures
            ThermalStatePanel()
            if temperatures.readings.isEmpty {
                Panel("Sensors", systemImage: "sensor") {
                    EmptyNote(text: temperatures.exclusions.isEmpty
                              ? "No temperature sensors were found. The simulator has none; on a device they appear as soon as the app has read the HID service list."
                              : "Temperature sensors answered, but every value was excluded from derived readings. See the filter details below.",
                              systemImage: "exclamationmark.triangle")
                }
            } else {
                HeatMapPanel()
                TemperatureTrendPanel()
            }
            if !temperatures.exclusions.isEmpty {
                Panel("Excluded from derived temperatures", systemImage: "exclamationmark.triangle") {
                    ExcludedTemperatures(exclusions: temperatures.exclusions)
                }
            }
            ForEach(temperatures.byZone) { zone in
                ZonePanel(group: zone, unit: settings.temperatureUnit)
            }
            if !temperatures.readings.isEmpty {
                EmptyNote(text: DeviceForm.current.sensorCaveat, systemImage: "exclamationmark.circle")
                    .padding(.horizontal, 4)
            }
        }
    }
}

private struct TemperatureTrendPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Panel("Hottest sensor, last 3 minutes", systemImage: "chart.line.uptrend.xyaxis") {
            LiveTemperatureChart(window: monitor.live, unit: settings.temperatureUnit)
        }
    }
}

import SwiftUI

/// Temperatures are read, stored and coloured in Celsius; this only changes how
/// they are written (#25).
struct UnitsPanel: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Panel("Units", systemImage: "thermometer.medium") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Temperature")
                    .font(.system(size: 14, weight: .medium))
                Picker("Temperature", selection: $settings.temperatureUnitSetting) {
                    Text("Automatic").tag(TemperatureUnitSetting.automatic)
                    Text(verbatim: TemperatureDisplayUnit.celsius.symbol).tag(TemperatureUnitSetting.celsius)
                    Text(verbatim: TemperatureDisplayUnit.fahrenheit.symbol).tag(TemperatureUnitSetting.fahrenheit)
                }
                .pickerStyle(.segmented)
                Text("Automatic follows your region and the Temperature setting under General › Language & Region in the Settings app, which is \(TemperatureDisplayUnit.regional.symbol) on this device. Applies to the app, the floating meter, the Live Activity and the widget. Raw data always shows the sensors' own °C.")
                    .mwNote()
            }
        }
    }
}

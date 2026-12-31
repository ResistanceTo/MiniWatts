import Foundation

/// What one frame of the floating meter shows.
nonisolated struct FloatingMeterData: Hashable, Sendable {
    let reading: ChargeReading
    let socTemperature: Double?
    let chargerTemperature: Double?
    let hottestTemperature: Double?
    let hottestSensorName: String?
    let thermalState: ProcessInfo.ThermalState
    /// The temperatures above stay in Celsius, which their colours are keyed to; this
    /// is only the scale they are written in.
    let temperatureUnit: TemperatureDisplayUnit

    init(_ snapshot: PowerSnapshot, thermalState: ProcessInfo.ThermalState, temperatureUnit: TemperatureDisplayUnit) {
        reading = ChargeReading(snapshot)
        socTemperature = snapshot.socTemperature
        chargerTemperature = snapshot.chargerTemperature
        hottestTemperature = snapshot.temperatures.hottest?.value
        hottestSensorName = snapshot.temperatures.hottest?.name
        self.thermalState = thermalState
        self.temperatureUnit = temperatureUnit
    }

    func celsius(_ temperature: FloatingTemperature) -> Double? {
        switch temperature {
        case .soc: socTemperature
        case .battery: reading.batteryTemperature
        case .charger: chargerTemperature
        case .hottest: hottestTemperature
        }
    }

    /// The hottest reading can be any sensor, so it says which. The others are named by
    /// their title.
    func sensorName(_ temperature: FloatingTemperature) -> String? {
        temperature == .hottest ? hottestSensorName : nil
    }
}

/// The temperatures the window can show, in the order it shows them. Three of them are the
/// live activity's too, under the same names and symbols.
nonisolated enum FloatingTemperature: CaseIterable, Sendable {
    case soc
    case battery
    case charger
    case hottest

    var title: LocalizedStringResource {
        switch self {
        case .soc: LiveActivityMetric.socTemperature.shortTitle
        case .battery: LiveActivityMetric.batteryTemperature.shortTitle
        case .charger: "Charger"
        case .hottest: LiveActivityMetric.hottestTemperature.shortTitle
        }
    }

    var symbolName: String {
        switch self {
        case .soc: LiveActivityMetric.socTemperature.symbolName
        case .battery: LiveActivityMetric.batteryTemperature.symbolName
        case .charger: "powerplug.fill"
        case .hottest: LiveActivityMetric.hottestTemperature.symbolName
        }
    }
}

nonisolated extension FloatingMeterOptions.Temperatures {
    /// What the choice puts in the window: all four, or one on its own.
    var shown: [FloatingTemperature] {
        switch self {
        case .all: FloatingTemperature.allCases
        case .soc: [.soc]
        case .battery: [.battery]
        case .charger: [.charger]
        case .hottest: [.hottest]
        }
    }
}

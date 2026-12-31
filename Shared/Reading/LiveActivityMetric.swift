import Foundation

/// The readings the live activity offers as its main one. The raw values are stored in
/// the user's settings and in the activity's payload.
nonisolated enum LiveActivityMetric: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case chargingPower
    case socTemperature
    case batteryTemperature
    case hottestTemperature

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .chargingPower: "Charging power"
        case .socTemperature: "SoC temperature"
        case .batteryTemperature: "Battery temperature"
        case .hottestTemperature: "Hottest component"
        }
    }

    /// For a row that shows several of them side by side.
    var shortTitle: LocalizedStringResource {
        switch self {
        case .chargingPower: "Power"
        case .socTemperature: "SoC"
        case .batteryTemperature: "Battery"
        case .hottestTemperature: "Hottest"
        }
    }

    var symbolName: String {
        switch self {
        case .chargingPower: "bolt.fill"
        case .socTemperature: "cpu"
        case .batteryTemperature: "battery.75percent"
        case .hottestTemperature: "thermometer.high"
        }
    }
}

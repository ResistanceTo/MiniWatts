import Foundation

/// The charge reading plus the extra temperatures the expanded activity shows. Keeping
/// the `ChargeReading` intact preserves the widget wording and charger-bound lifecycle
/// while allowing the compact presentation to be selected.
///
/// iOS decodes this from an activity an older build may have started, so a property may
/// be added as an optional and none may be renamed.
nonisolated struct ChargeActivityContentState: Codable, Hashable, Sendable {
    var reading: ChargeReading
    var socTemperature: Double?
    var hottestTemperature: Double?
    var hottestSensorName: String?
    var selectedMetric: LiveActivityMetric
    /// The scale the app was showing temperatures in. Optional so a state encoded by
    /// an older build still decodes; the extension then falls back to the shared
    /// setting, and from there to the system's unit.
    var temperatureUnit: TemperatureDisplayUnit?
    /// When the charge began, once that is no longer the start in the activity's attributes,
    /// which are fixed for its life: the phone was moved to another charger while the app was
    /// suspended.
    var chargeStart: Date?

    var date: Date { reading.date }
    var batteryTemperature: Double? { reading.batteryTemperature }

    init(_ snapshot: PowerSnapshot, selectedMetric: LiveActivityMetric, temperatureUnit: TemperatureDisplayUnit) {
        reading = ChargeReading(snapshot)
        socTemperature = snapshot.socTemperature
        hottestTemperature = snapshot.temperatures.hottest?.value
        hottestSensorName = snapshot.temperatures.hottest?.name
        self.selectedMetric = selectedMetric
        self.temperatureUnit = temperatureUnit
    }

    /// The Celsius reading behind a metric. Nil for the power, and for a sensor that did
    /// not answer.
    func celsius(_ metric: LiveActivityMetric) -> Double? {
        switch metric {
        case .chargingPower: nil
        case .socTemperature: socTemperature
        case .batteryTemperature: batteryTemperature
        case .hottestTemperature: hottestTemperature
        }
    }

    /// Whether a reading has moved enough to be worth an update on its own.
    ///
    /// The activity renders one decimal place. A larger threshold made a changing
    /// foreground reading look frozen until the periodic heartbeat.
    func differs(from old: ChargeActivityContentState) -> Bool {
        func moved(_ value: KeyPath<ChargeActivityContentState, Double?>) -> Bool {
            switch (self[keyPath: value], old[keyPath: value]) {
            case let (new?, old?): abs(new - old) >= 0.05
            case (nil, nil): false
            default: true
            }
        }
        return selectedMetric != old.selectedMetric
            || temperatureUnit != old.temperatureUnit
            || hottestSensorName != old.hottestSensorName
            || reading.percent != old.reading.percent
            || reading.source != old.reading.source
            || reading.externalConnected != old.reading.externalConnected
            || reading.isCharging != old.reading.isCharging
            || reading.isOnHold != old.reading.isOnHold
            || reading.isFull != old.reading.isFull
            || moved(\.reading.watts) || moved(\.reading.batteryTemperature)
            || moved(\.socTemperature) || moved(\.hottestTemperature)
    }
}

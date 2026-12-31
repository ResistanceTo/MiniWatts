import Foundation

/// How the activity writes its readings. One decimal everywhere, and the temperatures in
/// the scale the app was set to.
extension ChargeActivityContentState {
    /// A state from an older build does not say which scale; the shared setting does, and
    /// from there the system's unit.
    private var displayUnit: TemperatureDisplayUnit { temperatureUnit ?? TemperatureUnitSetting.shared.resolved }

    private func value(_ metric: LiveActivityMetric) -> Double? {
        metric == .chargingPower ? reading.watts : celsius(metric).map(displayUnit.value(fromCelsius:))
    }

    /// The number alone: "35.1".
    func number(_ metric: LiveActivityMetric) -> String { Formatting.number(value(metric), decimals: 1) }

    /// The number and its unit: "35.1W", "38.2°".
    func quantity(_ metric: LiveActivityMetric) -> String {
        value(metric) == nil ? Formatting.placeholder : number(metric) + metric.unit
    }

    /// The same for VoiceOver, which would read the dash as punctuation.
    func spokenQuantity(_ metric: LiveActivityMetric) -> String {
        value(metric) == nil ? String(localized: "No reading") : quantity(metric)
    }

    /// The reading written progressively shorter, longest first: "35.1W", "35.1", "35";
    /// a temperature keeps its "°" one step longer ("38.2°", "38.2", "38°", "38"), the
    /// sign being narrow enough to stay.
    func compactForms(_ metric: LiveActivityMetric) -> [String] {
        guard let value = value(metric) else { return [Formatting.placeholder] }
        let rounded = Formatting.number(value, decimals: 0)
        let precise = [quantity(metric), number(metric)]
        return metric == .chargingPower ? precise + [rounded] : precise + [rounded + metric.unit, rounded]
    }
}

extension LiveActivityMetric {
    /// A bare "°" in either scale: the Lock Screen has no width to spare.
    var unit: String { self == .chargingPower ? "W" : "°" }
}

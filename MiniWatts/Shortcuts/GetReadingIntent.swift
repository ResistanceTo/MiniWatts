import AppIntents
import Foundation

/// Hands one live reading to Shortcuts.
///
/// Asked for in issue #9, for a charging automation: when the battery gets hot, switch a
/// smart plug off. So the one thing this must never do is return a number it did not
/// just measure — see `ReadingMetric.value(in:)`.
///
/// It runs in MiniWatts' own process. When the app is not running, iOS launches it in
/// the background to perform the intent: no scene, no `RootView`, and no tick, because
/// `GlanceCoordinator` starts that when the app comes to the front. Two consequences:
///
/// - `PowerMonitor.snapshot` is useless here — it is as old as the last tick, which may
///   be hours. The intent reads fresh through `readNow()`, which also skips everything
///   the tick does besides reading (sessions, the live activity, the widget).
/// - It must read through `PowerMonitor` at all rather than build its own sensors. A
///   process gets exactly one working HID client and a second one reads NaN, so an
///   intent that created its own would return no temperature while the app was open.
///   `@Dependency` hands it the one `MiniWattsApp.init` registered.
struct GetReadingIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Get Reading" }

    nonisolated static var description: IntentDescription? {
        IntentDescription("Reads one value from the phone's sensors at the moment the action runs. When a sensor does not answer, the action returns no value — never 0, and never an older reading — so a shortcut can tell the difference.")
    }

    @Parameter(title: "Reading", default: .batteryTemperature)
    var metric: ReadingMetric

    @Parameter(title: "Unit", default: .celsius)
    var unit: TemperatureUnit

    nonisolated static var parameterSummary: some ParameterSummary {
        // The unit only means something for the three temperatures, so it is only
        // offered for them.
        When(\.$metric, .oneOf, [.batteryTemperature, .socTemperature, .hottestTemperature]) {
            Summary("Get \(\.$metric) in \(\.$unit)")
        } otherwise: {
            Summary("Get \(\.$metric)")
        }
    }

    @Dependency private var monitor: PowerMonitor

    nonisolated func perform() async throws -> some IntentResult & ReturnsValue<Double?> {
        let monitor = monitor
        let metric = metric
        let unit = unit
        // The one shared probe reads off the main actor; only its immutable
        // snapshot crosses back before the result is converted for Shortcuts.
        let snapshot = await monitor.readNow()
        let value = metric.value(in: snapshot).map { metric.present($0, in: unit.displayUnit) }
        return .result(value: value)
    }
}

// The cases are declared in Core, and what each one reads. `AppEnum` is added here so that
// Core needs nothing from AppIntents. The names below and the type names are what people's
// shortcuts were built with, and the raw values are what they stored.
nonisolated extension ReadingMetric: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Reading" }

    static var caseDisplayRepresentations: [ReadingMetric: DisplayRepresentation] {
        [
            .batteryTemperature: "Battery temperature",
            .socTemperature: "SoC temperature",
            .hottestTemperature: "Hottest component",
            .chargingPower: "Charging power",
            .chargeLevel: "Charge level",
        ]
    }
}

nonisolated enum TemperatureUnit: String, AppEnum {
    case celsius
    case fahrenheit

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Temperature unit" }

    static var caseDisplayRepresentations: [TemperatureUnit: DisplayRepresentation] {
        [
            .celsius: "Celsius",
            .fahrenheit: "Fahrenheit",
        ]
    }

    /// Asked for by the shortcut, whatever the app itself is set to.
    var displayUnit: TemperatureDisplayUnit {
        switch self {
        case .celsius: .celsius
        case .fahrenheit: .fahrenheit
        }
    }
}

import Foundation
import Observation

/// Every preference, and where each one is stored. The keys and the raw values are on
/// people's phones already: neither may change.
@Observable
final class AppSettings {
    /// Whether to hold the screen awake while the phone is plugged in. On by default:
    /// recording a whole charge is the point of the History tab, and it cannot happen if
    /// the screen locks after thirty seconds.
    var keepsScreenAwake: Bool { didSet { defaults.set(keepsScreenAwake, forKey: Key.keepsScreenAwake) } }

    /// Whether to keep running in the background through a charge. See `BackgroundKeepAlive`.
    var keepsRunningInBackground: Bool {
        didSet { defaults.set(keepsRunningInBackground, forKey: Key.keepsRunningInBackground) }
    }

    /// Whether to show the charging live activity on the Lock Screen, in the Dynamic
    /// Island and in StandBy.
    var showsLiveActivity: Bool { didSet { defaults.set(showsLiveActivity, forKey: Key.showsLiveActivity) } }

    /// The reading used by the compact Dynamic Island presentation. This changes
    /// presentation only; the activity remains charger-bound.
    var liveActivityMetric: LiveActivityMetric {
        didSet { defaults.set(liveActivityMetric.rawValue, forKey: Key.liveActivityMetric) }
    }

    /// Celsius, Fahrenheit, or whatever the system's region asks for (#25). Kept in
    /// the standard defaults like every other setting, and mirrored into the App
    /// Group's so the widget extension can follow it.
    var temperatureUnitSetting: TemperatureUnitSetting {
        didSet {
            defaults.set(temperatureUnitSetting.rawValue, forKey: TemperatureUnitSetting.storageKey)
            sharedDefaults?.set(temperatureUnitSetting.rawValue, forKey: TemperatureUnitSetting.storageKey)
        }
    }

    /// The scale every temperature on screen is written in.
    var temperatureUnit: TemperatureDisplayUnit { temperatureUnitSetting.resolved }

    /// The pack energy the user entered, or the model's default. See `PackEnergy`.
    var batteryWattHours: Double { didSet { defaults.set(batteryWattHours, forKey: Key.batteryWattHours) } }

    /// What the floating meter shows.
    var floatingMeter: FloatingMeterOptions {
        didSet {
            defaults.set(floatingMeter.showsPower, forKey: Key.floatingShowsPower)
            defaults.set(floatingMeter.showsTemperatures, forKey: Key.floatingShowsTemperatures)
            defaults.set(floatingMeter.layout.rawValue, forKey: Key.floatingLayout)
            defaults.set(floatingMeter.temperatures.rawValue, forKey: Key.floatingTemperatures)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// The App Group's, where there is one.
    @ObservationIgnored private let sharedDefaults: UserDefaults?

    private enum Key {
        static let keepsScreenAwake = "keepScreenAwakeWhileCharging"
        static let keepsRunningInBackground = "keepRunningInBackgroundWhileCharging"
        static let showsLiveActivity = "showsLiveActivityWhileCharging"
        static let liveActivityMetric = "liveActivityMetric"
        static let batteryWattHours = "batteryWattHours"
        static let floatingShowsPower = "floatingMeterShowPower"
        static let floatingShowsTemperatures = "floatingMeterShowTemperatures"
        static let floatingLayout = "floatingMeterLayout"
        static let floatingTemperatures = "floatingMeterTemperatureSelection"
    }

    init(defaults: UserDefaults = .standard, sharedDefaults: UserDefaults? = TemperatureUnitSetting.sharedDefaults) {
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
        func flag(_ key: String, default fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func choice<Value: RawRepresentable<String>>(_ key: String, default fallback: Value) -> Value {
            defaults.string(forKey: key).flatMap { Value(rawValue: $0) } ?? fallback
        }
        keepsScreenAwake = flag(Key.keepsScreenAwake, default: true)
        keepsRunningInBackground = flag(Key.keepsRunningInBackground, default: false)
        showsLiveActivity = flag(Key.showsLiveActivity, default: true)
        liveActivityMetric = choice(Key.liveActivityMetric, default: .chargingPower)
        temperatureUnitSetting = choice(TemperatureUnitSetting.storageKey, default: .automatic)
        let stored = defaults.double(forKey: Key.batteryWattHours)
        batteryWattHours = stored > 0 ? stored : PackEnergy.defaultWattHours
        floatingMeter = FloatingMeterOptions(showsPower: flag(Key.floatingShowsPower, default: true),
                                             showsTemperatures: flag(Key.floatingShowsTemperatures, default: true),
                                             layout: choice(Key.floatingLayout, default: .together),
                                             temperatures: choice(Key.floatingTemperatures, default: .all))
    }
}

/// What the floating meter puts in its window.
nonisolated struct FloatingMeterOptions: Hashable, Sendable {
    enum Layout: String, CaseIterable, Sendable {
        case together
        case separatePages
    }

    enum Temperatures: String, CaseIterable, Identifiable, Sendable {
        case all
        case soc
        case battery
        case charger
        case hottest

        var id: Self { self }
    }

    var showsPower = true
    var showsTemperatures = true
    var layout = Layout.together
    var temperatures = Temperatures.all

    var isEmpty: Bool { !showsPower && !showsTemperatures }
}

import Foundation
import Testing

/// The keys and the raw values are on people's phones already, so they are written out here
/// and not taken from the code.
///
/// `temperatureUnitSetting` is only read: setting it also writes to the App Group's defaults,
/// which are outside the test's directory.
@Suite("Preferences")
struct AppSettingsTests {
    private let directory: TemporaryDirectory
    private let defaults: UserDefaults

    init() throws {
        directory = try TemporaryDirectory()
        // A path for a name keeps the file in the temporary directory.
        defaults = try #require(UserDefaults(suiteName: directory.file("settings").path))
    }

    @Test("A first launch has the defaults")
    func startsWithDefaults() {
        let settings = AppSettings(defaults: defaults)
        #expect(settings.keepsScreenAwake)
        #expect(!settings.keepsRunningInBackground)
        #expect(settings.showsLiveActivity)
        #expect(settings.liveActivityMetric == .chargingPower)
        #expect(settings.temperatureUnitSetting == .automatic)
        #expect(settings.batteryWattHours == PackEnergy.defaultWattHours)
        #expect(settings.floatingMeter == FloatingMeterOptions(showsPower: true, showsTemperatures: true, layout: .together, temperatures: .all))
    }

    @Test("What earlier versions stored is read")
    func readsStoredValues() {
        defaults.set(false, forKey: "keepScreenAwakeWhileCharging")
        defaults.set(true, forKey: "keepRunningInBackgroundWhileCharging")
        defaults.set(false, forKey: "showsLiveActivityWhileCharging")
        defaults.set("socTemperature", forKey: "liveActivityMetric")
        defaults.set("fahrenheit", forKey: "temperatureUnit")
        defaults.set(21.75, forKey: "batteryWattHours")
        defaults.set(false, forKey: "floatingMeterShowPower")
        defaults.set(false, forKey: "floatingMeterShowTemperatures")
        defaults.set("separatePages", forKey: "floatingMeterLayout")
        defaults.set("hottest", forKey: "floatingMeterTemperatureSelection")
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.keepsScreenAwake)
        #expect(settings.keepsRunningInBackground)
        #expect(!settings.showsLiveActivity)
        #expect(settings.liveActivityMetric == .socTemperature)
        #expect(settings.temperatureUnitSetting == .fahrenheit && settings.temperatureUnit == .fahrenheit)
        #expect(settings.batteryWattHours == 21.75)
        #expect(settings.floatingMeter == FloatingMeterOptions(showsPower: false, showsTemperatures: false, layout: .separatePages, temperatures: .hottest))
        #expect(settings.floatingMeter.isEmpty)
    }

    @Test("A change is stored under the same key")
    func storesChanges() {
        let settings = AppSettings(defaults: defaults)
        settings.keepsScreenAwake = false
        settings.keepsRunningInBackground = true
        settings.showsLiveActivity = false
        settings.liveActivityMetric = .hottestTemperature
        settings.batteryWattHours = 19.7
        settings.floatingMeter = FloatingMeterOptions(showsPower: false, showsTemperatures: true, layout: .separatePages, temperatures: .soc)
        #expect(defaults.object(forKey: "keepScreenAwakeWhileCharging") as? Bool == false)
        #expect(defaults.object(forKey: "keepRunningInBackgroundWhileCharging") as? Bool == true)
        #expect(defaults.object(forKey: "showsLiveActivityWhileCharging") as? Bool == false)
        #expect(defaults.string(forKey: "liveActivityMetric") == "hottestTemperature")
        #expect(defaults.double(forKey: "batteryWattHours") == 19.7)
        #expect(defaults.object(forKey: "floatingMeterShowPower") as? Bool == false)
        #expect(defaults.object(forKey: "floatingMeterShowTemperatures") as? Bool == true)
        #expect(defaults.string(forKey: "floatingMeterLayout") == "separatePages")
        #expect(defaults.string(forKey: "floatingMeterTemperatureSelection") == "soc")
    }

    @Test("Changing one option of the floating meter stores them all", arguments: FloatingMeterOptions.Temperatures.allCases)
    func storesOneOption(temperatures: FloatingMeterOptions.Temperatures) {
        AppSettings(defaults: defaults).floatingMeter.temperatures = temperatures
        #expect(AppSettings(defaults: defaults).floatingMeter == FloatingMeterOptions(temperatures: temperatures))
    }

    @Test("A stored value this build does not know is the default")
    func ignoresUnknownValues() {
        defaults.set("humidity", forKey: "liveActivityMetric")
        defaults.set("kelvin", forKey: "temperatureUnit")
        defaults.set(-3.0, forKey: "batteryWattHours")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.liveActivityMetric == .chargingPower)
        #expect(settings.temperatureUnitSetting == .automatic)
        #expect(settings.batteryWattHours == PackEnergy.defaultWattHours)
    }

    @Test("Every choice keeps the raw value it is stored by")
    func keepsRawValues() {
        #expect(LiveActivityMetric.allCases.map(\.rawValue) == ["chargingPower", "socTemperature", "batteryTemperature", "hottestTemperature"])
        #expect(TemperatureUnitSetting.allCases.map(\.rawValue) == ["automatic", "celsius", "fahrenheit"])
        #expect(TemperatureUnitSetting.storageKey == "temperatureUnit")
        #expect(FloatingMeterOptions.Layout.allCases.map(\.rawValue) == ["together", "separatePages"])
        #expect(FloatingMeterOptions.Temperatures.allCases.map(\.rawValue) == ["all", "soc", "battery", "charger", "hottest"])
    }
}

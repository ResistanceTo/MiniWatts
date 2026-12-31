import Foundation

/// The `IOPMPowerSource` registry entry, read as a battery gauge.
///
/// On a phone the sandbox leaves two keys of it, and everything here is nil unless a
/// paired reading supplied the rest. In the simulator it is the Mac's battery.
nonisolated struct BatteryGauge: Sendable {
    let volts: Double?
    /// Positive while charging, negative while discharging.
    let amps: Double?
    let celsius: Double?
    let cycleCount: Int?
    let designMilliampHours: Int?
    /// Charge left in the cell, at the gauge's own 1 mAh resolution.
    let remainingMilliampHours: Int?
    /// Full-charge capacity the gauge currently believes in.
    let fullMilliampHours: Int?
    /// The full capacity to judge the battery's health by.
    private let healthMilliampHours: Int?

    init(_ registry: RawProperties) {
        // The gas gauge's own dictionary. On iOS through diagnostics_relay several keys
        // that the Mac keeps at the top level (`DesignCapacity`, `AppleRawMaxCapacity`)
        // live only in here.
        let data = registry.properties("BatteryData") ?? RawProperties()
        volts = registry.thousandths("Voltage")
        amps = registry.thousandths("InstantAmperage")
        // Hundredths of a degree on every model checked — but a model that scales it
        // differently would put a nonsense number on the Power tab, so it goes through
        // the same plausibility check as the HID sensors.
        celsius = registry.int("Temperature")
            .map { Double($0) / 100 }
            .flatMap { SensorReading.plausibleCelsius.contains($0) ? $0 : nil }
        cycleCount = registry.int("CycleCount") ?? data.int("CycleCount")
        designMilliampHours = registry.int("DesignCapacity") ?? data.int("DesignCapacity")
        remainingMilliampHours = data.int("AppleRawCurrentCapacity") ?? data.int("TrueRemainingCapacity")
            ?? registry.int("AppleRawCurrentCapacity")
        fullMilliampHours = data.int("AppleRawMaxCapacity") ?? registry.int("AppleRawMaxCapacity")
        healthMilliampHours = fullMilliampHours
            ?? registry.int("NominalChargeCapacity") ?? data.int("NominalChargeCapacity")
    }

    var healthPercent: Double? {
        guard let healthMilliampHours, let designMilliampHours, designMilliampHours > 0 else { return nil }
        return Double(healthMilliampHours) / Double(designMilliampHours) * 100
    }

    /// The mAh left as a share of the full charge, in percent. For measuring how fast
    /// the charge moves, and never shown as the level: iOS shows `CurrentCapacity`, which
    /// is on a scale of its own. A Mac read 3929 of 5022 mAh, 78.2 %, at a level of 80 %.
    var chargePercent: Double? {
        guard let remainingMilliampHours, let fullMilliampHours, fullMilliampHours > 0 else { return nil }
        return min(max(Double(remainingMilliampHours) / Double(fullMilliampHours) * 100, 0), 100)
    }
}

import Foundation

/// The one way a process reads its sensors: IOKit, powerd and HID, assembled into a
/// `PowerSnapshot`. The app's `SensorProbe` and the widget's `ReadingProbe` each own one.
///
/// Not thread safe, and there must be a single one per process: iOS gives a process one
/// working HID client, and a second reads NaN for every service.
nonisolated final class SnapshotReader {
    private let battery = IOKitBattery()
    private let sensors = HIDSensors()

    var isBatteryAvailable: Bool { battery != nil }
    var isHIDAvailable: Bool { sensors != nil }
    var serviceCount: Int { sensors?.serviceCount ?? 0 }

    /// The registry keys the sandbox let through on the last whole-entry read, when it
    /// filtered that read. See `localRegistry()`.
    private var answeredKeys: [String]?

    /// Looks for sensor services again. A charger's only exist while it is plugged in.
    func rescan() {
        sensors?.rescan()
        answeredKeys = nil
    }

    func inventory() -> [HIDSensors.ServiceInfo] { sensors?.fullInventory() ?? [] }

    /// Reads everything once. `lastPlugChange` is when the caller last saw a charger come
    /// or go, which a paired reading may predate.
    func read(paired: PairedReading? = nil, lastPlugChange: Date? = nil) -> (snapshot: PowerSnapshot, sources: [RawProperties]) {
        let registry: RawProperties
        if let paired {
            let live = battery?.readRegistry(keys: PairedReading.liveLocalKeys) ?? RawProperties()
            registry = paired.merged(under: live, lastPlugChange: lastPlugChange)
        } else {
            registry = localRegistry()
        }
        let sources = battery?.readPowerSources() ?? []
        let snapshot = PowerSnapshot(date: .now,
                                     registry: registry,
                                     powerSource: sources.first { $0.string("Type") == "InternalBattery" } ?? sources.first,
                                     adapterDetails: battery?.readAdapterDetails(),
                                     sensors: sensors?.read() ?? [],
                                     chargeStatus: battery?.readChargeStatus(),
                                     pairedReadAt: paired?.readAt)
        return (snapshot, sources)
    }

    /// The registry entry as this process can see it.
    ///
    /// On a phone the sandbox denies all but two keys, one kernel log line per denied key,
    /// about twenty a tick. So once a whole read has come back filtered, the keys that
    /// answered are read by name until the next `rescan()`. A new iOS that lets more
    /// through is noticed there, and in the simulator, where nothing is filtered, every
    /// read is a whole one.
    private func localRegistry() -> RawProperties {
        guard let battery else { return RawProperties() }
        if let answeredKeys { return battery.readRegistry(keys: answeredKeys) }
        let whole = battery.readRegistry()
        if (1...Self.filteredKeyCount).contains(whole.count) { answeredKeys = whole.sortedKeys }
        return whole
    }

    /// A whole entry has some eighty keys on a Mac and forty-eight on a phone.
    private static let filteredKeyCount = 10
}

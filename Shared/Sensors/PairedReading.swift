import Foundation

/// One `IOPMPowerSource` entry read through the user's pairing file: all of it, where the
/// sandbox leaves two keys. `RemoteBattery` makes these; the widget never has one.
nonisolated struct PairedReading: Sendable {
    let registry: RawProperties
    /// When this process received it. The device's own sampling time is the
    /// registry's `UpdateTime`, which runs 15–20 s behind on a charger.
    let readAt: Date
    /// How long the read took, connect included when there was one.
    let duration: TimeInterval

    /// A reading older than this is not merged into a snapshot.
    static let freshness: TimeInterval = 60

    func isFresh(at date: Date) -> Bool { date.timeIntervalSince(readAt) <= Self.freshness }

    /// The keys a sandboxed read of `IOPMPowerSource` still returns on iOS, and so the
    /// only ones read locally while a paired reading supplies the rest.
    static let liveLocalKeys = ["BatteryInstalled", "ExternalConnected"]

    /// Keys that describe the moment rather than the battery. When this reading predates a
    /// plug or an unplug these are dropped from it rather than shown stale.
    private static let momentaryKeys: Set<String> = [
        "IsCharging", "FullyCharged", "ExternalConnected", "ExternalChargeCapable",
        "InstantAmperage", "Amperage", "Voltage", "AppleRawBatteryVoltage",
        "TimeRemaining", "AvgTimeToEmpty", "AdapterDetails", "AppleRawAdapterDetails",
        "AppleRawExternalConnected", "ChargerData", "PowerTelemetryData", "PowerDistribution",
    ]

    /// When the gauge last updated what is in this reading.
    private var sampledAt: Date {
        registry.int("UpdateTime").map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? readAt
    }

    /// This registry under the sandbox's own keys. Those two are live and this can be
    /// 20 s old, so the local value wins wherever both have one.
    ///
    /// The two disagreeing about the charger is one sign that this reading predates a plug
    /// event. It is not the only case: one charger swapped for another between two reads
    /// leaves both saying "connected", with the first one's name and voltage in here.
    func merged(under local: RawProperties, lastPlugChange: Date?) -> RawProperties {
        var merged = registry.values
        let here = local.bool("ExternalConnected"), there = registry.bool("ExternalConnected")
        let disagrees = here != nil && there != nil && here != there
        if disagrees || lastPlugChange.map({ sampledAt < $0 }) == true {
            for key in Self.momentaryKeys { merged.removeValue(forKey: key) }
        }
        return RawProperties(merged.merging(local.values) { _, live in live })
    }
}

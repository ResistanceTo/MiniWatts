import Foundation
import Testing

@Suite("Paired readings")
struct PairedReadingTests {
    private static let sampled = 1_798_459_845

    private func reading(connected: Bool = true, updated: Int? = sampled, readAt: Date = Tick.start) -> PairedReading {
        var registry: [String: Any] = [
            "ExternalConnected": connected, "IsCharging": connected, "CycleCount": 212, "Voltage": 4105,
            "InstantAmperage": 1200, "AdapterDetails": ["Name": "20W USB-C Power Adapter"],
            "PowerTelemetryData": ["SystemPowerIn": 14882],
        ]
        registry["UpdateTime"] = updated
        return PairedReading(registry: RawProperties(registry), readAt: readAt, duration: 0.2)
    }

    private func local(connected: Bool) -> RawProperties {
        RawProperties(["BatteryInstalled": true, "ExternalConnected": connected])
    }

    @Test("A reading that agrees is taken whole, under the live keys")
    func mergesAgreeingReading() {
        let merged = reading().merged(under: local(connected: true), lastPlugChange: nil)
        #expect(merged.int("CycleCount") == 212)
        #expect(merged.int("Voltage") == 4105)
        #expect(merged.properties("AdapterDetails")?.string("Name") == "20W USB-C Power Adapter")
        #expect(merged.bool("BatteryInstalled") == true)
    }

    @Test("A reading that disagrees about the charger loses what describes the moment", arguments: [true, false])
    func dropsMomentaryKeysOnDisagreement(connected: Bool) {
        let merged = reading(connected: !connected).merged(under: local(connected: connected), lastPlugChange: nil)
        #expect(merged.bool("ExternalConnected") == connected)
        #expect(merged.int("CycleCount") == 212)
        #expect(merged.sortedKeys == ["BatteryInstalled", "CycleCount", "ExternalConnected", "UpdateTime"])
    }

    @Test("One charger swapped for another leaves both sides saying connected, and the old one's figures still go")
    func dropsMomentaryKeysAfterPlugChange() {
        let change = Date(timeIntervalSince1970: TimeInterval(Self.sampled + 1))
        let merged = reading().merged(under: local(connected: true), lastPlugChange: change)
        #expect(merged.properties("AdapterDetails") == nil)
        #expect(merged.int("InstantAmperage") == nil)
        #expect(merged.int("CycleCount") == 212)
    }

    @Test("It goes by when the gauge sampled, not by when the reading arrived")
    func usesUpdateTime() {
        let change = Date(timeIntervalSince1970: TimeInterval(Self.sampled + 10))
        let late = reading(readAt: change.addingTimeInterval(5)).merged(under: local(connected: true), lastPlugChange: change)
        #expect(late.int("Voltage") == nil)
        let without = reading(updated: nil, readAt: change.addingTimeInterval(5))
            .merged(under: local(connected: true), lastPlugChange: change)
        #expect(without.int("Voltage") == 4105)
    }

    @Test("A plug change before the sample costs nothing")
    func keepsReadingsAfterPlugChange() {
        let change = Date(timeIntervalSince1970: TimeInterval(Self.sampled))
        #expect(reading().merged(under: local(connected: true), lastPlugChange: change).int("Voltage") == 4105)
    }

    @Test("With no local answer there is nothing to disagree with")
    func mergesUnderNothing() {
        let merged = reading().merged(under: RawProperties(), lastPlugChange: nil)
        #expect(merged.bool("ExternalConnected") == true)
        #expect(merged.int("Voltage") == 4105)
    }

    @Test("A reading is merged for a minute")
    func goesStale() {
        #expect(reading().isFresh(at: Tick.start.addingTimeInterval(60)))
        #expect(!reading().isFresh(at: Tick.start.addingTimeInterval(61)))
    }
}

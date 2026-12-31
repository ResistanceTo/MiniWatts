import Foundation
import Testing

@Suite("The reading a glance shows")
struct ChargeReadingTests {
    private struct Shown: Equatable {
        var watts: Double?
        var source: ChargeReading.Source?
    }

    private func shown(_ tick: Tick) -> Shown {
        let reading = ChargeReading(tick.snapshot)
        return Shown(watts: reading.watts, source: reading.source)
    }

    @Test("Watts come with where they were measured")
    func namesItsSource() {
        #expect(shown(Tick(input: .init(9, 2), cell: .init(4, 3))) == Shown(watts: 18, source: .charger))
        #expect(shown(Tick(cell: .init(4, 3), coilVolts: 12)) == Shown(watts: 12, source: .intoBattery))
        #expect(shown(Tick(connected: false, registry: ["Voltage": 4000, "InstantAmperage": -500]))
            == Shown(watts: 2, source: .fromBattery))
    }

    @Test("What was not measured has neither watts nor a source")
    func leavesGaps() {
        #expect(shown(Tick()) == Shown())
        // A rail at rest on battery measures no discharge.
        #expect(shown(Tick(connected: false, cell: .init(4, 0))) == Shown())
    }

    @Test("A phone drawing on its battery while plugged in puts nothing into it")
    func neverShowsNegativeCharge() {
        #expect(shown(Tick(cell: .init(4, -0.5))) == Shown(watts: 0, source: .intoBattery))
    }

    @Test("The status names what is certain, the hold before the rest", arguments: [
        (true, true, true, true, "Charging on hold"), (true, true, false, true, "Full"),
        (true, true, false, false, "Charging"), (true, false, false, false, "Plugged in, not charging"),
        (false, false, false, false, "On battery"),
    ] as [(Bool, Bool, Bool, Bool, String)])
    func wordsStatus(connected: Bool, charging: Bool, held: Bool, full: Bool, title: String) {
        let reading = ChargeReading(date: Tick.start, percent: 80, externalConnected: connected, isCharging: charging,
                                    isOnHold: held, isFull: full, watts: nil, source: nil)
        #expect(reading.statusTitle.key == title)
    }

    @Test("Full counts only while a charger is there")
    func needsChargerForFull() {
        #expect(ChargeReading(Tick(charging: false, percent: 100).snapshot).isFull)
        #expect(!ChargeReading(Tick(connected: false, percent: 100, registry: ["FullyCharged": true]).snapshot).isFull)
    }

    @Test("A missing level is a dash, and its battery is not drawn empty")
    func handlesMissingLevel() {
        let reading = ChargeReading(Tick(connected: false, percent: nil).snapshot)
        #expect(reading.percentText == "—")
        #expect(reading.symbolName == "battery.100percent")
        #expect(ChargeReading(Tick(connected: false, percent: 5).snapshot).symbolName == "battery.0percent")
        #expect(ChargeReading(Tick(connected: false, percent: 50).snapshot).symbolName == "battery.50percent")
    }

    @Test("An activity started by a build that did not know the unit still decodes")
    func decodesOldActivityState() throws {
        let state = try JSONDecoder().decode(ChargeActivityContentState.self, from: Data("""
        {"reading":{"date":800000000,"percent":64,"externalConnected":true,"isCharging":true,"isOnHold":false,"isFull":false,
          "isWireless":false,"watts":18.2,"source":"charger"},"socTemperature":41.5,"selectedMetric":"chargingPower"}
        """.utf8))
        #expect(state.temperatureUnit == nil)
        #expect(state.reading.source == .charger)
        #expect(state.celsius(.socTemperature) == 41.5)
        #expect(state.celsius(.batteryTemperature) == nil)
        #expect(state.celsius(.chargingPower) == nil)
    }

    @Test("The widget shows energy that was never measured as nothing, not as zero")
    func reducesSessionForWidget() {
        var session = ChargeSession(start: Tick.start, percent: 40, isWireless: true)
        session.endPercent = 60
        #expect(WidgetSnapshot.Session(session)
            == .init(startPercent: 40, endPercent: 60, storedWattHours: nil, efficiencyPercent: nil))
        session.totals.batteryWattHours = 3
        session.totals.batteryMeasuredSeconds = 600
        #expect(WidgetSnapshot.Session(session).storedWattHours == 3)
    }
}

@Suite("Device model")
struct DeviceModelTests {
    @Test("The body a heat map is drawn on follows the model", arguments: [
        ("iPhone18,4", .phone), ("iPhone19,4", .duo), ("iPhone19,7", .phone), ("iPad13,4", .tablet), ("unknown", .phone),
    ] as [(String, DeviceForm)])
    func picksForm(identifier: String, form: DeviceForm) {
        #expect(DeviceForm(identifier: identifier) == form)
    }
}

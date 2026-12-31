import Foundation
import Testing

@Suite("Snapshot: power")
struct PowerSnapshotPowerTests {
    @Test("An input smaller than what reaches the cell is no reading of the input")
    func refusesShortInput() {
        // An iPad Pro M1: 6.41 W from the charger beside 16.6 W into the cell.
        let snapshot = Tick(input: .init(8.9, 0.72), cell: .init(4.2, 3.95), adapter: Charger.usbC20W).snapshot
        #expect(snapshot.inputWatts == nil)
        #expect(near(snapshot.partialInputWatts, 6.408))
        #expect(near(snapshot.batteryWatts, 16.59))
        // And nothing is worked out from it.
        #expect(snapshot.chargePathEfficiency == nil)
        #expect(snapshot.unaccountedPowerWatts == nil)
        #expect(snapshot.adapterUtilisation == nil)
        #expect(snapshot.inputPathMilliohms == nil)
        #expect(snapshot.inputCurrentUtilisation == nil)
    }

    @Test("Two sensors read a moment apart may disagree a little", arguments: [
        // 18 Pro Max after 1.5.1 (#16): both halves short, so nothing to notice.
        (21.6, 19.3),
        // 1.15 times, and 1.4 W: each margin alone is enough.
        (20, 23), (2, 3.4),
    ] as [(Double, Double)])
    func toleratesLoadSteps(input: Double, cell: Double) {
        let snapshot = Tick(input: .init(10, input / 10), cell: .init(4, cell / 4)).snapshot
        #expect(near(snapshot.inputWatts, input))
        #expect(snapshot.partialInputWatts == nil)
    }

    @Test("Power that goes nowhere measured is neither lost nor heat, only the difference")
    func splitsInput() {
        let snapshot = Tick(input: .init(9, 2), cell: .init(4, 3), adapter: Charger.usbC20W).snapshot
        #expect(near(snapshot.chargePathEfficiency, 12 / 18 * 100))
        #expect(snapshot.unaccountedPowerWatts == 6)
        #expect(near(snapshot.adapterUtilisation, 0.9))
    }

    @Test("On battery the registry answers where the rail reads exactly zero")
    func readsDischargeFromRegistry() {
        let snapshot = Tick(connected: false, cell: .init(3.8, 0), registry: ["Voltage": 3900, "InstantAmperage": -500]).snapshot
        #expect(snapshot.batteryAmps == -0.5)
        #expect(snapshot.batteryVolts == 3.8)
        // The voltage that goes with that current comes from the same source.
        #expect(near(snapshot.batteryWatts, -1.95))
    }

    @Test("On a charger the rail answers, zero included, because the registry trails it")
    func prefersRailOnCharger() {
        let registry: [String: Any] = ["Voltage": 3900, "InstantAmperage": 1200]
        #expect(Tick(cell: .init(4.2, 2), registry: registry).snapshot.batteryAmps == 2)
        #expect(Tick(charging: false, cell: .init(4.2, 0), registry: registry).snapshot.batteryAmps == 0)
    }

    @Test("Without a rail the registry answers, and without either there is nothing")
    func fallsBackToRegistry() {
        let snapshot = Tick(registry: ["Voltage": 4000, "InstantAmperage": 1500]).snapshot
        #expect(snapshot.batteryWatts == 6)
        #expect(Tick().snapshot.batteryWatts == nil)
        #expect(Tick().snapshot.batteryAmps == nil)
        // With no registry the zero stands: it is all there is.
        #expect(Tick(connected: false, cell: .init(3.8, 0)).snapshot.batteryAmps == 0)
    }

    @Test("Copies of a key count once")
    func mergesCopies() {
        let copies = [4.502, 4.626].enumerated().map {
            SensorReading(name: "Charger IQ0B", kind: .current, value: $1, key: "IQ0B", index: $0)
        }
        let snapshot = PowerSnapshot(registry: RawProperties(["ExternalConnected": true]), sensors: copies)
        #expect(near(snapshot.batteryAmps, 4.564))
        #expect(snapshot.mergedCopyCount == 1)
        #expect(snapshot.sensors.count == 2)
    }
}

@Suite("Snapshot: charge state")
struct PowerSnapshotStateTests {
    @Test("Held means idle on a charger, part full, with no current into the cell", arguments: [
        (80, 0, .held), (50, 0.29, .held), (99, -0.29, .held),
        (80, 0.3, .notHeld), (49, 0, .notHeld), (100, 0, .notHeld), (nil, 0, .notHeld),
        // No current sensor is evidence missing, not evidence of a hold.
        (80, nil, .unknown), (30, nil, .notHeld),
    ] as [(Int?, Double?, ChargeHoldState)])
    func readsHoldEvidence(percent: Int?, amps: Double?, state: ChargeHoldState) {
        let snapshot = Tick(charging: false, percent: percent, cell: .init(4.1, amps)).snapshot
        #expect(snapshot.holdState == state)
        #expect(snapshot.isHoldInferred == (state == .held))
    }

    @Test("Nothing is held while charging or on battery")
    func needsIdleCharger() {
        #expect(Tick(charging: true, percent: 80, cell: .init(4.1, 0)).snapshot.holdState == .notHeld)
        #expect(Tick(connected: false, percent: 80, cell: .init(4.1, 0)).snapshot.holdState == .notHeld)
    }

    @Test("powerd's own status settles it where it can be read", arguments: [
        ("Charging On Hold", .held), (" on hold ", .held), ("Charging", .notHeld),
    ] as [(String, ChargeHoldState)])
    func trustsStatus(status: String, state: ChargeHoldState) {
        let snapshot = Tick(charging: false, percent: 80, chargeStatus: status).snapshot
        #expect(snapshot.holdState == state)
        #expect(!snapshot.isHoldInferred)
    }

    @Test("Full is the system's word, or 100 % and no longer charging")
    func recognisesFull() {
        #expect(Tick(charging: false, percent: 100).snapshot.fullyCharged)
        #expect(!Tick(charging: true, percent: 100).snapshot.fullyCharged)
        #expect(!Tick(connected: false, percent: 100).snapshot.fullyCharged)
        #expect(Tick(charging: false, percent: 99, registry: ["FullyCharged": true]).snapshot.fullyCharged)
        #expect(!Tick(charging: false, percent: 100, registry: ["FullyCharged": false]).snapshot.fullyCharged)
    }

    @Test("Without a registry powerd says whether there is a charger")
    func readsConnectionFromPowerd() {
        func connected(_ source: [String: Any]?) -> Bool { PowerSnapshot(powerSource: source.map(RawProperties.init)).externalConnected }
        #expect(connected(["Power Source State": "AC Power"]))
        #expect(!connected(["Power Source State": "Battery Power", "Raw External Connected": true]))
        #expect(connected(["Raw External Connected": true]))
        #expect(!connected(nil))
    }

    @Test("A time that means unknown is no time")
    func readsTimeRemaining() {
        #expect(Tick(registry: ["TimeRemaining": 46]).snapshot.timeRemainingMinutes == 46)
        #expect(Tick(registry: ["TimeRemaining": 65535]).snapshot.timeRemainingMinutes == nil)
        func minutes(_ key: String, _ value: Int, charging: Bool) -> Int? {
            PowerSnapshot(powerSource: RawProperties(["Is Charging": charging, key: value])).timeRemainingMinutes
        }
        // −1 while charging and 0 on battery, in every iOS 27 dump.
        #expect(minutes("Time to Full Charge", -1, charging: true) == nil)
        #expect(minutes("Time to Empty", 0, charging: false) == nil)
        #expect(minutes("Time to Full Charge", 30, charging: true) == 30)
    }

    @Test("The registry's own time counts only for a paired reading")
    func datesRegistry() {
        let registry: [String: Any] = ["UpdateTime": 1_798_459_830]
        #expect(Tick(registry: registry, isPaired: true).snapshot.registryUpdatedAt == Tick.start.addingTimeInterval(-15))
        #expect(Tick(registry: registry).snapshot.registryUpdatedAt == nil)
        #expect(Tick(isPaired: true).snapshot.registryUpdatedAt == nil)
    }
}

@Suite("Snapshot: sources")
struct PowerSnapshotSourceTests {
    @Test("The battery's temperature is the sensors' median, and the gauge's only without them")
    func prefersLiveTemperature() {
        let registry: [String: Any] = ["Temperature": 2989]
        #expect(Tick(celsius: [("gas gauge battery", 31)], registry: registry).snapshot.batteryTemperature == 31)
        #expect(Tick(registry: registry).snapshot.batteryTemperature == 29.89)
        #expect(Tick().snapshot.batteryTemperature == nil)
    }

    @Test("With a paired reading powerd's description of the charger goes first, since it is live")
    func prefersLiveAdapterWhenPaired() {
        let registry: [String: Any] = ["AdapterDetails": Charger.usbC35W]
        let paired = Tick(adapter: Charger.usbC20W, registry: registry, isPaired: true).snapshot
        #expect(paired.adapter.name == "20W USB-C Power Adapter")
        #expect(Tick(registry: registry, isPaired: true).snapshot.adapter.name == "35W Dual USB-C Power Adapter")
        // In the simulator the registry is as live, and complete.
        #expect(Tick(adapter: Charger.usbC20W, registry: registry).snapshot.adapter.name == "35W Dual USB-C Power Adapter")
    }

    @Test("Wireless is the coil's word or the adapter's")
    func recognisesWireless() {
        #expect(Tick(coilVolts: 12).snapshot.isWireless)
        #expect(Tick(adapter: Charger.pad).snapshot.isWireless)
        #expect(!Tick(adapter: Charger.pad).snapshot.isWirelessInput)
        #expect(!Tick(input: .init(9, 1), coilVolts: 12).snapshot.isWireless)
    }
}

@Suite("Snapshot: input path")
struct PowerSnapshotInputPathTests {
    /// An iPhone 17 through a non-original cable into a Mac's port.
    private let sagging = Tick(percent: 65, input: .init(4.23, 0.95), cell: .init(4, 0.6), adapter: Charger.fiveVolts).snapshot

    @Test("A port 15 % down at a third of the current is a collapse")
    func recognisesSag() {
        #expect(near(sagging.inputVoltageDropVolts, 0.77))
        #expect(near(sagging.inputPathMilliohms, 810.526, within: 0.001))
        #expect(near(sagging.inputCurrentUtilisation, 0.95 / 3))
        #expect(sagging.isInputSagging)
    }

    @Test("Either half alone is ordinary", arguments: [
        // 15 % down, but at most of the current on offer.
        (4.23, 2.4),
        // Hardly any current, and a voltage within the 5 % PD allows.
        (4.8, 0.95),
    ])
    func needsBothHalves(volts: Double, amps: Double) {
        #expect(!Tick(input: .init(volts, amps), adapter: Charger.fiveVolts).snapshot.isInputSagging)
    }

    @Test("Below 0.15 A there is no drop worth dividing")
    func refusesSmallCurrents() {
        #expect(Tick(input: .init(4.9, 0.14), adapter: Charger.fiveVolts).snapshot.inputPathMilliohms == nil)
        #expect(near(Tick(input: .init(4.9, 0.2), adapter: Charger.fiveVolts).snapshot.inputPathMilliohms, 500))
    }

    @Test("Over the coil there is no cable")
    func refusesWireless() {
        let snapshot = Tick(coilVolts: 12, adapter: Charger.pad).snapshot
        #expect(snapshot.inputVoltageDropVolts == nil)
        #expect(snapshot.inputCurrentUtilisation == nil)
    }

    @Test("The iPhone 18 Pro caution goes by the size of the profile in force")
    func cautionsOnIPhone18Pro() {
        func tick(watts: (Int, Int), connected: Bool = true) -> PowerSnapshot {
            Tick(connected: connected, input: .init(14.55, 1.513), adapter: ["Voltage": watts.0, "Current": watts.1],
                 readsHalfAtHighPower: true).snapshot
        }
        #expect(tick(watts: (15000, 3000)).mayReadHalfInput)
        #expect(!tick(watts: (15000, 2000)).mayReadHalfInput)
        #expect(!tick(watts: (15000, 3000), connected: false).mayReadHalfInput)
        // A halved current would be blamed on the cable.
        #expect(tick(watts: (15000, 3000)).inputPathMilliohms == nil)
        #expect(tick(watts: (15000, 2000)).inputPathMilliohms != nil)
        #expect(InputShortfall(tick(watts: (15000, 3000)), check: nil) == .possible)
        #expect(InputShortfall(tick(watts: (15000, 2000)), check: nil) == nil)
        // Nor over the coil, or on any other model.
        #expect(!Tick(coilVolts: 12, adapter: ["Voltage": 15000, "Current": 3000], readsHalfAtHighPower: true)
            .snapshot.mayReadHalfInput)
        #expect(!Tick(input: .init(14.55, 1.513), adapter: ["Voltage": 15000, "Current": 3000]).snapshot.mayReadHalfInput)
    }
}

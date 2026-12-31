import Foundation
import Testing

/// The menus are the ones people posted, by issue.
@Suite("USB-PD profiles")
struct PDProfileTests {
    private static let upTo15 = [(5000, 3000), (9000, 3000), (12000, 3000), (15000, 3000)]
    private static let unreported = (0xFFFF, 0xFFFF)

    private func snapshot(_ menu: [(Int, Int)], active: Int?, volts: Int, amps: Int, watts: Int,
                          description: String = "pd charger", port: (Double, Double)? = nil) -> PowerSnapshot {
        var adapter: [String: Any] = ["AdapterVoltage": volts, "Current": amps, "Watts": watts,
                                      "Description": description, "IsWireless": 0]
        adapter["UsbHvcHvcIndex"] = active
        // Listed backwards: the order that counts is `Index`, not the array's.
        adapter["UsbHvcMenu"] = menu.enumerated().reversed().map {
            ["Index": $0.offset, "MaxVoltage": $0.element.0, "MaxCurrent": $0.element.1]
        }
        return Tick(input: port.map { .init($0.0, $0.1) }, adapter: adapter).snapshot
    }

    @Test("iPhone 18 Pro on SPR AVS (PR #38): a second 20 V entry is an adjustable supply")
    func recognisesAVS() {
        let snapshot = snapshot(Self.upTo15 + [(20000, 3000), (20000, 3000)], active: 5, volts: 18000, amps: 3000, watts: 54,
                                port: (16.9, 0.9))
        #expect(snapshot.adapter.profiles.map { "\($0.index) \($0.kind) \($0.label(Formatting.posix))" }
            == ["0 fixed 5.0 V × 3.00 A", "1 fixed 9.0 V × 3.00 A", "2 fixed 12.0 V × 3.00 A",
                "3 fixed 15.0 V × 3.00 A", "4 fixed 20.0 V × 3.00 A", "5 sprAVS 9–20 V × 3.00 A"])
        #expect(snapshot.adapter.activeProfile?.kind == .sprAVS)
        #expect(snapshot.adapter.contract?.label(Formatting.posix) == "18.0 V × 3.00 A")
        #expect(snapshot.adapter.ratedWatts == 54)
        // The drop is measured from the voltage in force, not from the top of the range,
        // and 6 % down at a third of the current is not called a collapse.
        #expect(near(snapshot.inputVoltageDropVolts, 1.1))
        #expect(!snapshot.isInputSagging)
    }

    @Test("The same reading on a fixed 18 V contract is a collapse")
    func callsFixedContractSagging() {
        #expect(snapshot(Self.upTo15, active: nil, volts: 18000, amps: 3000, watts: 54, port: (16.9, 0.9)).isInputSagging)
    }

    @Test("iPhone 18 Pro Max on a 45 W charger (#16): two entries without a voltage are not profiles")
    func setsUnreportedAside() {
        let snapshot = snapshot(Self.upTo15 + [(20000, 3500), Self.unreported, Self.unreported], active: 3,
                                volts: 15000, amps: 3000, watts: 45)
        #expect(snapshot.adapter.profiles.map(\.kind) == Array(repeating: .fixed, count: 5))
        #expect(snapshot.adapter.unreportedProfileIndices == [5, 6])
        #expect(!snapshot.adapter.isOnUnreportedProfile)
        #expect(snapshot.adapter.usesPowerDelivery == true)
    }

    @Test("With one of those in use, which no dump has shown, the cable figures refuse")
    func refusesDropOnUnreported() {
        let snapshot = snapshot(Self.upTo15 + [(20000, 3500), Self.unreported, Self.unreported], active: 5,
                                volts: 11000, amps: 3000, watts: 45, port: (10.8, 1))
        #expect(snapshot.adapter.isOnUnreportedProfile)
        #expect(snapshot.adapter.activeProfile == nil)
        #expect(snapshot.inputVoltageDropVolts == nil)
        #expect(snapshot.inputPathMilliohms == nil)
    }

    @Test("iPhone 17 Pro (#12): nothing adjustable")
    func readsFixedMenu() {
        let snapshot = snapshot(Self.upTo15 + [(20000, 5000)], active: 3, volts: 15000, amps: 3000, watts: 45)
        #expect(snapshot.adapter.profiles.filter(\.isAdjustable).isEmpty)
    }

    @Test("iPad Pro M1 (#13): nothing adjustable")
    func readsShortFixedMenu() {
        let snapshot = snapshot([(5000, 3000), (9000, 3000), (15000, 2000), (20000, 1500)], active: 2,
                                volts: 15000, amps: 2000, watts: 30)
        #expect(snapshot.adapter.profiles.filter(\.isAdjustable).isEmpty)
        #expect(snapshot.adapter.contract?.label(Formatting.posix) == "15.0 V × 2.00 A")
    }

    @Test("iPhone 11 on a USB-A charger (#14): a menu, and still not PD")
    func tellsUSBAFromPD() {
        let snapshot = snapshot([(5000, 500)], active: 0, volts: 5000, amps: 1500, watts: 8, description: "usb charger")
        #expect(snapshot.adapter.usesPowerDelivery == false)
        #expect(snapshot.adapter.contract?.label(Formatting.posix) == "5.0 V × 1.50 A")
    }

    @Test("The adjustable supply of a 30 W charger stops at 15 V")
    func recognisesShortAVS() {
        let snapshot = snapshot([(5000, 3000), (9000, 3000), (15000, 2000), (15000, 2000)], active: 3,
                                volts: 12000, amps: 2000, watts: 24)
        #expect(snapshot.adapter.activeProfile?.label(Formatting.posix) == "9–15 V × 2.00 A")
    }

    @Test("Above 20 V the order starts over: fixed again after an adjustable entry")
    func restartsOrderAbove20V() {
        // From the standard alone. No iOS menu has shown an entry above 20 V.
        let snapshot = snapshot([(5000, 3000), (9000, 3000), (15000, 3000), (20000, 5000), Self.unreported, (20000, 5000),
                                 (28000, 5000), (28000, 5000)], active: 6, volts: 28000, amps: 5000, watts: 140)
        #expect(snapshot.adapter.profiles.map(\.kind) == [.fixed, .fixed, .fixed, .fixed, .sprAVS, .fixed, .eprAVS])
        #expect(snapshot.adapter.activeProfile?.kind == .fixed)
    }

    @Test("An index one tick ahead of the voltage does not make a fixed profile adjustable")
    func ignoresPresentVoltage() {
        let snapshot = snapshot(Self.upTo15 + [(20000, 3000)], active: 4, volts: 15000, amps: 3000, watts: 60)
        #expect(snapshot.adapter.activeProfile?.kind == .fixed)
    }

    @Test("Without the adapter's own fields the menu entry in use is the contract, and gives the rating")
    func fallsBackToMenu() {
        let adapter = PowerAdapter(RawProperties([
            "UsbHvcMenu": [["Index": 0, "MaxVoltage": 5000, "MaxCurrent": 3000], ["Index": 1, "MaxVoltage": 9000, "MaxCurrent": 2220]],
            "UsbHvcHvcIndex": 1,
        ]))
        #expect(adapter.contract == PDContract(voltageMillivolts: 9000, currentMilliamps: 2220))
        #expect(near(adapter.ratedWatts, 19.98))
    }

    @Test("Two chargers conflict only over something both of them say")
    func comparesIdentities() {
        let full = PowerAdapter(RawProperties(Charger.usbC20W)).identity
        let other = PowerAdapter(RawProperties(Charger.usbC35W)).identity
        let nameless = PowerAdapter(RawProperties()).identity
        #expect(full.conflicts(with: other))
        #expect(!full.conflicts(with: full))
        #expect(!full.conflicts(with: nameless) && !nameless.conflicts(with: full))
    }
}

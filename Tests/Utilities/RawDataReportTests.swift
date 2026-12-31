import Foundation
import Testing

/// The text people paste into issues. Every dump there is read against this layout.
@Suite("The copied dump")
struct RawDataReportTests {
    private func lines(_ tick: Tick = Tick(), devices: [ExternalBatteryDevice] = [], pairing: RemoteBattery.State = .init(),
                       check: LevelRateCheck? = nil, inventory: [HIDSensors.ServiceInfo] = [],
                       accessory: AccessoryProbe.Report? = nil) -> [String] {
        RawDataReport(version: "1.10.0 (500)", date: Tick.start, snapshot: tick.snapshot, devices: devices, diagnostics: ["IOKit: loaded"],
                      pairing: pairing, levelRateCheck: check, inventory: inventory, accessory: accessory)
            .text.components(separatedBy: "\n")
    }

    private func headings(_ lines: [String]) -> [String] { lines.filter { $0.hasPrefix("# ") } }

    @Test("It opens with the version, then the probes, then the pairing")
    func opensWithVersion() {
        let lines = lines()
        #expect(lines[0].hasPrefix("MiniWatts 1.10.0 (500) raw dump — "))
        #expect(lines[1] == "IOKit: loaded")
        #expect(lines[2] == "Battery pairing (none): Not configured")
    }

    @Test("Sections come in a fixed order, and one with nothing in it is left out")
    func ordersSections() {
        let accessory = "# Accessory manager — not run (press Probe the accessory registry, then copy again)"
        #expect(headings(lines(Tick(connected: false)))
            == ["# Sensors", accessory, "# IOPMPowerSource", "# powerd power source"])
        #expect(headings(lines(Tick(input: .init(9, 2), celsius: [("Charger TQ0j", 0)], adapter: Charger.usbC20W, chargeStatus: "Charging"),
                               inventory: [.init(name: "ALS", usagePage: 0xff08, usage: 2, index: 0)]))
            == ["# Sensors", "# Derived temperature filters", "# Derived power checks", "# HID inventory", accessory,
                "# IOPMPowerSource", "# powerd power source", "# Adapter details", "# Charge status"])
    }

    @Test("A sensor is listed by name with its place, its key and a point in every region")
    func listsSensors() {
        let lines = lines(Tick(input: .init(9, 2.5), celsius: [("PMU tcal", 51.8)]),
                          inventory: [.init(name: "ALS", usagePage: 0xff08, usage: 2, index: 0)])
        #expect(lines.contains("[1] Charger IQ0u (IQ0u) = 2.500 A"))
        #expect(lines.contains("[0] Charger VQ0u (VQ0u) = 9.000 V"))
        #expect(lines.contains("[2] PMU tcal = 51.8 °C"))
        #expect(lines.contains("ALS  0xff08 / 2"))
    }

    @Test("Why a figure is missing is said in numbers")
    func explainsPowerChecks() throws {
        let short = lines(Tick(input: .init(8.9, 0.72), cell: .init(4.2, 3.95), adapter: Charger.usbC20W))
        #expect(short.contains("contract = 9.0 V × 2.22 A, active UsbHvcMenu index = none"))
        #expect(short.contains("input sensors = 6.41 W, into cell = 16.59 W — input excluded from derived values: less than the cell receives"))

        let check = try #require(LevelRateCheck(levelWatts: 20, percentRise: 5, span: 300, cellWattHours: 10 * 300 / 3600,
                                                watched: 300, packWattHours: 21.75))
        #expect(lines(check: check).contains(
            "level check: +5% in 300 s = 20.00 W at 21.75 Wh, cell sensors 10.00 W, ratio 2.00 — sensorsShort"))

        let menu = [["Index": 0, "MaxVoltage": 5000, "MaxCurrent": 3000], ["Index": 1, "MaxVoltage": 0xFFFF, "MaxCurrent": 0xFFFF]]
        #expect(lines(Tick(adapter: ["UsbHvcMenu": menu, "UsbHvcHvcIndex": 1])).contains(
            "active UsbHvcMenu index 1 is a 65535 × 65535 entry (taken for PPS/AVS) — cable figures withheld"))
    }

    @Test("Nothing in it identifies the phone, the charger or an accessory")
    func hidesIdentifiers() {
        let device = ExternalBatteryDevice(id: "x", name: "Someone's AirPods", groupName: nil, category: .headphone, vendor: "Apple", percent: 80,
                                           isCharging: false, isInternal: false, isLowBattery: false, isApproximate: false, parts: 0, transport: .wireless,
                                           raw: ["name": ProbedValue("Someone's AirPods", for: "name", isPersonal: true),
                                                 "identifier": ProbedValue("AA:BB:CC", for: "identifier"),
                                                 "percentCharge": ProbedValue(80, for: "percentCharge")])
        let service = AccessoryProbe.ServiceReading(matchedClass: "IOAccessoryManager", index: 0, className: "IOAccessoryPort", name: "Port-USB-C",
                                                    bulk: ["Metadata": ProbedValue(["Serial Number": "SN12345"], for: "Metadata")], bulkError: nil,
                                                    keys: [.init(key: "IOAccessoryDigitalID", value: ProbedValue("DIG99", for: "IOAccessoryDigitalID")),
                                                           .init(key: "IOAccessoryPowerMode", value: nil)])
        let accessory = AccessoryProbe.Report(library: "loaded", symbols: ["B": false, "A": true],
                                              classes: [.init(className: "IOAccessoryManager", matchError: nil, services: [service])])
        let lines = lines(Tick(adapter: Charger.usbC20W, registry: ["Serial": "F5D000000000", "AdapterDetails": Charger.usbC20W]),
                          devices: [device], accessory: accessory)
        let text = lines.joined(separator: "\n")
        for secret in ["C4H000000001", "F5D000000000", "Someone", "AA:BB:CC", "SN12345", "DIG99"] {
            #expect(!text.contains(secret), "\(secret)")
        }
        // The keys are still there to be asked about.
        #expect(lines.contains("Serial = <hidden>"))
        #expect(lines.contains("SerialString = <hidden>"))
        #expect(lines.contains("key IOAccessoryDigitalID = <hidden>"))
        #expect(lines.contains("# BatteryCenter: device 1"))
        #expect(lines.contains("percentCharge = 80"))
    }

    @Test("A probe that ran reports its misses too")
    func listsMisses() {
        let service = AccessoryProbe.ServiceReading(matchedClass: "IOAccessoryPort", index: 0, className: "IOAccessoryPortUSB", name: "usb", bulk: [:],
                                                    bulkError: "kIOReturnError (0xe00002bc)", keys: [.init(key: "IOAccessoryPowerMode", value: nil)])
        let accessory = AccessoryProbe.Report(library: "loaded", symbols: ["B": false, "A": true], classes: [
            .init(className: "IOAccessoryPort", matchError: nil, services: [service]),
            .init(className: "IOPortFeaturePowerSource", matchError: nil, services: []),
        ])
        let lines = lines(accessory: accessory)
        #expect(lines.contains("# Accessory manager — 1 services, 0 keys readable."))
        #expect(lines.contains("dlsym A = present") && lines.contains("dlsym B = missing"))
        #expect(lines.contains("### [0] IOAccessoryPortUSB · usb"))
        #expect(lines.contains("bulk fetch = kIOReturnError (0xe00002bc)"))
        #expect(lines.contains("key IOAccessoryPowerMode = —"))
        #expect(lines.contains("## IOPortFeaturePowerSource — no service"))
    }

    @Test("A host typed in Settings is hidden wherever the failure names it", arguments: [
        ("My.Home.example:49152", "my.home.example:49152 — TCP connect my.home.example:49152 refused"),
        ("[fd00::1]:49152", "[fd00::1]:49152 — no listener through fd00::1, [fd00::1]"),
    ])
    func hidesCustomEndpoint(endpoint: String, reason: String) throws {
        let custom = try #require(RemoteEndpoint(parsing: endpoint))
        let state = RemoteBattery.State(status: .failed(reason), pairingKind: .remote, customEndpoint: custom)
        let line = try #require(lines(pairing: state).first { $0.hasPrefix("Battery pairing") })
        #expect(line.hasPrefix("Battery pairing (Remote Pairing): Failed: <custom endpoint>:49152 — "))
        #expect(!line.localizedCaseInsensitiveContains(custom.host))
    }

    @Test("The two loopback hosts everyone has are not hidden")
    func showsAutomaticHosts() {
        let state = RemoteBattery.State(status: .failed("10.7.0.1:49152 — timed out"), pairingKind: .remote)
        #expect(lines(pairing: state).contains("Battery pairing (Remote Pairing): Failed: 10.7.0.1:49152 — timed out"))
    }
}

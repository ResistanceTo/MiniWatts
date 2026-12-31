import Foundation
import Testing

@Suite("What a dump hides")
struct RawDataPrivacyTests {
    private let charger: [String: Any] = ["SerialString": "C4H000000000", "Watts": 20]

    @Test("The battery's serial and the manufacturer's blob are hidden, and a plain value is not")
    func hidesTopLevel() {
        #expect(RawDataPrivacy.text("F5D000000000", for: "Serial") == "<hidden>")
        #expect(RawDataPrivacy.text(Data([1, 2, 3]) as NSData, for: "ManufacturerData") == "<hidden>")
        #expect(RawDataPrivacy.text(80, for: "CurrentCapacity") == "80")
    }

    @Test("A serial is hidden at any depth; its key and its neighbours stay")
    func hidesNested() {
        for text in [RawDataPrivacy.text(charger, for: "AdapterDetails"),
                     RawDataPrivacy.text([charger] as NSArray, for: "AppleRawAdapterDetails"),
                     RawDataPrivacy.text(["Inner": charger] as NSDictionary, for: "Outer")] {
            #expect(!text.contains("C4H000000000"))
            #expect(text.contains("SerialString"))
            #expect(text.contains("<hidden>"))
            #expect(text.contains("20"))
        }
    }

    @Test("Keys that identify a device or an accessory", arguments: [
        "Serial", "BatterySerialNumber", "SerialString", "IOAccessoryAccessorySerialNumber", "ManufacturerData", "IOAccessoryDigitalID",
        "MacAddress", "Mac Address", "identifier", "accessoryIdentifier", "matchIdentifier", "UID", "DeviceUDID", "AccessoryUUID", "PPID",
    ])
    func hidesIdentifiers(key: String) {
        #expect(RawDataPrivacy.isIdentifying(key))
    }

    @Test("Keys that only look like one", arguments: ["LiquidDetected", "Manufacturer", "Model", "Name", "FamilyCode", "BatteryData"])
    func showsOthers(key: String) {
        #expect(!RawDataPrivacy.isIdentifying(key))
    }

    @Test("A probe shows a value as it came and shares it redacted")
    func keepsBothForms() {
        let adapter = ProbedValue(charger, for: "AdapterDetails")
        #expect(adapter.shown.contains("C4H000000000"))
        #expect(!adapter.shareable.contains("C4H000000000"))
        // People name their AirPods after themselves.
        let name = ProbedValue("Someone's AirPods", for: "name", isPersonal: true)
        #expect(name.shown == "Someone's AirPods")
        #expect(name.shareable == "<hidden>")
    }
}

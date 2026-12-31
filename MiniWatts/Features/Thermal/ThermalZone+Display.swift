import CoreGraphics
import Foundation

/// How a zone is named, drawn and placed on the heat map. The zones themselves, and the
/// rules that sort sensors into them, are in `Shared/Sensors/SensorCatalog.swift`.
nonisolated extension ThermalZone {
    var title: LocalizedStringResource {
        switch self {
        case .battery: return "Battery"
        case .charger: return "Charge IC"
        case .wirelessCoil: return "Wireless coil"
        case .soc: return "SoC dies"
        case .storage: return "Storage"
        case .radio: return "Radios"
        case .display: return "Display"
        case .camera: return "Camera"
        case .surface: return "Chassis"
        case .other: return "Other sensors"
        }
    }

    var symbol: String {
        switch self {
        case .battery: return "battery.100"
        case .charger: return "bolt.square"
        case .wirelessCoil: return "wave.3.right.circle"
        case .soc: return "cpu"
        case .storage: return "internaldrive"
        case .radio: return "antenna.radiowaves.left.and.right"
        case .display: return "square.on.square"
        case .camera: return "camera"
        case .surface: return DeviceForm.current.symbolName
        case .other: return "sensor"
        }
    }

    /// Schematic position on the device silhouette, in unit coordinates
    /// (0,0 = top-left, 1,1 = bottom-right), upright.
    ///
    /// iOS reports sensor names and temperatures and nothing else — there are no
    /// coordinates to read — so these are fixed per zone, while real internal
    /// layouts differ from generation to generation.
    ///
    /// On a phone they follow the usual arrangement of a recent iPhone: the logic
    /// board with the SoC and storage stacked in the upper third behind the camera
    /// plateau, the battery as the large mass through the middle and lower half, and
    /// the charge IC down by the port. That is why the top of the phone runs hot to
    /// the touch near the cameras while charging: the SoC is what is under there,
    /// not the cameras.
    ///
    /// On an iPad they follow the iPad Pro 11-inch, the one iPad a dump has come from
    /// (iPad13,4, #13): iFixit's teardown of that body finds the logic board "betwixt
    /// the battery cells", a strip down the middle with a cell either side, and the
    /// charge IC sits by the USB-C port at the bottom. The battery is drawn on both
    /// sides for that reason — see `glowPositions(on:)`.
    func position(on form: DeviceForm) -> CGPoint {
        switch form {
        case .phone, .duo:
            // The Duo reuses the phone layout — its real internals aren't published, and
            // these positions are a legend either way (see the map caption).
            switch self {
            case .camera: return CGPoint(x: 0.28, y: 0.11)
            case .radio: return CGPoint(x: 0.63, y: 0.12)
            case .soc: return CGPoint(x: 0.37, y: 0.24)
            case .display: return CGPoint(x: 0.70, y: 0.31)
            case .storage: return CGPoint(x: 0.31, y: 0.35)
            case .wirelessCoil: return CGPoint(x: 0.52, y: 0.50)
            case .battery: return CGPoint(x: 0.44, y: 0.65)
            case .surface: return CGPoint(x: 0.73, y: 0.71)
            case .charger: return CGPoint(x: 0.50, y: 0.87)
            case .other: return CGPoint(x: 0.26, y: 0.83)
            }
        case .tablet:
            switch self {
            case .camera: return CGPoint(x: 0.18, y: 0.08)
            case .radio: return CGPoint(x: 0.66, y: 0.08)
            case .soc: return CGPoint(x: 0.50, y: 0.27)
            case .display: return CGPoint(x: 0.82, y: 0.22)
            case .storage: return CGPoint(x: 0.50, y: 0.45)
            case .wirelessCoil: return CGPoint(x: 0.50, y: 0.62)
            case .battery: return CGPoint(x: 0.21, y: 0.56)
            case .surface: return CGPoint(x: 0.80, y: 0.78)
            case .charger: return CGPoint(x: 0.50, y: 0.89)
            case .other: return CGPoint(x: 0.20, y: 0.86)
            }
        }
    }

    /// Where the zone glows. One spot, where its pin is, except an iPad's battery,
    /// which is two cells either side of the logic board and warms both.
    func glowPositions(on form: DeviceForm) -> [CGPoint] {
        let pin = position(on: form)
        guard form == .tablet, self == .battery else { return [pin] }
        return [pin, CGPoint(x: 1 - pin.x, y: pin.y)]
    }
}

nonisolated extension SensorCatalog {
    /// Human labels for the sensors we understand. Everything else keeps its raw name.
    private static let labels: [String: LocalizedStringResource] = [
        "Charger VQ0u": "USB-C input voltage",
        "Charger IQ0u": "USB-C input current",
        "Charger VQ1u": "Wireless input voltage",
        "Charger IQ1u": "Wireless input current",
        "Charger VQ0l": "Battery rail voltage",
        "Charger IQ0B": "Current into battery",
        "PMU VP0u": "Battery pack voltage",
        "gas gauge battery": "Battery cell",
        "Charger TQ0j": "Charge IC junction",
        "Charger TQ0d": "Charge IC die",
    ]

    /// The translated label for a sensor we recognise, or nil for one we do not.
    /// Callers show the hardware name itself in that case — `Charger VQ0u` is not
    /// copy, and must never reach the string catalog as a lookup key.
    static func label(for name: String) -> LocalizedStringResource? {
        labels[name]
    }
}

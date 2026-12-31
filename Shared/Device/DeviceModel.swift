import Foundation

/// Which device this is, from its model identifier.
nonisolated enum DeviceModel {
    /// E.g. "iPhone19,7". In the simulator, the model being simulated.
    static let identifier: String = {
        // Inside a simulator `uname` reports the Mac's architecture, so the
        // simulated model identifier is taken from the environment instead.
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var info = utsname()
        guard uname(&info) == 0 else { return "unknown" }
        return withUnsafeBytes(of: info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()

    static let isPhone = identifier.hasPrefix("iPhone")

    /// The iPhone 18 Pro generation (iPhone19,x), where wired charging above about
    /// 30 W reads about half on every sensor this app can see.
    ///
    /// Measured by two MiniWatts users with an inline meter and a charger display (#10,
    /// #16 — iPhone19,7, 14.55 V × 2.99 A against `IQ0u` 1.513 A) and by ChargeSpeed's
    /// author on their own 18 Pro Max, who also saw `IQ0B` halve at the same tick as
    /// `IQ0u`. That is why `PowerSnapshot.partialInputWatts` cannot catch it: the cell
    /// side reads short too, so it never exceeds the input. Readings agreed at 14 W and
    /// 26 W, and one user reports they agree again above about 70 %. The inference — a
    /// second charging path with no readable sensor — is not verified.
    static let readsHalfAtHighPower = identifier.hasPrefix("iPhone19,")
}

/// The body a heat map is drawn on: the sensors and their names differ between an
/// iPhone and an iPad, and so does where the parts sit.
nonisolated enum DeviceForm: Sendable {
    case phone
    case tablet
    case duo   // iPhone Duo — the foldable, with a wide near-square inner screen

    /// From the model identifier, so the simulator draws the device it simulates.
    static let current = DeviceForm(identifier: DeviceModel.identifier)

    init(identifier: String) {
        if identifier.hasPrefix("iPad") {
            self = .tablet
        } else if identifier == "iPhone19,4" {
            self = .duo
        } else {
            self = .phone
        }
    }

    /// The SF Symbol for this device.
    var symbolName: String { self == .tablet ? "ipad" : "iphone" }
}

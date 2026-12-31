import Foundation

/// The charger as it described itself: its name plate, its USB-PD menu and what the
/// phone agreed on. Everything here is the adapter's word, none of it a measurement.
nonisolated struct PowerAdapter: Sendable {
    let name: String?
    let manufacturer: String?
    let model: String?
    let serial: String?
    /// The adapter's own statement of where it is attached, when it makes one.
    let declaredSource: String?
    let powerTier: Int?
    /// What the adapter says about itself. The coil's voltage is the other way to tell:
    /// see `PowerSnapshot.isWireless`.
    let declaresWireless: Bool

    /// Millivolts the adapter reports. Wired chargers use `Voltage`; the wireless
    /// ones seen so far use `AdapterVoltage`.
    let contractMillivolts: Int?
    let contractMilliamps: Int?

    /// Every profile it advertised with a voltage and a current. See `PDProfile.parse`.
    let profiles: [PDProfile]
    /// The menu entries iOS lists without either, by index. See `PDMenuEntry.isUnreported`.
    let unreportedProfileIndices: [Int]
    /// The menu index the phone is using.
    let activeProfileIndex: Int?

    /// Whether the adapter negotiated over USB Power Delivery. Nil when nothing says.
    ///
    /// Every PD charger in the dumps so far is described as "pd charger", an iPhone 11
    /// on a USB-A one as "usb charger" — with a one-line menu of its own, so having a
    /// menu settles nothing.
    let usesPowerDelivery: Bool?

    private let nameplateWatts: Int?

    init(_ details: RawProperties) {
        let menu = PDMenuEntry.menu(in: details)
        let description = details.string("Description")
        name = details.string("Name") ?? description
        manufacturer = details.string("Manufacturer")
        model = details["Model"].map { String(describing: $0) }
        serial = details.string("SerialString")
        declaredSource = details.string("Source") ?? details.int("Source").map { "Source \($0)" }
        powerTier = details.int("AdapterPowerTier")
        declaresWireless = details.bool("IsWireless") ?? false
        contractMillivolts = details.int("Voltage") ?? details.int("AdapterVoltage")
        contractMilliamps = details.int("Current")
        nameplateWatts = details.int("Watts")
        profiles = PDProfile.parse(menu)
        unreportedProfileIndices = menu.filter(\.isUnreported).map(\.index)
        activeProfileIndex = details.int("UsbHvcHvcIndex")

        let kind = description?.lowercased() ?? ""
        if kind.hasPrefix("pd") || menu.count > 1 {
            usesPowerDelivery = true
        } else {
            usesPowerDelivery = kind.hasPrefix("usb") ? false : nil
        }
    }

    /// What tells one charger from another. Any of it can be missing, and all of it is
    /// until the adapter has identified itself, a beat after the plug event.
    struct Identity: Hashable, Sendable {
        let name: String?
        let serial: String?
        let model: String?

        /// True when both give a field and the two differ. A field only one of them has
        /// says nothing.
        func conflicts(with other: Identity) -> Bool {
            [(name, other.name), (serial, other.serial), (model, other.model)]
                .contains { mine, theirs in mine != nil && theirs != nil && mine != theirs }
        }
    }

    var identity: Identity { Identity(name: name, serial: serial, model: model) }

    /// The menu entry in use. Nil when the active one is listed without a voltage.
    var activeProfile: PDProfile? {
        guard let activeProfileIndex else { return nil }
        return profiles.first { $0.index == activeProfileIndex }
    }

    /// True when the phone's active profile is one of `unreportedProfileIndices`.
    ///
    /// No dump has been taken in that state, so nothing is known about what the rest
    /// of the adapter dictionary says then — whether `AdapterVoltage` follows the
    /// voltage the phone asks for, or stays put. On an adjustable supply the phone
    /// sets the voltage as it charges, so the cable figures, which need either a
    /// fixed contract voltage or a supply that holds still, are withheld.
    var isOnUnreportedProfile: Bool {
        activeProfileIndex.map(unreportedProfileIndices.contains) ?? false
    }

    /// The voltage and current agreed on. The adapter's own fields come before the
    /// menu, which for an adjustable profile only has the top of the range.
    ///
    /// A ceiling, not a live measurement, and it must not be shown as one. Two MagSafe
    /// samples minutes apart both read 6800 mV × 661 mA while the current into the cell
    /// fell from 0.76 A to 0.51 A; over USB-C the same pair reads exactly the
    /// `UsbHvcMenu` profile's MaxVoltage × MaxCurrent — 5 V × 3 A — while the phone
    /// was drawing 3.9 W.
    var contract: PDContract? {
        if let contractMillivolts, let contractMilliamps, contractMillivolts > 0, contractMilliamps > 0 {
            return PDContract(voltageMillivolts: contractMillivolts, currentMilliamps: contractMilliamps)
        }
        return activeProfile.map {
            PDContract(voltageMillivolts: $0.voltageMillivolts, currentMilliamps: $0.currentMilliamps)
        }
    }

    /// The nameplate rating: what the adapter says it can deliver in total.
    var ratedWatts: Double? { nameplateWatts.map(Double.init) ?? contract?.watts }
}

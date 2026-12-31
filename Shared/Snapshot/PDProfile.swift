import Foundation

/// One line of the adapter's `UsbHvcMenu`, unedited.
nonisolated struct PDMenuEntry: Hashable, Sendable {
    let index: Int
    let millivolts: Int
    let milliamps: Int

    /// True for an entry iOS lists as 65535 mV × 65535 mA: all bits set, a placeholder.
    ///
    /// Most likely an adjustable supply, and most likely PPS: an iPhone 18 Pro lists an
    /// AVS with its top voltage instead (PR #38). That is inferred, not read. The menu's
    /// two keys can only describe a fixed profile, one voltage and one current, and an
    /// adjustable one is a range. Both iPhone 18 Pro Max dumps in #16 came from a 45 W
    /// charger that listed its five fixed profiles and then two of these; USB PD always
    /// puts adjustable supplies after the fixed ones. Which kind each is, and its range,
    /// iOS does not say.
    var isUnreported: Bool { millivolts == 0xFFFF || milliamps == 0xFFFF }

    /// The menu in the charger's own order: by `Index`, not by place in the array.
    static func menu(in adapter: RawProperties) -> [PDMenuEntry] {
        adapter.list("UsbHvcMenu").enumerated().compactMap { offset, entry in
            guard let voltage = entry.int("MaxVoltage"), let current = entry.int("MaxCurrent") else { return nil }
            return PDMenuEntry(index: entry.int("Index") ?? offset, millivolts: voltage, milliamps: current)
        }
        .sorted { $0.index < $1.index }
    }
}

/// One advertised USB-PD / HVC power profile from the adapter's menu.
nonisolated struct PDProfile: Identifiable, Hashable, Sendable {
    /// Whether the charger holds one voltage, or lets the phone pick one in a range.
    /// Inferred from the entry's place in the menu — see `PDProfile.parse`.
    enum Kind: Hashable, Sendable {
        case fixed
        /// Adjustable voltage supply, up to 20 V (USB PD 3.2).
        case sprAVS
        /// Adjustable voltage supply above 20 V.
        case eprAVS
    }

    let index: Int
    /// The voltage of a fixed profile, the top of the range of an adjustable one.
    let voltageMillivolts: Int
    let currentMilliamps: Int
    var kind: Kind = .fixed

    var id: Int { index }
    var isAdjustable: Bool { kind != .fixed }
    var volts: Double { Double(voltageMillivolts) / 1000 }
    var amps: Double { Double(currentMilliamps) / 1000 }
    var watts: Double { volts * amps }

    /// "9.0 V × 3.00 A", "9–20 V × 3.00 A". The bottom of an adjustable range comes from the
    /// USB PD standard, not from iOS, which reports the top alone.
    ///
    /// `number` writes the figures: for the region, or with a point for Raw data's dump.
    func label(_ number: (Double, Int) -> String = { Formatting.number($0, decimals: $1) }) -> String {
        let amps = number(amps, 2)
        return switch kind {
        case .fixed: "\(number(volts, 1)) V × \(amps) A"
        case .sprAVS: "9–\(number(volts, 0)) V × \(amps) A"
        case .eprAVS: "15–\(number(volts, 0)) V × \(amps) A"
        }
    }
}

/// The voltage and current ceiling in force, as the adapter dictionary reports them.
///
/// On a fixed profile this repeats the menu entry. On an adjustable one it does not:
/// an iPhone 18 Pro on a 9–20 V entry read 18.0 V here with 17.52 V at the port.
nonisolated struct PDContract: Hashable, Sendable {
    let voltageMillivolts: Int
    let currentMilliamps: Int

    var volts: Double { Double(voltageMillivolts) / 1000 }
    var amps: Double { Double(currentMilliamps) / 1000 }
    var watts: Double { volts * amps }

    /// See `PDProfile.label(_:)`.
    func label(_ number: (Double, Int) -> String = { Formatting.number($0, decimals: $1) }) -> String {
        "\(number(volts, 1)) V × \(number(amps, 2)) A"
    }
}

nonisolated extension PDProfile {
    /// Every profile the adapter advertised with a voltage and a current.
    ///
    /// iOS lists an adjustable supply (AVS) by the top of its range, so it looks like
    /// one more fixed profile: an iPhone 18 Pro listed 5, 9, 12, 15 and 20 V, then a
    /// second 20 V, and was running that one at 18 V (PR #38). Nothing marks it. What
    /// gives it away is the order USB PD prescribes:
    ///
    /// - Up to 20 V, fixed profiles come first, rising, one per voltage. A 15 or 20 V
    ///   entry that does not rise, or that follows an adjustable one, is an SPR AVS —
    ///   those two are the only tops the standard gives it.
    /// - Above 20 V the list starts over, fixed profiles first again. So a 28 V entry
    ///   after an adjustable one is still fixed; only a repeat is an EPR AVS. No menu
    ///   with an entry above 20 V has been seen on iOS, so this half is the standard's
    ///   word alone.
    ///
    /// The voltage of the moment is deliberately not used. It would find nothing the
    /// order misses, and an index that changes one tick before the voltage would turn
    /// a fixed profile into an adjustable one for that tick.
    static func parse(_ menu: [PDMenuEntry]) -> [PDProfile] {
        var highestFixed = 0
        var pastFixed = false
        var profiles: [PDProfile] = []
        for entry in menu {
            // Drawn as numbers it read "65.5 V × 65.53 A, 4295 W".
            if entry.isUnreported {
                pastFixed = true
                continue
            }
            guard entry.millivolts > 0, entry.milliamps > 0 else { continue }

            let rises = entry.millivolts > highestFixed
            let kind: PDProfile.Kind
            if entry.millivolts > 20_000 {
                kind = rises ? .fixed : .eprAVS
            } else if pastFixed || !rises, entry.millivolts == 15_000 || entry.millivolts == 20_000 {
                kind = .sprAVS
                pastFixed = true
            } else {
                kind = .fixed
            }
            if kind == .fixed { highestFixed = max(highestFixed, entry.millivolts) }
            profiles.append(PDProfile(index: entry.index,
                                      voltageMillivolts: entry.millivolts,
                                      currentMilliamps: entry.milliamps,
                                      kind: kind))
        }
        return profiles.sorted {
            ($0.voltageMillivolts, $0.isAdjustable ? 1 : 0, $0.index)
                < ($1.voltageMillivolts, $1.isAdjustable ? 1 : 0, $1.index)
        }
    }
}

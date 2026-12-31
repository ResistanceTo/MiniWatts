import Foundation

/// The cable, by its effect: what the negotiated voltage loses on the way to the port.
///
/// The phone cannot ask the cable anything (see `PathResistanceMeter`), so these are the
/// contract set against the port's own sensors, from a single snapshot.
nonisolated extension PowerSnapshot {
    /// The smallest input current at which a voltage drop means anything. Below it
    /// the phone is barely drawing, the drop is inside the sensor's noise, and
    /// dividing by the current turns that noise into a large resistance.
    static let measurableInputAmps = 0.15

    /// The negotiated voltage minus what is actually measured at the port.
    ///
    /// The subtrahend is a measurement; the minuend is the contract, which is a
    /// ceiling and not a reading (see `PowerAdapter.contract`). For a fixed PD profile
    /// those are the same number — the supply regulates to that voltage — so the
    /// difference is the drop across the cable and the two plugs. This is the quick
    /// answer that `PathResistanceMeter` deliberately refuses to give: no waiting for
    /// the current to move, at the cost of trusting the contract voltage.
    var inputVoltageDropVolts: Double? {
        // On an entry iOS lists without a voltage, whether the contract field follows
        // the supply is not known. On an AVS entry it does, so that one is not refused.
        guard !isWirelessInput, !adapter.isOnUnreportedProfile, let measured = rails.usb.volts, measured > 0.5,
              let contract = adapter.contractMillivolts, contract > 0 else { return nil }
        return Double(contract) / 1000 - measured
    }

    /// Path resistance from a single sample: the drop divided by the current through
    /// it. Below `measurableInputAmps` there is no meaningful drop to
    /// divide, and dividing by a near-zero current would produce a large number out
    /// of nothing, so it goes nil instead.
    var inputPathMilliohms: Double? {
        guard isInputCurrentWhole, let drop = inputVoltageDropVolts, drop > 0,
              let current = rails.usb.amps, current >= Self.measurableInputAmps else { return nil }
        return drop / current * 1000
    }

    /// What the phone is taking as a share of the current the adapter offered, 0…1.
    var inputCurrentUtilisation: Double? {
        guard !isWirelessInput, isInputCurrentWhole, let current = rails.usb.amps,
              let ceiling = adapter.contractMilliamps, ceiling > 0 else { return nil }
        return current / (Double(ceiling) / 1000)
    }

    /// Whether the port's current sensor can be taken for all of the input. One that sees
    /// part of it would make a full-power charge look like a phone holding back, put the
    /// path's resistance off by the same factor, and blame both on the cable.
    var isInputCurrentWhole: Bool { partialInputWatts == nil && !mayReadHalfInput }

    /// True when the port voltage has collapsed well past what PD regulation allows
    /// *and* the phone is taking far less than it was offered.
    ///
    /// Either half alone is ordinary. A small drop is just cable resistance at a
    /// current worth drawing; a low draw on its own is what a full battery, a hot
    /// phone or a charging hold looks like. Together they are the signature of a
    /// charge IC holding the current down to keep the rail up — the phone cannot
    /// take more because taking more would pull the voltage lower still.
    ///
    /// 5% is the PD regulation tolerance for a fixed profile, so anything past it is
    /// the path rather than the supply. Measured on an iPhone 17 through a
    /// non-original cable into a Mac's USB-C port: a 5.00 V contract reading 4.23 V
    /// at the port — 15% down — while the phone drew 0.95 A of the 3 A on offer,
    /// with the battery at 65% and 35 °C. The caller still has to rule out heat and
    /// a nearly-full battery; neither is the snapshot's to know.
    ///
    /// Never on an adjustable profile. There the phone lowers the voltage on purpose,
    /// and a contract field one step behind the port would read as a collapse.
    var isInputSagging: Bool {
        guard adapter.activeProfile?.isAdjustable != true, let drop = inputVoltageDropVolts, drop > 0,
              let contract = adapter.contractMillivolts, contract > 0,
              let utilisation = inputCurrentUtilisation else { return false }
        return drop / (Double(contract) / 1000) >= 0.05 && utilisation < 0.6
    }
}

import Foundation

/// Energy totals for one stretch of charging, integrated from the live sensors.
///
/// The sandbox never hands out the pack's design capacity, but it does hand out
/// voltage and current at ~1 Hz on both sides of the charge IC. Integrating those
/// gives the two numbers that actually matter — how much energy the adapter
/// delivered, and how much of it reached the cell.
nonisolated struct EnergyTotals: Codable, Hashable, Sendable {
    /// ∫ V·I dt at the adapter, in watt-hours.
    var inputWattHours: Double = 0
    /// ∫ V·I dt at the battery rail, in watt-hours.
    var batteryWattHours: Double = 0
    /// ∫ I dt at the battery rail, in milliamp-hours. Comparable to a pack's mAh rating.
    var batteryMilliAmpHours: Double = 0
    /// Seconds of integration, which is not the same as wall-clock time: gaps
    /// longer than the sample window are dropped rather than extrapolated.
    var integratedSeconds: TimeInterval = 0
    /// Seconds for which both ends of the input-power interval were measured.
    /// This is separate from `integratedSeconds` because wireless charging can
    /// expose the battery side while the adapter-side current is unavailable.
    var inputMeasuredSeconds: TimeInterval = 0
    /// Seconds for which both ends of the battery-power interval were measured.
    var batteryMeasuredSeconds: TimeInterval = 0
    /// Seconds for which both ends of the battery-current interval were measured.
    var batteryCurrentMeasuredSeconds: TimeInterval = 0
    /// The adapter's energy over the intervals in which the battery rail was
    /// measured as well, and the battery's over those same intervals. A ratio of
    /// the two full totals compares stretches of different length whenever one
    /// rail drops out — up to a quarter too generous at the 80 % overlap that was
    /// once allowed — so efficiency and the remainder are taken from this pair.
    var pairedInputWattHours: Double = 0
    var pairedBatteryWattHours: Double = 0

    init() {}

    /// Older session files predate per-channel coverage. Decode them with the
    /// old aggregate duration as a conservative compatibility fallback.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        inputWattHours = try values.decodeIfPresent(Double.self, forKey: .inputWattHours) ?? 0
        batteryWattHours = try values.decodeIfPresent(Double.self, forKey: .batteryWattHours) ?? 0
        batteryMilliAmpHours = try values.decodeIfPresent(Double.self, forKey: .batteryMilliAmpHours) ?? 0
        integratedSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .integratedSeconds) ?? 0
        inputMeasuredSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .inputMeasuredSeconds)
            ?? (inputWattHours > 0.001 ? integratedSeconds : 0)
        batteryMeasuredSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .batteryMeasuredSeconds)
            ?? (batteryWattHours > 0 ? integratedSeconds : 0)
        batteryCurrentMeasuredSeconds = try values.decodeIfPresent(TimeInterval.self,
                                                                    forKey: .batteryCurrentMeasuredSeconds)
            ?? (batteryMilliAmpHours > 0 ? integratedSeconds : 0)
        // Before the pair existed both rails were integrated over every interval,
        // a missing reading counting as zero, so the totals were the pair.
        let hadBoth = inputWattHours > 0.001 && batteryWattHours > 0
        pairedInputWattHours = try values.decodeIfPresent(Double.self, forKey: .pairedInputWattHours)
            ?? (hadBoth ? inputWattHours : 0)
        pairedBatteryWattHours = try values.decodeIfPresent(Double.self, forKey: .pairedBatteryWattHours)
            ?? (hadBoth ? batteryWattHours : 0)
    }

    /// Delivered energy, or nil when none could be measured.
    ///
    /// Wireless charging exposes no input-current sensor, so this stays at zero
    /// for a whole MagSafe session while the battery side accumulates normally.
    /// Nil says "not measured" where a bare 0.00 Wh would read as "nothing came in".
    var measuredInputWattHours: Double? {
        inputWattHours > 0.001 ? inputWattHours : nil
    }

    /// Energy and charge into the cell, or nil when that rail never answered. A model may
    /// have no battery-side current sensor, or one under a name not recognised here.
    var measuredBatteryWattHours: Double? { batteryMeasuredSeconds > 0 ? batteryWattHours : nil }
    var measuredBatteryMilliAmpHours: Double? { batteryCurrentMeasuredSeconds > 0 ? batteryMilliAmpHours : nil }

    /// Share of measured adapter energy that reached the cell, 0…100.
    /// This is charge-path efficiency, not a round-trip battery efficiency.
    var chargePathEfficiencyPercent: Double? {
        guard pairedInputWattHours > 0.001, pairedBatteryWattHours > 0 else { return nil }
        return min(pairedBatteryWattHours / pairedInputWattHours, 1) * 100
    }

    /// Adapter energy not observed at the battery rail. It includes phone load,
    /// cable/coil loss and charge-IC conversion loss, so it must not be labelled
    /// as pure heat. Nil when the two rails were never measured together. Taken
    /// from the paired totals, so where one rail dropped out for part of a
    /// session it is not quite Delivered minus Stored.
    var unaccountedWattHours: Double? {
        guard pairedInputWattHours > 0.001 else { return nil }
        return max(pairedInputWattHours - pairedBatteryWattHours, 0)
    }

    var averageInputWatts: Double? {
        guard inputMeasuredSeconds > 0 else { return nil }
        return inputWattHours * 3600 / inputMeasuredSeconds
    }
}

/// Integrates the live power readings of one charge.
///
/// The totals read as "energy measured while watching": see `TrapezoidIntegral` for what
/// happens in the gaps, and `integratedSeconds` for how much of the wall clock they leave.
nonisolated struct EnergyAccumulator: Sendable {
    private var input = TrapezoidIntegral()
    private var battery = TrapezoidIntegral()
    private var batteryAmps = TrapezoidIntegral()
    private var pairedInput = TrapezoidIntegral()
    private var pairedBattery = TrapezoidIntegral()
    /// Every watched interval, whichever rails answered in it. History sets this against
    /// the session's length to say how much of the charge the app was in front for.
    private var watched = TrapezoidIntegral()

    mutating func add(_ snapshot: PowerSnapshot) {
        let inputWatts = snapshot.inputWatts
        let batteryWatts = snapshot.batteryWatts.map { max($0, 0) }
        let bothAnswered = inputWatts != nil && batteryWatts != nil
        input.add(inputWatts, at: snapshot.date)
        battery.add(batteryWatts, at: snapshot.date)
        batteryAmps.add(snapshot.batteryAmps.map { max($0, 0) }, at: snapshot.date)
        pairedInput.add(bothAnswered ? inputWatts : nil, at: snapshot.date)
        pairedBattery.add(bothAnswered ? batteryWatts : nil, at: snapshot.date)
        watched.add(1, at: snapshot.date)
    }

    var totals: EnergyTotals {
        var totals = EnergyTotals()
        totals.inputWattHours = input.total
        totals.inputMeasuredSeconds = input.seconds
        totals.batteryWattHours = battery.total
        totals.batteryMeasuredSeconds = battery.seconds
        totals.batteryMilliAmpHours = batteryAmps.total * 1000
        totals.batteryCurrentMeasuredSeconds = batteryAmps.seconds
        totals.pairedInputWattHours = pairedInput.total
        totals.pairedBatteryWattHours = pairedBattery.total
        totals.integratedSeconds = watched.seconds
        return totals
    }
}

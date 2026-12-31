import Foundation

/// The energy a full battery holds, which turns percent per hour into watts.
nonisolated enum PackEnergy {
    /// The voltage a pack's mAh are costed at.
    static let nominalCellVolts = 3.87

    /// From well under the smallest iPhone pack to past the largest iPad's, 40.88 Wh.
    static let plausibleWattHours: ClosedRange<Double> = 1...100

    static func wattHours(milliampHours: Double) -> Double { milliampHours * nominalCellVolts / 1000 }

    /// A rated pack energy for the models one has been found for, with where it came
    /// from. It only sets the default: a value entered in Settings always wins.
    struct Rating: Sendable {
        let wattHours: Double
        let source: LocalizedStringResource
    }

    static let modelRating = rating(for: DeviceModel.identifier)

    /// Kept short on purpose. Every entry is a figure someone checked, and a wrong
    /// default is worse than the generic one — the user sees a number, not a guess.
    ///
    /// - iPhone 18 Pro Max (iPhone19,7 from issue #16's dump; iPhone19,3 per
    ///   ChargeSpeed): 5,567 mAh in iFixit's teardown, 21.75 Wh.
    /// - iPhone 17 Pro Max (iPhone18,2): 5,088 mAh × 3.87 V, 19.7 Wh, ChargeSpeed's
    ///   figure, which its author notes was not checked against a source. That is the
    ///   eSIM-only pack; models with a SIM tray are listed smaller.
    static func rating(for model: String) -> Rating? {
        switch model {
        case "iPhone19,3", "iPhone19,7": Rating(wattHours: 21.75, source: "iFixit teardown, 5,567 mAh")
        case "iPhone18,2": Rating(wattHours: 19.7, source: "5,088 mAh × 3.87 V")
        default: nil
        }
    }

    /// What the setting starts at before anything is entered.
    static var defaultWattHours: Double { modelRating?.wattHours ?? 15 }

    /// An estimate from an analytics log, to offer and never to apply by itself. Phones
    /// only: a tablet's cells may be wired differently, and its pack voltage with them.
    static func suggestion(from day: BatteryDay, isPhone: Bool = DeviceModel.isPhone) -> Double? {
        guard isPhone, let capacity = day.capacity else { return nil }
        let wattHours = (Self.wattHours(milliampHours: capacity) * 100).rounded() / 100
        return plausibleWattHours.contains(wattHours) ? wattHours : nil
    }
}

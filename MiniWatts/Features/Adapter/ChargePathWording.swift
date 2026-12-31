import SwiftUI

extension ChargePathDiagnosis.Cause {
    /// The reason in words, for the page that shows the low draw.
    var explanation: LocalizedStringResource {
        switch self {
        case .throttling:
            "Well under the adapter's rating while system thermal pressure is high. Charge current may be limited by iOS."
        case .hold:
            "Charging is on hold, so almost nothing is being drawn. Optimized Battery Charging or a charge limit looks exactly like this."
        case .taper:
            "Above 80% the charger tapers to constant-voltage, so low draw here is normal battery chemistry, not a weak charger."
        case .wireless:
            "Wireless charging is capped well below what the adapter could deliver over the cable."
        case .sagging:
            "The voltage at the port has collapsed well below what was negotiated, and the phone is holding the current down to keep it up. That is the cable or the plugs, not the charger."
        case .unexplained:
            "Drawing well under the adapter's rating. A thin cable, a shared port, or a profile the phone declined can all do this."
        }
    }
}

/// How a path resistance reads. Deliberately coarse: the number includes the charger's output
/// impedance and both sets of contacts, so a precise threshold would be false precision. What
/// is being separated here is "unremarkable" from "worth swapping the cable".
enum ResistanceBand {
    case low, ordinary, high

    init(milliohms: Double) {
        switch milliohms {
        case ..<200: self = .low
        case ..<400: self = .ordinary
        default: self = .high
        }
    }

    var tint: Color {
        switch self {
        case .low: .mwBattery
        case .ordinary: .primary
        case .high: .mwLoss
        }
    }

    var verdict: LocalizedStringResource {
        switch self {
        case .low:
            "Low. Nothing in this connection is holding the charge back."
        case .ordinary:
            "Ordinary for a long or thin cable. It costs a little power as heat, and at these currents it is unlikely to change how fast the phone charges."
        case .high:
            "High for a charging path. A thinner or longer cable, a worn plug or a loose fit all look like this. Trying another cable on the same charger is the way to tell which."
        }
    }
}

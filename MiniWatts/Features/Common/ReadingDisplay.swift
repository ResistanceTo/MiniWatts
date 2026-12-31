import SwiftUI

/// How the app words and colours what the model reports. App only: the widget compiles the
/// model too, and copy that lived there was extracted into its catalog without ever being
/// shown.

extension PowerSnapshot {
    /// The shared status title, plus the one state a glance does not need to know about.
    var statusText: LocalizedStringResource {
        if isCharging, isFinishingCharge, !isChargingOnHold, !(fullyCharged && externalConnected) { return "Finishing charge" }
        return ChargeReading(self).statusTitle
    }

    /// Whether to call what is coming in "at charging coil" or "at phone port".
    var isInputAtCoil: Bool { isWireless || inputTelemetry != nil }
}

extension PowerAdapter {
    /// Where the charger is attached, in its own words when it has any.
    func sourceText(isWireless: Bool) -> String {
        declaredSource ?? DetailRow.transportName(wireless: isWireless)
    }
}

extension ProcessInfo.ThermalState {
    var tint: Color {
        switch self {
        case .nominal: .mwBattery
        case .fair: .mwLoss
        default: .mwDanger
        }
    }
}

extension ChargeSession {
    /// The adapter's own name is hardware and is shown verbatim; the fallback, for one that
    /// never identified itself, is copy and is translated.
    var titleText: Text {
        if let adapterName { return Text(verbatim: adapterName) }
        return isWireless ? Text("Wireless charger") : Text("Unknown adapter")
    }
}

extension Color {
    /// The colour of a battery level: red once it is low, `normal` above that. A missing level
    /// is not a low one.
    static func mwLevel(_ percent: Int?, normal: Color = .mwBattery) -> Color {
        (percent ?? 100) <= 20 ? .mwDanger : normal
    }
}

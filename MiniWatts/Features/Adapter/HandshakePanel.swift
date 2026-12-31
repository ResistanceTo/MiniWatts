import SwiftUI

/// What the charger said about itself.
struct HandshakePanel: View {
    let adapter: PowerAdapter
    let isWireless: Bool

    var body: some View {
        Panel("Handshake", systemImage: "person.text.rectangle") {
            VStack(spacing: 0) {
                DetailRow(label: "Name", value: adapter.name)
                DetailRow(label: "Manufacturer", value: adapter.manufacturer)
                DetailRow(label: "Model", value: adapter.model)
                DetailRow(label: "Serial", value: adapter.serial)
                DetailRow(label: "Source", value: adapter.sourceText(isWireless: isWireless))
                DetailRow(label: "Protocol", value: protocolName)
                DetailRow(label: "Power tier", value: adapter.powerTier.map { Formatting.number($0) })
                DetailRow(label: "Negotiated max", value: adapter.contract?.label())
                DetailRow(label: "Transport", value: DetailRow.transportName(wireless: isWireless))
            }
        }
    }

    /// Nil when nothing says, and for a wireless pad, which has no USB connection to the phone
    /// to negotiate over.
    ///
    /// Separate `String(localized:)` calls for the reason `DetailRow.transportName` gives.
    private var protocolName: String? {
        guard !isWireless, let usesPowerDelivery = adapter.usesPowerDelivery else { return nil }
        guard usesPowerDelivery else { return String(localized: "USB without PD") }
        if adapter.isOnUnreportedProfile { return String(localized: "USB-PD, adjustable") }
        switch adapter.activeProfile?.kind {
        case .fixed: return String(localized: "USB-PD, fixed voltage")
        case .sprAVS: return String(localized: "USB-PD, adjustable (SPR AVS)")
        case .eprAVS: return String(localized: "USB-PD, adjustable (EPR AVS)")
        case nil: return "USB-PD"
        }
    }
}

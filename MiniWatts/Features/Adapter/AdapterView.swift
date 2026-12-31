import SwiftUI

/// The Adapter tab: what the charger said about itself, what is actually drawn from it, and
/// what the cable costs. Its panels take values, so the ones that hold the charger's own
/// description stay as they are while the readings move.
struct AdapterView: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        PageScaffold("Adapter", glow: monitor.snapshot.isWireless ? .mwWireless : .mwAccent) {
            let snapshot = monitor.snapshot
            if snapshot.externalConnected {
                // One diagnosis for the page. The reason under the draw and the panel about
                // the cable each used to work out their own, and could disagree.
                let diagnosis = ChargePathDiagnosis(snapshot, isThrottling: monitor.thermal.state.isThrottling,
                                                    fit: monitor.pathResistance)
                AdapterDrawPanel(snapshot: snapshot, diagnosis: diagnosis,
                                 shortfall: InputShortfall(snapshot, check: monitor.levelRateCheck))
                HandshakePanel(adapter: snapshot.adapter, isWireless: snapshot.isWireless)
                ProfilesPanel(adapter: snapshot.adapter)
                RailsPanel(rails: snapshot.rails)
                ConnectionPanel(snapshot: snapshot, diagnosis: diagnosis)
            } else {
                Panel("Not connected", systemImage: "powerplug") {
                    EmptyNote(text: "Plug in a charger to read its handshake. USB-PD adapters advertise a menu of voltage/current profiles; the phone picks one and this page shows which, alongside what is actually flowing.",
                              systemImage: "cable.connector")
                }
                RailsPanel(rails: snapshot.rails)
            }
        }
    }
}

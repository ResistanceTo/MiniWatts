import SwiftUI

/// Paired battery state, with the raw failure text: this is where a user reads
/// why the endpoint or the pairing did not work.
struct RawPairingPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let state = monitor.pairing
        Panel("Precise battery readings", systemImage: "link") {
            VStack(spacing: 0) {
                DetailRow(label: "Status", value: state.status.text)
                DetailRow(label: "Pairing file", value: state.pairingKind?.rawValue
                          ?? (state.hasPairingFile ? String(localized: "Unreadable") : String(localized: "none")))
                switch state.pairingKind {
                case .lockdown:
                    DetailRow(label: "Endpoint", value: String(localized: "This device over Wi-Fi"))
                case .remote:
                    DetailRow(label: "Endpoint", value: state.customEndpoint?.text
                              ?? String(localized: "automatic (\(RemoteBattery.autoHosts.joined(separator: ", ")), port discovered)"))
                    DetailRow(label: "In use", value: state.activeEndpoint)
                case nil:
                    EmptyView()
                }
                DetailRow(label: "Last reading", value: state.readAt.map(Formatting.clock))
                DetailRow(label: "Read time", value: state.duration.map { Formatting.quantity($0 * 1000, decimals: 0, "ms") })
                DetailRow(label: "Keys", value: state.keyCount > 0 ? "\(state.keyCount)" : nil)
                DetailRow(label: "Merged into snapshot", value: monitor.snapshot.isPaired
                          ? String(localized: "yes") : String(localized: "no"))
            }
        }
    }
}

import SwiftUI

/// The loopback Remote Pairing is reached through, for someone who wants a particular one.
struct PairingEndpointField: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var text: String
    /// What is typed was refused, and has not been edited since.
    @State private var isRefused = false

    private var stored: String { monitor.pairing.customEndpoint?.text ?? "" }
    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Filled in here and not on appearing, which also happens on the way back from Raw data:
    /// that would throw away text not applied yet.
    init(stored: RemoteEndpoint?) { _text = State(initialValue: stored?.text ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Endpoint")
                .font(.caption)
                .foregroundStyle(Color.mwMuted)
                // The field says it.
                .accessibilityHidden(true)
            HStack {
                TextField(text: $text, prompt: Text("Automatic")) { Text("Endpoint") }
                    .mwMono(size: 13)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(apply)
                if typed != stored {
                    Button("Apply", action: apply)
                        .font(.caption.weight(.semibold))
                        .tint(.mwAccent)
                }
            }
            if isRefused {
                Text("Not saved: this is not an endpoint. Enter a host, or host:port with a port from 1 to 65535.")
                    .font(.caption2)
                    .foregroundStyle(Color.mwDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Leave empty to pick automatically: the loopback hosts \(RemoteBattery.autoHosts.joined(separator: ", ")) in turn, on a port MiniWatts finds itself — the system assigns it, and it can change with an update. A host without a port is used with the port found the same way; host:port is used exactly as typed.")
                .mwNote(.caption2)
        }
        .onChange(of: text) { isRefused = false }
    }

    /// Text that is not an endpoint is said to be none and changes nothing. No text at all
    /// is a choice: automatic.
    private func apply() {
        let endpoint = RemoteEndpoint(parsing: typed)
        guard endpoint != nil || typed.isEmpty else {
            isRefused = true
            return
        }
        monitor.setPairingEndpoint(endpoint)
        text = stored
    }
}

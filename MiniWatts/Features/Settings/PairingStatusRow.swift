import SwiftUI

/// How the paired reader is doing, and what can be done about it when it is not.
struct PairingStatusRow: View {
    let state: RemoteBattery.State
    @Environment(PowerMonitor.self) private var monitor
    @State private var checksLocalNetwork = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(tint).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Group {
                    if let endpoint = state.activeEndpoint {
                        if state.customEndpoint == nil {
                            Text("Using \(endpoint) (automatic)")
                        } else {
                            Text("Using \(endpoint)")
                        }
                    }
                    if let readAt = state.readAt {
                        Text("Last reading \(Formatting.clock(readAt)) · \(state.keyCount) keys")
                    }
                }
                .font(.caption2)
                .foregroundStyle(Color.mwMuted)
                if let reason = state.status.failureDetail {
                    ErrorText(reason)
                    if state.status.pausesRetries { localNetworkHelp }
                    Button("Retry") { monitor.retryPairing() }
                        .font(.subheadline.weight(.semibold))
                        .tint(.mwAccent)
                        .padding(.vertical, 6)
                }
            }
        }
        .sheet(isPresented: $checksLocalNetwork) {
            LocalNetworkCheckSheet()
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var localNetworkHelp: some View {
        Text("Automatic retries are paused. iOS may ask for Local Network access during the check. No data is sent.")
            .mwNote()
            .padding(.vertical, 4)
        Button {
            checksLocalNetwork = true
        } label: {
            Label("Check Local Network", systemImage: "wifi")
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .font(.subheadline.weight(.semibold))
        .tint(.mwAccent)
    }

    /// The shared wording, with what to do about a missing file: the button for it is next
    /// to this row.
    private var title: LocalizedStringResource {
        state.status == .notConfigured ? "Not configured — import a pairing file" : state.status.title
    }

    private var tint: Color {
        switch state.status {
        case .ok: .mwBattery
        case .discovering, .connecting: .mwAccent
        case .failed, .denied: .mwDanger
        case .disabled, .notConfigured: .mwMuted
        }
    }
}

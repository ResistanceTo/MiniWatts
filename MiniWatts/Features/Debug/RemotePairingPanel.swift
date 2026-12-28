import SwiftUI
import UniformTypeIdentifiers

/// Settings › Remote Pairing (precise battery). See `RemoteBattery`.
struct RemotePairingPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var importing = false
    @State private var importError: String?
    /// Empty means automatic.
    @State private var endpoint = RemoteBattery.shared.customEndpoint ?? ""
    @State private var enabled = RemoteBattery.shared.isEnabled
    @State private var confirmingRemoval = false

    private var state: RemoteBattery.State { monitor.remoteState }

    var body: some View {
        Panel("Remote Pairing (precise battery)", systemImage: "link") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $enabled) {
                    Text("Read the battery over Remote Pairing")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)
                .onChange(of: enabled) { _, value in
                    RemoteBattery.shared.isEnabled = value
                    monitor.refreshRemoteState()
                }

                statusRow

                VStack(alignment: .leading, spacing: 4) {
                    Text("Endpoint")
                        .font(.caption)
                        .foregroundStyle(Color.mwMuted)
                    HStack {
                        TextField(text: $endpoint, prompt: Text("Automatic")) {
                            Text("Endpoint")
                        }
                        .mwMono(size: 13)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(applyEndpoint)
                        if endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                            != (RemoteBattery.shared.customEndpoint ?? "") {
                            Button("Apply", action: applyEndpoint)
                                .font(.caption.weight(.semibold))
                                .tint(.mwAccent)
                        }
                    }
                    Text("Leave empty to pick automatically: the loopback hosts \(RemoteBattery.autoHosts.joined(separator: ", ")) in turn, on a port MiniWatts finds itself — the system assigns it, and it can change with an update. A host without a port is used with the port found the same way; host:port is used exactly as typed.")
                        .font(.caption2)
                        .foregroundStyle(Color.mwMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    Button {
                        importing = true
                    } label: {
                        if state.hasPairingFile {
                            Text("Replace pairing file")
                        } else {
                            Text("Import pairing file")
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .tint(.mwAccent)
                    if state.hasPairingFile {
                        Spacer()
                        Button("Remove", role: .destructive) { confirmingRemoval = true }
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                if let importError {
                    Text(verbatim: importError)
                        .mwMono(size: 11)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("The sandbox only sees the level in steps of 5% and no discharge current. With a Remote Pairing file for this phone and a loopback that brings a connection back to the phone from another address — Surge iOS's WireGuard loopback module, or a Surge Mac gateway — MiniWatts reads the full battery registry through diagnostics_relay every ten seconds: charge in mAh, the level to a hundredth, voltage and current on battery, health and cycle count. The Remote Pairing port is assigned by the system and can change with an update; MiniWatts finds it and remembers it. Only pair-verify is used; nothing is ever paired anew.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The pairing file is a key to this phone. It is stored in the app's own container, protected until the phone is first unlocked after a restart, excluded from backups, and never shown.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.propertyList, .xml, .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    try RemoteBattery.shared.importPairingFile(from: url)
                    importError = nil
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
            monitor.refreshRemoteState()
        }
        .confirmationDialog("Remove the pairing file?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) {
                RemoteBattery.shared.removePairingFile()
                monitor.refreshRemoteState()
            }
        }
    }

    private func applyEndpoint() {
        RemoteBattery.shared.customEndpoint = endpoint
        endpoint = RemoteBattery.shared.customEndpoint ?? ""
        monitor.refreshRemoteState()
    }

    @ViewBuilder
    private var statusRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                statusText
                    .font(.system(size: 13, weight: .semibold))
                if let active = state.activeEndpoint {
                    Group {
                        if state.customEndpoint == nil {
                            Text("Using \(active) (automatic)")
                        } else {
                            Text("Using \(active)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.mwMuted)
                }
                if let read = state.readAt {
                    Text("Last reading \(read.formatted(date: .omitted, time: .standard)) · \(state.keyCount) keys")
                        .font(.caption2)
                        .foregroundStyle(Color.mwMuted)
                }
                if case .failed(let reason) = state.status {
                    Text(verbatim: reason)
                        .mwMono(size: 11)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var statusText: Text { RemotePairingPanel.statusText(state.status) }

    static func statusText(_ status: RemoteBattery.Status) -> Text {
        switch status {
        case .disabled: return Text("Off")
        case .notConfigured: return Text("Not configured — import a pairing file")
        case .discovering: return Text("Finding the Remote Pairing port…")
        case .connecting: return Text("Connecting…")
        case .ok: return Text("Connected")
        case .failed: return Text("Failed")
        }
    }

    private var statusColor: Color {
        switch state.status {
        case .ok: return .mwBattery
        case .discovering, .connecting: return .mwAccent
        case .failed: return .mwDanger
        case .disabled, .notConfigured: return .mwMuted
        }
    }
}

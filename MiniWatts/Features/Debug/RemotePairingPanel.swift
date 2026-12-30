import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings › Precise battery readings. See `RemoteBattery`.
struct RemotePairingPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var importing = false
    @State private var importError: String?
    @State private var saving = false
    @State private var enabled = RemoteBattery.shared.isEnabled
    @State private var confirmingRemoval = false
    @State private var showingNetworkCheck = false

    private var state: RemoteBattery.State { monitor.remoteState }

    var body: some View {
        Panel("Precise battery readings", systemImage: "link") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $enabled) {
                    Text("Read the battery using a pairing file")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)
                .onChange(of: enabled) { _, value in
                    RemoteBattery.shared.isEnabled = value
                    monitor.refreshRemoteState()
                }

                statusRow

                if let kind = state.pairingKind {
                    LabeledContent("Pairing file", value: kind.rawValue)
                        .font(.subheadline)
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
                .disabled(saving)
                if saving { ProgressView() }
                if let importError {
                    Text(verbatim: importError)
                        .mwMono(size: 11)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Group {
                    switch state.pairingKind {
                    case .lockdown where state.status.pausesRetries:
                        Text("Standard readings continue. To use a loopback VPN or a local gateway, replace this file with a Remote Pairing file.")
                    case .lockdown:
                        Text("Lockdown connects directly over this device’s own Wi-Fi address, without a VPN. Keep Wi-Fi and wireless debugging on. Checked on iOS 27.3.1; other versions may refuse the connection.")
                    case .remote:
                        Text("Remote Pairing requires a loopback VPN or a local gateway that routes the connection back to this device. For a direct connection, import a Lockdown file instead.")
                    case nil:
                        Text("Import this device’s file from idevice_pair. Choose Lockdown to connect directly over Wi-Fi without a VPN, or Remote Pairing to use a loopback.")
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.mwMuted)
                .fixedSize(horizontal: false, vertical: true)

                if state.pairingKind == .remote { RemotePairingEndpoint() }

                Text("MiniWatts checks the battery gauge every ten seconds for charge in mAh, a finer level, voltage, current, health and cycle count. If the connection fails, standard readings remain available.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The pairing file is a key to this phone. It is stored in the app's own container, protected until the phone is first unlocked after a restart, excluded from backups, and never shown.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $showingNetworkCheck) {
            LocalNetworkCheckSheet(retry: retry)
                .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.propertyList, .xml, .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                saving = true
                importError = nil
                Task {
                    defer { saving = false }
                    do {
                        try await RemoteBattery.shared.importPairingFile(from: url)
                    } catch {
                        importError = error.localizedDescription
                    }
                    monitor.refreshRemoteState()
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .confirmationDialog("Remove the pairing file?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) {
                do {
                    try RemoteBattery.shared.removePairingFile()
                    importError = nil
                } catch {
                    importError = error.localizedDescription
                }
                monitor.refreshRemoteState()
            }
        }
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
                if let reason = state.status.failureDetail {
                    Text(verbatim: reason)
                        .mwMono(size: 11)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if state.status.pausesRetries {
                        Text("Automatic retries are paused. iOS may ask for Local Network access during the check. No data is sent.")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                        Button {
                            showingNetworkCheck = true
                        } label: {
                            Label("Check Local Network", systemImage: "wifi")
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .font(.subheadline.weight(.semibold))
                        .tint(.mwAccent)
                        .disabled(saving)
                    }
                    Button("Retry", action: retry)
                        .font(.subheadline.weight(.semibold))
                        .tint(.mwAccent)
                        .disabled(saving)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    private func retry() {
        RemoteBattery.shared.retry()
        monitor.refreshRemoteState()
    }

    private var statusText: Text { RemotePairingPanel.statusText(state.status) }

    static func statusText(_ status: RemoteBattery.Status) -> Text {
        switch status {
        case .disabled: return Text("Off")
        case .notConfigured: return Text("Not configured — import a pairing file")
        case .discovering: return Text("Finding the Remote Pairing port…")
        case .connecting: return Text("Connecting…")
        case .ok: return Text("Connected")
        case .denied: return Text("Direct connection blocked")
        case .failed: return Text("Failed")
        }
    }

    private var statusColor: Color {
        switch state.status {
        case .ok: return .mwBattery
        case .discovering, .connecting: return .mwAccent
        case .failed, .denied: return .mwDanger
        case .disabled, .notConfigured: return .mwMuted
        }
    }
}

private struct LocalNetworkCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var result: LocalNetworkCheck?
    let retry: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch result {
                    case nil:
                        ProgressView("Checking Wi-Fi…")
                    case .noWiFi:
                        Label("Wi-Fi unavailable", systemImage: "wifi.slash")
                            .font(.headline)
                        Text("Connect to Wi-Fi, then close this sheet and check again.")
                    case .attempted, .failed:
                        if case .failed(let code) = result {
                            Label("Wi-Fi check returned error \(code)", systemImage: "exclamationmark.triangle")
                                .font(.headline)
                        } else {
                            Label("Wi-Fi check complete", systemImage: "wifi")
                                .font(.headline)
                        }
                        Text("If iOS asks for Local Network access, tap Allow. You can also check Settings → Privacy & Security → Local Network.")
                        Text("This check can’t confirm permission. If MiniWatts isn’t listed or access is already on, retry Lockdown. iOS may still block direct connections.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Retry Lockdown") {
                            dismiss()
                            retry()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: url)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding()
            }
            .navigationTitle("Local Network")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(.mwAccent)
        .task(id: scenePhase) {
            // Returning from a system alert or Settings must not run a second check.
            guard scenePhase == .active, result == nil else { return }
            result = LocalNetworkCheck.run(wifiIndex: RemoteBattery.shared.wifiInterfaceIndex)
        }
    }
}

/// Only Remote Pairing uses an editable gateway. Lockdown never reads this field.
private struct RemotePairingEndpoint: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var endpoint = RemoteBattery.shared.customEndpoint ?? ""

    var body: some View {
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
    }

    private func applyEndpoint() {
        RemoteBattery.shared.customEndpoint = endpoint
        endpoint = RemoteBattery.shared.customEndpoint ?? ""
        monitor.refreshRemoteState()
    }
}

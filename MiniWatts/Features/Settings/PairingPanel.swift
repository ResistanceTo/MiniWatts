import SwiftUI
import UniformTypeIdentifiers

/// Settings › Precise battery readings. See `RemoteBattery`.
struct PairingPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @State private var choosesFile = false
    @State private var isSaving = false
    @State private var fileError: String?
    @State private var confirmsRemoval = false

    var body: some View {
        let state = monitor.pairing
        Panel("Precise battery readings", systemImage: "link") {
            VStack(alignment: .leading, spacing: 12) {
                SettingToggle("Read the battery using a pairing file",
                              isOn: Binding(get: { monitor.pairing.isEnabled },
                                            set: { monitor.setPairingEnabled($0) }))
                PairingStatusRow(state: state)
                    .disabled(isSaving)
                if let kind = state.pairingKind {
                    LabeledContent("Pairing file", value: kind.rawValue)
                        .font(.subheadline)
                }
                fileButtons(hasFile: state.hasPairingFile)
                    .disabled(isSaving)
                if isSaving { ProgressView() }
                if let fileError { ErrorText(fileError) }
                Text(Self.advice(for: state)).mwNote()
                // Lockdown never reads the endpoint.
                if state.pairingKind == .remote { PairingEndpointField(stored: state.customEndpoint) }
                Text("MiniWatts checks the battery gauge every ten seconds for charge in mAh, voltage, current, health and cycle count. If the connection fails, standard readings remain available.")
                    .mwNote()
                Text("The pairing file is a key to this phone. It is stored in the app's own container, protected until the phone is first unlocked after a restart, excluded from backups, and never shown.")
                    .mwNote()
            }
        }
        .fileImporter(isPresented: $choosesFile,
                      allowedContentTypes: [.propertyList, .xml, .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { importFile(at: url) }
            case .failure(let error):
                fileError = error.localizedDescription
            }
        }
        .confirmationDialog("Remove the pairing file?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive, action: removeFile)
        }
    }

    private func fileButtons(hasFile: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                choosesFile = true
            } label: {
                if hasFile {
                    Text("Replace pairing file")
                } else {
                    Text("Import pairing file")
                }
            }
            .tint(.mwAccent)
            if hasFile {
                Spacer()
                Button("Remove", role: .destructive) { confirmsRemoval = true }
            }
        }
        .font(.system(size: 14, weight: .semibold))
    }

    private static func advice(for state: RemoteBattery.State) -> LocalizedStringResource {
        switch state.pairingKind {
        case .lockdown where state.status.pausesRetries:
            "Standard readings continue. To use a loopback VPN or a local gateway, replace this file with a Remote Pairing file."
        case .lockdown:
            "Lockdown connects directly over this device’s own Wi-Fi address, without a VPN. Keep Wi-Fi and wireless debugging on. Checked on iOS 27.3.1; other versions may refuse the connection."
        case .remote:
            "Remote Pairing requires a loopback VPN or a local gateway that routes the connection back to this device. For a direct connection, import a Lockdown file instead."
        case nil:
            "Import this device’s file from idevice_pair. Choose Lockdown to connect directly over Wi-Fi without a VPN, or Remote Pairing to use a loopback."
        }
    }

    private func importFile(at url: URL) {
        isSaving = true
        fileError = nil
        Task {
            defer { isSaving = false }
            do {
                try await monitor.importPairingFile(from: url)
            } catch {
                fileError = error.localizedDescription
            }
        }
    }

    private func removeFile() {
        do {
            try monitor.removePairingFile()
            fileError = nil
        } catch {
            fileError = error.localizedDescription
        }
    }
}

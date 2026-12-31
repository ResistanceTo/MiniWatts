import SwiftUI
import UIKit

/// Raises iOS's Local Network prompt, which a refused Lockdown connection may be about.
/// See `LocalNetworkCheck` for what it can and cannot tell.
struct LocalNetworkCheckSheet: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var result: LocalNetworkCheck?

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
                    case .attempted:
                        Label("Wi-Fi check complete", systemImage: "wifi")
                            .font(.headline)
                        nextSteps
                    case .failed(let code):
                        Label("Wi-Fi check returned error \(code)", systemImage: "exclamationmark.triangle")
                            .font(.headline)
                        nextSteps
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
            result = LocalNetworkCheck.run(wifiIndex: monitor.wifiInterfaceIndex)
        }
    }

    @ViewBuilder
    private var nextSteps: some View {
        Text("If iOS asks for Local Network access, tap Allow. You can also check Settings → Privacy & Security → Local Network.")
        Text("This check can’t confirm permission. If MiniWatts isn’t listed or access is already on, retry Lockdown. iOS may still block direct connections.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        Button("Retry Lockdown") {
            dismiss()
            monitor.retryPairing()
        }
        .buttonStyle(.borderedProminent)
    }
}

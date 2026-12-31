import SwiftUI
import UIKit

/// Everything the probes returned, unedited. This is the page that made the rest
/// of the app possible: sensor names differ between iPhone models, so the way to
/// support a new one is to read the inventory here and extend `SensorCatalog`.
///
/// It reads nothing of the monitor itself. Each panel does, so that a tick re-runs only
/// the ones that show something new.
struct RawDataView: View {
    @State private var query = ""
    /// Both are here rather than in their panels because the copied text carries them too.
    @State private var inventory: [HIDSensors.ServiceInfo] = []
    @State private var accessory: AccessoryProbe.Report?

    var body: some View {
        ZStack {
            Backdrop(glow: .mwMuted, glowIntensity: 0.5)
            PanelScroll(layout: .single) {
                RawDiagnosticsPanel()
                RawSensorsPanel(query: query)
                RawExclusionsPanel()
                RawInventoryPanel(inventory: $inventory, query: query)
                RawAccessoryPanel(report: $accessory, query: query)
                RawPairingPanel()
                RawPropertiesPanel(title: "IOPMPowerSource", systemImage: "cpu", query: query) {
                    $0.snapshot.registry
                }
                RawPropertiesPanel(title: "IOPMPowerSource (paired)", systemImage: "link", query: query) {
                    // `pairing` changes with every reading; the registry itself is not
                    // observable, so without this the panel would keep the first one.
                    $0.pairing.readAt == nil ? nil : $0.latestPairedRegistry
                }
                RawPropertiesPanel(title: "powerd power source", systemImage: "battery.100", query: query) {
                    $0.snapshot.powerSource
                }
                RawPropertiesPanel(title: "Adapter details", systemImage: "powerplug", query: query) {
                    $0.snapshot.adapterDetails
                }
                RawPropertiesPanel(title: "Charge status", systemImage: "pause.circle", query: query) {
                    $0.snapshot.chargeStatus
                }
                RawPowerSourcesPanel(query: query)
                RawDevicesPanel(query: query)
            }
        }
        .navigationTitle("Raw data")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("Filter sensors and keys"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CopyReportButton(inventory: inventory, accessory: accessory)
            }
        }
    }
}

/// Copies the page as text. See `RawDataReport` for what is left out of it.
private struct CopyReportButton: View {
    let inventory: [HIDSensors.ServiceInfo]
    let accessory: AccessoryProbe.Report?

    @Environment(PowerMonitor.self) private var monitor
    /// When it was last tapped, while the checkmark is up.
    @State private var copiedAt: Date?

    var body: some View {
        Button("Copy raw data", systemImage: copiedAt == nil ? "doc.on.doc" : "checkmark") {
            UIPasteboard.general.string = report.text
            copiedAt = .now
        }
        .tint(.mwAccent)
        // Back to the copy symbol: the text itself says to run the accessory probe and
        // copy again, and a checkmark left up reads as nothing more to do.
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedAt = nil }
        }
    }

    /// Built when the button is tapped, never while drawing it.
    private var report: RawDataReport {
        RawDataReport(version: AppInfo.version, date: .now, snapshot: monitor.snapshot, devices: monitor.devices,
                      diagnostics: monitor.diagnostics, pairing: monitor.pairing,
                      levelRateCheck: monitor.levelRateCheck, inventory: inventory, accessory: accessory)
    }
}

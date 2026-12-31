import SwiftUI

/// The charge in progress, added up so far.
struct CurrentChargePanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let session = monitor.currentSession
        Panel("This charge", systemImage: "sum",
              trailing: session.map { Text(verbatim: Formatting.duration($0.duration)) } ?? Text("idle")) {
            if let session {
                EnergyMetrics(totals: session.totals)
            } else {
                EmptyNote(text: "Plug in to start measuring. Energy is integrated from the live sensors while the app is open, and saved to History when you unplug.",
                          systemImage: "powerplug")
            }
        }
    }
}

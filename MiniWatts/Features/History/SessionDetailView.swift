import SwiftUI

/// Everything recorded about one finished charge.
struct SessionDetailView: View {
    let session: ChargeSession
    @Environment(PowerMonitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsDeletion = false

    var body: some View {
        ZStack {
            Backdrop(glow: .mwBattery)
            // The same column as the tabs: capped on an iPad, two columns on a wide
            // one. It used to have no cap at all and ran edge to edge.
            PanelScroll {
                SessionEnergyDetail(session: session)
                SessionCurveDetail(session: session)
                SessionClimateDetail(session: session)
                SessionCableDetail(session: session)
                SessionFactsDetail(session: session)
            }
        }
        .navigationTitle(session.titleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete session", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                    .tint(.mwDanger)
            }
        }
        .confirmationDialog("Delete this session?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Delete session", role: .destructive) {
                monitor.history.delete(session)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

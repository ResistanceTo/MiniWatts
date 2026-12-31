import SwiftUI

/// The History tab: the recorded charges, or the battery archive.
struct SessionsView: View {
    @Binding var showsArchive: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop(glow: .mwBattery)
                if showsArchive {
                    BatteryArchiveView(showsArchive: $showsArchive)
                } else {
                    ChargesView(showsArchive: $showsArchive)
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

/// Switches between the two halves of History. Each shows it as the header of its own
/// scroll view: see `PanelScroll`.
struct HistorySectionPicker: View {
    @Binding var showsArchive: Bool

    var body: some View {
        Picker("History", selection: $showsArchive) {
            Text("Charges").tag(false)
            Text("Battery archive").tag(true)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 520)
    }
}

/// The charge in progress, what all of them add up to, and every finished one.
///
/// The list depends on the history and on nothing else. The charge in progress changes
/// every second, and read here it rebuilt the summary and up to sixty rows with it.
private struct ChargesView: View {
    @Binding var showsArchive: Bool
    @Environment(PowerMonitor.self) private var monitor
    @State private var confirmsDeletion = false

    var body: some View {
        PanelScroll(layout: .list) {
            InProgressPanel()
            let sessions = monitor.history.sessions
            if sessions.isEmpty {
                Panel("No finished charges yet", systemImage: "clock.arrow.circlepath") {
                    EmptyNote(text: "A session starts when you plug in and is saved when you unplug. Energy is integrated from the live sensors, so keep MiniWatts in the foreground for the totals to cover the whole charge.",
                              systemImage: "bolt.badge.clock")
                }
            } else {
                SessionsSummaryPanel(summary: SessionSummary(sessions))
                ForEach(sessions) { SessionLink(session: $0) }
            }
        } header: {
            HistorySectionPicker(showsArchive: $showsArchive)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete all", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                    .tint(.mwDanger)
                    .disabled(monitor.history.sessions.isEmpty)
            }
        }
        .confirmationDialog("Delete all saved sessions?",
                            isPresented: $confirmsDeletion,
                            titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { monitor.deleteAllSessions() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// The charge being recorded right now, when there is one.
private struct InProgressPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        if let session = monitor.currentSession {
            Panel("In progress", systemImage: "bolt.fill",
                  trailing: Text(verbatim: Formatting.duration(session.duration)), accent: .mwAccent) {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Metric(caption: "Delivered",
                               value: Formatting.number(session.totals.measuredInputWattHours, decimals: 2),
                               unit: "Wh", tint: .mwAccent, size: 21)
                        Metric(caption: "Stored",
                               value: Formatting.number(session.totals.measuredBatteryWattHours, decimals: 2),
                               unit: "Wh", tint: .mwBattery, size: 21)
                        Metric(caption: "Gained", value: "+\(session.gainedPercent)", unit: "%", size: 21)
                    }
                    if !session.samples.isEmpty {
                        SessionPowerChart(samples: session.samples, height: 110)
                    }
                }
            }
        }
    }
}

private struct SessionsSummaryPanel: View {
    let summary: SessionSummary

    var body: some View {
        Panel("All sessions", systemImage: "sum", trailing: Text(verbatim: "\(summary.count)")) {
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Delivered", value: Formatting.number(summary.deliveredWattHours, decimals: 1),
                       unit: "Wh", tint: .mwAccent, size: 21)
                Metric(caption: "Stored", value: Formatting.number(summary.storedWattHours, decimals: 1),
                       unit: "Wh", tint: .mwBattery, size: 21)
                Metric(caption: "Cell share", value: Formatting.number(summary.cellSharePercent, decimals: 0),
                       unit: "%", tint: .mwLoss, size: 21)
            }
        }
    }
}

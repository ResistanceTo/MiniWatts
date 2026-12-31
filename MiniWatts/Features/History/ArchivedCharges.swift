import SwiftUI

/// The recorded charges that began on an archived day.
///
/// Keep session observations out of the chart and report views: a charge that is saved
/// should not rebuild the daily series or manufacture a session for a missed day.
struct ArchivedCharges: View {
    let day: BatteryDay
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let sessions = monitor.history.sessions.filter { Calendar.current.isDate($0.start, inSameDayAs: day.date) }
        VStack(alignment: .leading, spacing: 10) {
            if sessions.isEmpty {
                Panel("Charges on this date", systemImage: "bolt") {
                    EmptyNote(text: "No saved charge started on this date. Daily levels alone cannot reconstruct a charge.")
                }
            } else {
                Text("Charges on this date").mwCaption()
                ForEach(sessions) { SessionLink(session: $0) }
            }
        }
    }
}

import SwiftUI

/// How the last import went, and, while the archive is empty, how to get a log at all.
struct ArchiveImportPanel: View {
    @Binding var choosesFiles: Bool
    @Environment(BatteryArchive.self) private var archive

    var body: some View {
        Panel("Analytics files", systemImage: "doc.text.magnifyingglass") {
            if archive.isBusy {
                ProgressView("Reading logs…")
            } else if let error = archive.errorMessage {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.footnote)
            } else if let summary = archive.summary {
                Text(verbatim: summary.message).font(.subheadline.weight(.medium)).monospacedDigit()
                ForEach(summary.reasons, id: \.self) { reason in
                    Text(verbatim: reason).font(.footnote).foregroundStyle(Color.mwMuted)
                }
                if archive.lastImportWasShared { SharedImportNote() }
            }
            if archive.days.isEmpty { instructions }
        }
    }

    @ViewBuilder
    private var instructions: some View {
        Text("See cycle count, full charge capacity and daily battery levels from your own iOS analytics reports.")
            .font(.subheadline)
        VStack(alignment: .leading, spacing: 6) {
            Text("1. In Settings → Privacy & Security → Analytics & Improvements, turn on Share iPhone Analytics (its name varies by device). Without it iOS usually writes no Analytics-… files. It also sends diagnostic and usage data to Apple.")
            Text("2. Wait at least a day, then open Analytics Data (View Analytics Logs on newer iOS) on the same page and search for “Analytics-”. Some devices may still have none. Crash and resource reports with other names hold no battery readings.")
            Text("3. Open the file and share it with MiniWatts. The share sheet passes on one file at a time: for several, save them to Files and select them here.")
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        EmptyNote(text: "Only the report date, time and supported battery readings are saved locally. Choose logs from this device only.",
                  systemImage: "lock.shield")
        Button { choosesFiles = true } label: {
            Label("Import logs", systemImage: "square.and.arrow.down")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(archive.isBusy)
    }
}

/// Seven logs shared at once arrive as one, and the other six would go missing unexplained.
struct SharedImportNote: View {
    var body: some View {
        EmptyNote(text: "The share sheet passes on one file at a time, even with several selected. For the rest, save them to Files and use Import logs.")
    }
}

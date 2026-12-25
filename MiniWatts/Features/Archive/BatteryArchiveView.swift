import SwiftUI
import UniformTypeIdentifiers

struct BatteryArchiveView: View {
    let header: AnyView
    @Environment(BatteryArchive.self) private var archive
    @State private var showingFiles = false
    @State private var deletion: Deletion?

    private enum Deletion {
        case day(String)
        case all
    }

    var body: some View {
        PanelScroll(header: header) {
            VStack(spacing: 14) {
                if let day = archive.selected {
                    dayPanel(day)
                }
                if archive.days.isEmpty || (archive.summary?.skipped ?? 0) > 0 || archive.isBusy || archive.errorMessage != nil {
                    importPanel
                }
            }
            if let day = archive.selected {
                BatteryTrends(days: archive.days, selected: day)
                BatteryDetails(day: day)
                ArchivedCharges(day: day)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Import logs", systemImage: "square.and.arrow.down") { showingFiles = true }
                    .disabled(archive.isBusy)
                if let day = archive.selected {
                    Menu {
                        ShareLink(item: BatteryCSV(days: archive.days), preview: SharePreview("MiniWatts-Battery.csv")) {
                            Label("Export battery data as CSV", systemImage: "square.and.arrow.up")
                        }
                        Button("Delete this day", systemImage: "calendar.badge.minus", role: .destructive) {
                            deletion = .day(day.id)
                        }
                        Button("Clear battery archive", systemImage: "trash", role: .destructive) {
                            deletion = .all
                        }
                    } label: {
                        Label("Manage battery archive", systemImage: "ellipsis.circle")
                    }
                    .disabled(archive.isBusy)
                }
            }
        }
        .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await archive.ingest(urls.map { .file($0) }) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    archive.errorMessage = String(localized: "Could not read a file. Save it to Files and try again.")
                }
            }
        }
        .confirmationDialog("Delete imported battery data?",
                            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            titleVisibility: .visible, presenting: deletion) { target in
            switch target {
            case .day(let key):
                Button("Delete \(key)", role: .destructive) { Task { await archive.remove(day: key) } }
            case .all:
                Button("Clear battery archive", role: .destructive) { Task { await archive.remove(day: nil) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your charge sessions and original files will be kept.")
        }
    }

    private var importPanel: some View {
        Panel("Analytics files", systemImage: "doc.text.magnifyingglass") {
            if archive.isBusy {
                ProgressView("Reading logs…")
            } else if let error = archive.errorMessage {
                Label { Text(error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.footnote)
            } else if let result = archive.summary {
                Text(result.message).font(.subheadline.weight(.medium)).monospacedDigit()
                ForEach(result.reasons, id: \.self) { reason in
                    Text(reason).font(.footnote).foregroundStyle(Color.mwMuted)
                }
                if archive.lastImportWasShared { sharedNote }
            }
            if archive.days.isEmpty {
                Text("See cycle count, full charge capacity and daily battery levels from your own iOS analytics reports.")
                    .font(.subheadline)
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. In Settings → Privacy & Security → Analytics & Improvements, turn on Share iPhone Analytics (its name varies by device). Without it iOS usually writes no Analytics-… files. It also sends diagnostic and usage data to Apple.")
                    Text("2. Wait at least a day, then open Analytics Data (View Analytics Logs on newer iOS) on the same page and search for “Analytics-”. Some devices may still have none. Crash and resource reports with other names hold no battery readings.")
                    Text("3. Open the file and share it with MiniWatts. The share sheet passes on one file at a time: for several, save them to Files and select them here.")
                }
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                EmptyNote(text: "Only the report date, time and supported battery readings are saved locally. Choose logs from this device only.", systemImage: "lock.shield")
                Button { showingFiles = true } label: {
                    Label("Import logs", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(archive.isBusy)
            }
        }
    }

    private var sharedNote: some View {
        EmptyNote(text: "The share sheet passes on one file at a time, even with several selected. For the rest, save them to Files and use Import logs.")
    }

    private func dayPanel(_ day: BatteryDay) -> some View {
        @Bindable var archive = archive
        let count = archive.days.count
        return Panel("iOS analytics", systemImage: "battery.100", trailing: count == 1 ? Text("1 day") : Text("\(count) days")) {
            HStack(spacing: 4) {
                Picker("Day covered", selection: $archive.chosenID) {
                    ForEach(archive.days) { item in
                        Text(verbatim: item.id).tag(item.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)
                .tint(.mwBattery)
                Spacer(minLength: 0)
                let index = archive.days.firstIndex { $0.id == day.id } ?? 0
                Button {
                    if archive.days.indices.contains(index + 1) { archive.selectedID = archive.days[index + 1].id }
                } label: {
                    Label("Earlier report", systemImage: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(index + 1 >= archive.days.count)
                Button {
                    if archive.days.indices.contains(index - 1) { archive.selectedID = archive.days[index - 1].id }
                } label: {
                    Label("Later report", systemImage: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(index == 0)
            }
            .labelStyle(.iconOnly)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                Metric(caption: "Full charge", value: day.capacity?.formatted() ?? "—", unit: "mAh", tint: .mwBattery, size: 21)
                Metric(caption: "Cycle count", value: day.cycles?.formatted() ?? "—", size: 21)
                Metric(caption: "Maximum capacity", value: day.maximumPercent?.formatted() ?? "—", unit: "%", size: 21)
                Metric(caption: "Weighted Ra", value: day.resistance?.formatted() ?? "—", unit: "mΩ", tint: .mwAccent, size: 21)
            }
            if let levels = day.levelRange {
                Divider()
                DetailRow(label: "Daily battery range", value: "\(levels.lowerBound.formatted())% – \(levels.upperBound.formatted())%")
            }
            EmptyNote(text: "Dated by the day the log covers, usually the day before the one in its filename.")
            if let result = archive.summary, result.skipped == 0, !archive.isBusy, archive.errorMessage == nil {
                Label { Text(result.message) } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mwBattery)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.mwMuted)
                if archive.lastImportWasShared { sharedNote }
            }
        }
    }
}

/// Keep session observations out of the chart and report views. A live tick
/// should not rebuild the daily series or manufacture a session for a missed day.
private struct ArchivedCharges: View {
    @Environment(PowerMonitor.self) private var monitor
    let day: BatteryDay

    var body: some View {
        let sessions = monitor.sessions.filter { Calendar.current.isDate($0.start, inSameDayAs: day.date) }
        VStack(alignment: .leading, spacing: 10) {
            if sessions.isEmpty {
                Panel("Charges on this date", systemImage: "bolt") {
                    EmptyNote(text: "No saved charge started on this date. Daily levels alone cannot reconstruct a charge.")
                }
            } else {
                Text("Charges on this date").mwCaption()
                ForEach(sessions) { session in
                    NavigationLink { SessionDetailView(session: session) } label: { SessionRow(session: session) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

private nonisolated struct BatteryCSV: Transferable {
    let days: [BatteryDay]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in
            let keys = Set(export.days.flatMap { $0.values.keys }).sorted()
            var text = (["Date"] + keys).joined(separator: ",") + "\r\n"
            for day in export.days.reversed() {
                text += day.id + "," + keys.map { key in
                    day.values[key].map { String($0) } ?? ""
                }.joined(separator: ",") + "\r\n"
            }
            return Data(text.utf8)
        }
        .suggestedFileName("MiniWatts-Battery.csv")
    }
}

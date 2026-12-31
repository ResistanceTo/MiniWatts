import SwiftUI
import UniformTypeIdentifiers

/// The analytics logs that were imported, a day at a time.
struct BatteryArchiveView: View {
    @Binding var showsArchive: Bool
    @Environment(BatteryArchive.self) private var archive
    @State private var choosesFiles = false
    @State private var deletion: Deletion?

    private enum Deletion {
        case day(String)
        case all
    }

    var body: some View {
        PanelScroll {
            // One panel to the layout, so that the import notes stay under the day.
            VStack(spacing: 14) {
                if let day = archive.selected { ArchiveDayPanel(day: day) }
                if showsImportPanel { ArchiveImportPanel(choosesFiles: $choosesFiles) }
            }
            if let day = archive.selected {
                BatteryTrends(days: archive.days, selected: day)
                BatteryDetails(day: day)
                ArchivedCharges(day: day)
            }
        } header: {
            HistorySectionPicker(showsArchive: $showsArchive)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Import logs", systemImage: "square.and.arrow.down") { choosesFiles = true }
                    .disabled(archive.isBusy)
                if let day = archive.selected {
                    menu(for: day)
                        .disabled(archive.isBusy)
                }
            }
        }
        .fileImporter(isPresented: $choosesFiles, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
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

    private var showsImportPanel: Bool {
        archive.days.isEmpty || (archive.summary?.skipped ?? 0) > 0 || archive.isBusy || archive.errorMessage != nil
    }

    private func menu(for day: BatteryDay) -> some View {
        Menu {
            ShareLink(item: BatteryCSV(days: archive.days), preview: SharePreview(BatteryCSV.filename)) {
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
    }
}

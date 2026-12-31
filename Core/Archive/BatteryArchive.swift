import Foundation
import Observation

/// Shared with the app's Shortcuts action, including a background launch.
@Observable
final class BatteryArchive {
    private let store: BatteryArchiveStore
    private var revision = -1
    private var operations = 0
    private(set) var days: [BatteryDay] = []
    private(set) var summary: ImportSummary?
    /// The last import came from the share sheet, which opens one file however many
    /// were selected. The page says so, or the others would go missing unexplained.
    private(set) var lastImportWasShared = false
    var errorMessage: String?
    var selectedID: String? {
        didSet { if selectedID != oldValue { summary = nil } }
    }

    init(store: BatteryArchiveStore = BatteryArchiveStore(model: DeviceModel.identifier)) {
        self.store = store
    }

    var isBusy: Bool { operations > 0 }
    var selected: BatteryDay? { days.first { $0.id == selectedID } ?? days.first }
    var chosenID: String {
        get { selected?.id ?? "" }
        set { selectedID = newValue }
    }

    func load() async {
        guard revision < 0 else { return }
        do {
            apply(try await store.load())
        } catch {
            errorMessage = String(localized: "The battery archive could not be read. The original file was left untouched.")
        }
    }

    @discardableResult
    func ingest(_ inputs: [BatteryLogInput], shared: Bool = false) async -> ImportSummary? {
        operations += 1
        defer { operations -= 1 }
        do {
            let (result, report) = try await store.ingest(inputs)
            if result.revision >= revision {
                apply(result)
                if let day = report.importedDay { selectedID = day }
                summary = report
                lastImportWasShared = shared
            }
            return report
        } catch {
            if !(error is CancellationError) {
                errorMessage = String(localized: "Could not update the battery archive. No changes were saved.")
            }
            return nil
        }
    }

    func remove(day: String?) async {
        operations += 1
        defer { operations -= 1 }
        do {
            let result = try await store.remove(day)
            guard result.revision >= revision else { return }
            apply(result)
            selectedID = nil
            summary = nil
        } catch {
            errorMessage = String(localized: "Could not update the battery archive. No changes were saved.")
        }
    }

    private func apply(_ result: BatteryArchiveStore.Snapshot) {
        guard result.revision >= revision else { return }
        days = result.days
        revision = result.revision
        errorMessage = result.replacedUnreadable
            ? String(localized: "The battery archive could not be read, so a new one was started. The old file was kept as a backup.")
            : nil
    }
}

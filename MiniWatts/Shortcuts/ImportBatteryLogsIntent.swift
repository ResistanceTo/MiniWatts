import AppIntents
import Foundation

private nonisolated struct ArchiveNotSaved: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "Could not update the battery archive. No changes were saved."
    }
}

struct ImportBatteryLogsIntent: AppIntent {
    nonisolated static var title: LocalizedStringResource { "Import Battery Logs" }
    nonisolated static var description: IntentDescription? {
        IntentDescription("Add battery readings from selected Analytics files to the local battery archive.")
    }

    @Parameter(title: "Analytics files")
    var files: [IntentFile]

    @Dependency private var archive: BatteryArchive

    nonisolated func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let inputs = files.map { file in
            BatteryLogInput { model in
                if let url = file.fileURL {
                    return try AnalyticsLog.read(url, filename: file.filename, model: model)
                }
                return try AnalyticsLog.parse(file.data, filename: file.filename, model: model)
            }
        }
        guard let report = await archive.ingest(inputs) else {
            // A file that cannot be used is counted as skipped, so this is the archive
            // itself. Asking for the files again would not help, and would leave an
            // unattended automation waiting at a prompt.
            throw ArchiveNotSaved()
        }
        return .result(value: ([report.message] + report.reasons).joined(separator: "\n"))
    }
}

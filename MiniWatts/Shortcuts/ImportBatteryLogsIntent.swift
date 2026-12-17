import AppIntents
import Foundation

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
            throw $files.needsValueError("Could not update the battery archive. Check the files and try again.")
        }
        return .result(value: ([report.message] + report.reasons).joined(separator: "\n"))
    }
}

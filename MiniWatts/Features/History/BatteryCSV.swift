import CoreTransferable
import UniformTypeIdentifiers

/// The archive as a spreadsheet: a row a day, oldest first, a column for every field any of
/// them has.
nonisolated struct BatteryCSV: Transferable {
    static let filename = "MiniWatts-Battery.csv"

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
        .suggestedFileName(filename)
    }
}

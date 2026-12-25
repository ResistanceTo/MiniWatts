// Run from the checkout on macOS with Xcode 26 or later:
// xcrun swiftc -swift-version 6 -default-isolation MainActor MiniWatts/Core/Archive/*.swift Tests/BatteryArchiveTests.swift -o /tmp/test-archive && /tmp/test-archive
import Foundation

@main
struct BatteryArchiveTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "archive.json")
        let store = BatteryArchiveStore(url: file, model: "iPhone18,4")

        func input(_ text: String, _ filename: String = "renamed.txt") throws -> BatteryLogInput {
            let url = directory.appending(path: filename)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return .file(url)
        }
        let split = try input("""
        {"timestamp":"2024-02-29 00:05:06.00 +0800","product":"iPhone18,4","serial":"SECRET"}
        {"message":{"last_value_NominalChargeCapacity":4000,"last_value_DesignCapacity":4500}}
        not json
        {"message":{"last_value_CycleCount":100,"last_value_BatterySerialChanged":0,"last_value_SerialNumber":9876543}}
        {"message":{"last_value_MaximumFCC":4200,"last_value_WeightedRa":41,"last_value_RaTable_1":44,"last_value_RaTable_15":1000}}
        {"message":{"last_value_DailyMinSoc":0,"last_value_DailyMaxSoc":86,"last_value_SafetyEvent0":0,"last_value_MaximumCapacityPercent":101}}
        """)
        let previous = try input(#"{"last_value_CycleCount":0,"last_value_NominalChargeCapacity":"4020","last_value_DailyMaxSoc":110,"last_value_DesignCapacity":true}"#,
                                 "Analytics-2024-02-28-120001.ips.ca.synced")
        let invalid = try input(#"{"message":{"last_value_CycleCount":3}}"#, "Analytics-2024-02-30.ips")
        let noise = try input(#"{"last_value_BatterySerialNumber":123,"last_value_CycleCount":-1}"#, "Analytics-2024-02-01.ips")
        let foreign = try input(#"{"model":"iPad13,4","last_value_CycleCount":12}"#, "Analytics-2024-02-01-090000.ips")
        let missing = BatteryLogInput.file(directory.appending(path: "missing.ips"))
        let (first, summary) = try await store.ingest([split, previous, split, invalid, noise, foreign, missing])
        precondition(first.days.map(\.id) == ["2024-02-29", "2024-02-28"])
        precondition(summary.added == 2 && summary.unchanged == 1 && summary.skipped == 4)
        precondition(summary.failures == [.noBattery: 1, .noDate: 1, .otherModel: 1, .unreadable: 1])
        let day = first.days[0]
        precondition(day.cycles == 100 && day.resistance == 41 && day.maximumPercent == 101)
        precondition(day.capacityPercent(relativeTo: "DesignCapacity")?.rounded() == 89)
        precondition(day.capacityPercent(relativeTo: "MaximumFCC")?.rounded() == 95)
        precondition(day.levelRange == 0...86 && day.safetyCounters == [0] && day.raIndices == [1,15])
        precondition(first.days[1].values == ["CycleCount": 0, "NominalChargeCapacity": 4020])
        let saved = try String(contentsOf: file, encoding: .utf8)
        precondition(!saved.contains("SECRET") && !saved.contains("9876543") && !saved.contains("renamed"))
        let late = try input(#"{"message":{"last_value_CycleCount":101,"last_value_DailyMinSoc":12}}"#,
                             "Analytics-2024-02-29-150000.ips")
        let early = try input(#"{"last_value_CycleCount":99,"last_value_QmaxCell0":4400}"#,
                              "Analytics-2024-02-29-000000.ips")
        let (second, updated) = try await store.ingest([late, early])
        precondition(updated.updated == 1 && second.days[0].cycles == 101)
        precondition(second.days[0].levelRange == 12...86 && second.days[0].values["QmaxCell0"] == 4400)
        let reopened = BatteryArchiveStore(url: file, model: "iPhone18,4")
        let (third, same) = try await reopened.ingest([early, late, split])
        precondition(same.unchanged == 3 && third.days == second.days)
        let removed = try await reopened.remove("2024-02-29")
        precondition(removed.days == [first.days[1]])
        let empty = try await reopened.remove(nil)
        precondition(empty.days.isEmpty && FileManager.default.fileExists(atPath: directory.appending(path: "renamed.txt").path))

        try Data("broken".utf8).write(to: file)
        let recovering = BatteryArchiveStore(url: file, model: "unknown")
        let (recovered, added) = try await recovering.ingest([previous])
        precondition(recovered.replacedUnreadable && added.added == 1 && recovered.days.map(\.id) == ["2024-02-28"])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("archive.corrupt-") }
        precondition(backups.count == 1)
        let damaged = try Data(contentsOf: backups[0])
        precondition(damaged == Data("broken".utf8))
        let afterwards = try await recovering.load()
        precondition(!afterwards.replacedUnreadable && afterwards.days == recovered.days)

        // A field this build no longer accepts costs that field, not the archive.
        try Data(#"{"2024-03-01":{"id":"2024-03-01","values":{"CycleCount":7,"Retired":1,"DailyMaxSoc":400},"times":{"CycleCount":0,"Retired":0,"DailyMaxSoc":0}},"2024-03-02":{"id":"2024-03-02","values":{"Retired":1},"times":{"Retired":0}}}"#.utf8).write(to: file)
        let trimmed = try await BatteryArchiveStore(url: file, model: "unknown").load()
        precondition(trimmed.days.map(\.values) == [["CycleCount": 7]] && !trimmed.replacedUnreadable)

        // Not readable is not the same as damaged: leave it where it is.
        let blocked = directory.appending(path: "blocked.json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        do {
            _ = try await BatteryArchiveStore(url: blocked, model: "unknown").ingest([previous])
            preconditionFailure("Replaced an archive that could not be read")
        } catch is CocoaError {}
        precondition(FileManager.default.fileExists(atPath: blocked.path))
        let filler = String(repeating: #"{"name":"OtherEvent","message":{"last_value_ignored":2}}"# + "\n", count: 10_000)
        let lateLine = try AnalyticsLog.parse(Data((filler + """
        {"name":"Battery","message":{"last_value_CycleCount":13,"last_value_MaximumTemperature":422,"last_value_BatterySerialChanged":false}}
        {"name":"Camera","message":{"last_value_MaximumTemperature":687}}
        {"name":"Battery","message":{"last_value_DailyMinSoc":90,"last_value_DailyMaxSoc":20}}
        """).utf8), filename: "Analytics-2026-01-02-010203.ips", model: "unknown")
        precondition(lateLine.cycles == 13 && lateLine.values["MaximumTemperature"] == 422)
        precondition(lateLine.values["BatterySerialChanged"] == 0 && lateLine.levelRange == nil)
        let memory = try AnalyticsLog.parse(Data("""
        [
          {"timestamp":"2025-01-01T00:15:00+08:00"},
          {"message":{"last_value_MaximumCapacityPercent":91.5}}
        ]
        """.utf8), filename: "renamed", model: "unknown")
        precondition(memory.id == "2025-01-01" && memory.maximumPercent == 91.5)

        // The day a report covers, not the day its file was written.
        func report(_ written: String, start: String, _ fields: String) throws -> BatteryDay {
            try AnalyticsLog.parse(Data("""
            {"timestamp":"\(written)"}
            {"_marker":"<metadata>","startTimestamp":"\(start)"}
            {"name":"Battery","message":{\(fields)}}
            """.utf8), filename: "Analytics-\(written.prefix(10))-000000.ips", model: "unknown")
        }
        let cycles = #""last_value_CycleCount":20"#
        let east = try report("2025-03-01 08:00:00.00 +0800", start: "2025-02-28T00:00:00Z", cycles)
        let west = try report("2025-02-28 16:00:00.00 -0800", start: "2025-02-28T00:00:00Z", cycles)
        let weekly = try report("2025-03-01 08:00:00.00 +0800", start: "2025-02-22T00:00:00Z", cycles)
        let garbled = try report("2025-03-01 08:00:00.00 +0800", start: "yesterday", cycles)
        precondition(east.id == "2025-02-28" && west.id == "2025-02-28")
        precondition(weekly.id == "2025-03-01" && garbled.id == "2025-03-01")
        // Written the next morning, so later than anything stamped on the day itself.
        let evening = BatteryDay(id: "2025-02-28", time: 80_000, values: ["CycleCount": 19])
        precondition(evening.merging(east).cycles == 20 && east.merging(evening).cycles == 20)

        // One byte: past 255 cycles a small count can mean two different cycles.
        func lastQmax(_ last: Double, at cycles: Double) -> Int? {
            BatteryDay(id: "2025-02-28", time: 0, values: ["CycleCount": cycles, "CycleCountLastQmax": last]).lastQmaxCycle
        }
        precondition(lastQmax(40, at: 200) == 40 && lastQmax(200, at: 260) == 200 && lastQmax(300, at: 600) == 300)
        precondition(lastQmax(4, at: 260) == nil && lastQmax(4, at: 600) == nil && lastQmax(90, at: 80) == nil)
        print("Battery archive tests passed")
    }
}

import Foundation
import Testing

@Suite("Battery archive")
struct BatteryArchiveTests {
    private let directory: TemporaryDirectory
    private let file: URL
    private let store: BatteryArchiveStore

    init() throws {
        directory = try TemporaryDirectory()
        file = directory.file("archive.json")
        store = BatteryArchiveStore(url: file, model: "iPhone18,4")
    }

    private func input(_ text: String, _ filename: String = "renamed.txt") throws -> BatteryLogInput {
        try directory.write(text, to: filename)
        return .file(directory.file(filename))
    }

    /// One report over several lines, dated by its header and named after nothing.
    private func leapDay() throws -> BatteryLogInput {
        try input("""
        {"timestamp":"2024-02-29 00:05:06.00 +0800","product":"iPhone18,4","serial":"SECRET"}
        {"message":{"last_value_NominalChargeCapacity":4000,"last_value_DesignCapacity":4500}}
        not json
        {"message":{"last_value_CycleCount":100,"last_value_BatterySerialChanged":0,"last_value_SerialNumber":9876543}}
        {"message":{"last_value_MaximumFCC":4200,"last_value_WeightedRa":41,"last_value_RaTable_1":44,"last_value_RaTable_15":1000}}
        {"message":{"last_value_DailyMinSoc":0,"last_value_DailyMaxSoc":86,"last_value_SafetyEvent0":0,"last_value_MaximumCapacityPercent":101}}
        """)
    }

    /// The day before, dated by its filename, with a level and a capacity that are neither.
    private func dayBefore() throws -> BatteryLogInput {
        try input(#"{"last_value_CycleCount":0,"last_value_NominalChargeCapacity":"4020","last_value_DailyMaxSoc":110,"last_value_DesignCapacity":true}"#,
                  "Analytics-2024-02-28-120001.ips.ca.synced")
    }

    private func archivedDays() async throws -> [BatteryDay] { try await store.ingest([leapDay(), dayBefore()]).0.days }

    @Test("Every file is counted as added, unchanged or skipped, and skipped for a reason")
    func countsFiles() async throws {
        let split = try leapDay()
        let invalid = try input(#"{"message":{"last_value_CycleCount":3}}"#, "Analytics-2024-02-30.ips")
        let noise = try input(#"{"last_value_BatterySerialNumber":123,"last_value_CycleCount":-1}"#, "Analytics-2024-02-01.ips")
        let foreign = try input(#"{"model":"iPad13,4","last_value_CycleCount":12}"#, "Analytics-2024-02-01-090000.ips")
        let missing = BatteryLogInput.file(directory.file("missing.ips"))
        let (snapshot, summary) = try await store.ingest([split, dayBefore(), split, invalid, noise, foreign, missing])
        #expect(snapshot.days.map(\.id) == ["2024-02-29", "2024-02-28"])
        #expect(summary.added == 2 && summary.unchanged == 1 && summary.skipped == 4)
        #expect(summary.failures == [.noBattery: 1, .noDate: 1, .otherModel: 1, .unreadable: 1])
    }

    @Test("A day has every field its lines carried, and no value that cannot be one")
    func readsFields() async throws {
        let days = try await archivedDays()
        let day = try #require(days.first)
        #expect(day.cycles == 100 && day.resistance == 41 && day.maximumPercent == 101)
        #expect(day.capacityPercent(relativeTo: "DesignCapacity")?.rounded() == 89)
        #expect(day.capacityPercent(relativeTo: "MaximumFCC")?.rounded() == 95)
        #expect(day.levelRange == 0...86)
        #expect(day.safetyCounters == [0])
        #expect(day.raIndices == [1, 15])
        #expect(days.last?.values == ["CycleCount": 0, "NominalChargeCapacity": 4020])
    }

    @Test("Neither a serial number nor a filename is stored")
    func storesNothingPersonal() async throws {
        _ = try await archivedDays()
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.contains("NominalChargeCapacity"))
        #expect(!saved.contains("SECRET") && !saved.contains("9876543") && !saved.contains("renamed"))
    }

    @Test("Of two reports on one day the later wins field by field, whatever order they come in")
    func mergesByTime() async throws {
        let split = try leapDay()
        _ = try await store.ingest([split])
        let late = try input(#"{"message":{"last_value_CycleCount":101,"last_value_DailyMinSoc":12}}"#, "Analytics-2024-02-29-150000.ips")
        let early = try input(#"{"last_value_CycleCount":99,"last_value_QmaxCell0":4400}"#, "Analytics-2024-02-29-000000.ips")
        let (merged, summary) = try await store.ingest([late, early])
        #expect(summary.updated == 1)
        #expect(merged.days[0].cycles == 101)
        #expect(merged.days[0].levelRange == 12...86)
        #expect(merged.days[0].values["QmaxCell0"] == 4400)

        // The same files again, in another launch, change nothing.
        let reopened = BatteryArchiveStore(url: file, model: "iPhone18,4")
        let (again, same) = try await reopened.ingest([early, late, split])
        #expect(same.unchanged == 3)
        #expect(again.days == merged.days)
    }

    @Test("Removing a day, or all of them, leaves the imported files alone")
    func removesDays() async throws {
        let days = try await archivedDays()
        #expect(try await store.remove("2024-02-29").days == [days[1]])
        #expect(try await store.remove(nil).days.isEmpty)
        #expect(directory.exists("renamed.txt"))
    }

    @Test("A damaged archive is moved aside, said so once, and replaced")
    func replacesDamagedArchive() async throws {
        try directory.write("broken", to: "archive.json")
        let store = BatteryArchiveStore(url: file, model: "unknown")
        let (recovered, summary) = try await store.ingest([dayBefore()])
        #expect(recovered.replacedUnreadable)
        #expect(summary.added == 1)
        #expect(recovered.days.map(\.id) == ["2024-02-28"])
        let backups = try directory.files(startingWith: "archive.corrupt-")
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: #require(backups.first)) == Data("broken".utf8))
        let afterwards = try await store.load()
        #expect(!afterwards.replacedUnreadable)
        #expect(afterwards.days == recovered.days)
    }

    @Test("A field this build no longer accepts costs that field, not the archive")
    func dropsRetiredFields() async throws {
        try directory.write(#"""
        {"2024-03-01":{"id":"2024-03-01","values":{"CycleCount":7,"Retired":1,"DailyMaxSoc":400},"times":{"CycleCount":0,"Retired":0,"DailyMaxSoc":0}},
         "2024-03-02":{"id":"2024-03-02","values":{"Retired":1},"times":{"Retired":0}}}
        """#, to: "archive.json")
        let trimmed = try await BatteryArchiveStore(url: file, model: "unknown").load()
        #expect(trimmed.days.map(\.values) == [["CycleCount": 7]])
        #expect(!trimmed.replacedUnreadable)
    }

    @Test("Not readable is not the same as damaged: it is left where it is")
    func leavesUnreadableArchive() async throws {
        let blocked = directory.file("blocked.json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let previous = try dayBefore()
        await #expect(throws: CocoaError.self) {
            try await BatteryArchiveStore(url: blocked, model: "unknown").ingest([previous])
        }
        #expect(directory.exists("blocked.json"))
        #expect(try directory.files(startingWith: "blocked").count == 1)
    }
}

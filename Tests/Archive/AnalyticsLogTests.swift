import Foundation
import Testing

@Suite("Reading an analytics log")
struct AnalyticsLogTests {
    private func parse(_ text: String, filename: String = "renamed", model: String = "unknown") throws -> BatteryDay {
        try AnalyticsLog.parse(Data(text.utf8), filename: filename, model: model)
    }

    @Test("Battery lines are found behind ten thousand others, and the later of two wins")
    func findsLateLines() throws {
        let filler = String(repeating: #"{"name":"OtherEvent","message":{"last_value_ignored":2}}"# + "\n", count: 10_000)
        let day = try parse(filler + """
        {"name":"Battery","message":{"last_value_CycleCount":13,"last_value_MaximumTemperature":422,"last_value_BatterySerialChanged":false}}
        {"name":"Camera","message":{"last_value_MaximumTemperature":687}}
        {"name":"Battery","message":{"last_value_DailyMinSoc":90,"last_value_DailyMaxSoc":20}}
        """, filename: "Analytics-2026-01-02-010203.ips")
        #expect(day.id == "2026-01-02")
        #expect(day.cycles == 13)
        // The camera's temperature is not the battery's.
        #expect(day.values["MaximumTemperature"] == 422)
        #expect(day.values["BatterySerialChanged"] == 0)
        // A lowest level above the highest is no range.
        #expect(day.levelRange == nil)
    }

    @Test("A pretty-printed array exported through Files is read as well")
    func readsArray() throws {
        let day = try parse("""
        [
          {"timestamp":"2025-01-01T00:15:00+08:00"},
          {"message":{"last_value_MaximumCapacityPercent":91.5}}
        ]
        """)
        #expect(day.id == "2025-01-01")
        #expect(day.maximumPercent == 91.5)
    }

    @Test("A daily report belongs to the day it covers, not the day its file was written", arguments: [
        // East of Greenwich midnight UTC is already the next day.
        ("2025-03-01 08:00:00.00 +0800", "2025-02-28T00:00:00Z", "2025-02-28"),
        ("2025-02-28 16:00:00.00 -0800", "2025-02-28T00:00:00Z", "2025-02-28"),
        // A report over a week keeps its own date, and so does one whose start says nothing.
        ("2025-03-01 08:00:00.00 +0800", "2025-02-22T00:00:00Z", "2025-03-01"),
        ("2025-03-01 08:00:00.00 +0800", "yesterday", "2025-03-01"),
    ])
    func datesReport(written: String, start: String, day: String) throws {
        #expect(try report(written, start: start).id == day)
    }

    @Test("Written the next morning, it is later than anything stamped on the day itself")
    func ordersReport() throws {
        let morning = try report("2025-03-01 08:00:00.00 +0800", start: "2025-02-28T00:00:00Z")
        let evening = BatteryDay(id: "2025-02-28", time: 80_000, values: ["CycleCount": 19])
        #expect(evening.merging(morning).cycles == 20)
        #expect(morning.merging(evening).cycles == 20)
    }

    private func report(_ written: String, start: String) throws -> BatteryDay {
        try parse("""
        {"timestamp":"\(written)"}
        {"_marker":"<metadata>","startTimestamp":"\(start)"}
        {"name":"Battery","message":{"last_value_CycleCount":20}}
        """, filename: "Analytics-\(written.prefix(10))-000000.ips")
    }

    @Test("The cycle of the last Qmax update is one byte, and is given only where it can mean one cycle", arguments: [
        (40, 200, 40), (200, 260, 200), (300, 600, 300), (4, 260, nil), (4, 600, nil), (90, 80, nil),
    ] as [(Double, Double, Int?)])
    func readsQmaxCycle(last: Double, cycles: Double, expected: Int?) {
        #expect(BatteryDay(id: "2025-02-28", time: 0, values: ["CycleCount": cycles, "CycleCountLastQmax": last]).lastQmaxCycle == expected)
    }
}

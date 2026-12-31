import Foundation
import Testing

@Suite("Accessories in pieces")
struct DeviceGroupTests {
    private func device(_ id: String, name: String, group: String? = nil, percent: Int?, parts: Int = 0,
                        isCharging: Bool = false, isInternal: Bool = false) -> ExternalBatteryDevice {
        ExternalBatteryDevice(id: id, name: name, groupName: group, category: .unknown, vendor: nil, percent: percent, isCharging: isCharging,
                              isInternal: isInternal, isLowBattery: false, isApproximate: false, parts: parts, transport: nil, raw: [:])
    }

    @Test("The pieces of one pair are one group, headlined by the lowest of them")
    func groupsPieces() throws {
        let groups = DeviceGroup.grouping([
            device("a#4", name: "AirPods Pro", group: "AirPods Pro", percent: 80, parts: 4),
            device("a#2", name: "AirPods Pro", group: "AirPods Pro", percent: 35, parts: 2, isCharging: true),
            device("a#1", name: "AirPods Pro", group: "AirPods Pro", percent: 40, parts: 1),
        ])
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(group.entries.map(\.parts) == [1, 2, 4])
        #expect(group.percent == 35)
        #expect(group.isMultipart && group.isCharging && !group.isLowBattery)
    }

    @Test("The phone itself is not an accessory, and the rest go by name")
    func leavesOutPhone() {
        let groups = DeviceGroup.grouping([
            device("w", name: "Watch", percent: nil), device("p", name: "iPhone", percent: 60, isInternal: true),
            device("m", name: "MagSafe Battery", percent: 50),
        ])
        #expect(groups.map(\.lead.name) == ["MagSafe Battery", "Watch"])
        #expect(groups.map(\.percent) == [50, nil])
        #expect(groups.allSatisfy { !$0.isMultipart })
        #expect(DeviceGroup.grouping([]).isEmpty)
    }
}

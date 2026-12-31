import Foundation

/// One accessory, with every piece BatteryCenter reported for it.
///
/// BatteryCenter hands back a separate `BCBatteryDevice` for each piece of a multi-part
/// accessory — left earbud, right earbud, case — and the pieces share a `groupName`.
nonisolated struct DeviceGroup: Identifiable, Hashable, Sendable {
    let id: String
    /// In the order left, right, case. Never empty.
    let entries: [ExternalBatteryDevice]

    var lead: ExternalBatteryDevice { entries[0] }
    /// A pair of AirPods has a level per piece and none for the whole.
    var isMultipart: Bool { entries.count > 1 || lead.parts != 0 }
    var isCharging: Bool { entries.contains(where: \.isCharging) }
    var isLowBattery: Bool { entries.contains(where: \.isLowBattery) }
    /// The level to headline with: the lowest piece, which is the one that will
    /// run out first and the only one worth a single number.
    var percent: Int? { entries.compactMap(\.percent).min() }

    /// The accessories among `devices`, one group each, by name.
    static func grouping(_ devices: [ExternalBatteryDevice]) -> [DeviceGroup] {
        Dictionary(grouping: devices.filter { !$0.isInternal }) { $0.groupName ?? $0.id }
            .map { DeviceGroup(id: $0, entries: $1.sorted { $0.parts < $1.parts }) }
            .sorted { ($0.lead.name, $0.id) < ($1.lead.name, $1.id) }
    }
}

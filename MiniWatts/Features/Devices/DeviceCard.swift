import SwiftUI

/// One accessory, with a gauge for every piece BatteryCenter reported for it.
struct DeviceCard: View {
    let group: DeviceGroup

    var body: some View {
        Panel {
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: group.lead.symbol)
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Color.mwWireless)
                        .frame(width: 34)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: group.lead.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        details
                    }
                    Spacer()
                    LevelReadout(percent: group.percent, isApproximate: group.lead.isApproximate, size: 26)
                }
                if group.isMultipart {
                    HStack(spacing: 10) {
                        ForEach(group.entries) { PartGauge(entry: $0) }
                    }
                } else {
                    CapsuleBar(fraction: group.percent.map { Double($0) / 100 },
                               tint: .mwLevel(group.percent, normal: group.isCharging ? .mwBattery : .mwWireless),
                               height: 7, glows: group.isCharging)
                }
            }
        }
    }

    private var details: some View {
        HStack(spacing: 6) {
            Group {
                if let transport = group.lead.transport { Text(transport.title) }
                if let vendor = group.lead.vendor { Text(verbatim: vendor) }
            }
            .mwMono(size: 10)
            .foregroundStyle(Color.mwMuted)
            Group {
                if group.isCharging {
                    Label("charging", systemImage: "bolt.fill").foregroundStyle(Color.mwBattery)
                }
                if group.isLowBattery {
                    Label("low", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.mwDanger)
                }
            }
            .font(.system(size: 10, weight: .semibold))
        }
    }
}

/// One earbud, or the case.
private struct PartGauge: View {
    let entry: ExternalBatteryDevice

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                (entry.partTitle.map { Text($0) } ?? Text(verbatim: entry.name))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.mwMuted)
                    .lineLimit(1)
                if entry.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Color.mwBattery)
                        .accessibilityLabel("charging")
                }
            }
            Text(Formatting.percent(entry.percent.map(Double.init)))
                .mwReadout(size: 15)
                .foregroundStyle(entry.percent == nil ? Color.mwMuted : .primary)
            CapsuleBar(fraction: entry.percent.map { Double($0) / 100 }, tint: .mwLevel(entry.percent),
                       height: 4, glows: entry.isCharging)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(Color.mwMuted.opacity(0.07))
        )
        .accessibilityElement(children: .combine)
    }
}

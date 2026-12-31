import SwiftUI
import WidgetKit

struct BatteryWidget: Widget {
    private let kind = "org.zhaohe.MiniWatts.battery"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BatteryProvider()) { entry in
            BatteryWidgetView(entry: entry)
        }
        .configurationDisplayName("Charge power")
        .description("Charge power and level, read from the phone's own sensors.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct BatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let entry: BatteryEntry

    var body: some View {
        let palette = WidgetPalette(scheme)
        content(palette)
            .containerBackground(for: .widget) {
                switch family {
                case .systemSmall, .systemMedium:
                    LinearGradient(colors: [palette.canvasTop, palette.canvas],
                                   startPoint: .top, endPoint: .bottom)
                default:
                    Color.clear
                }
            }
    }

    @ViewBuilder
    private func content(_ palette: WidgetPalette) -> some View {
        switch family {
        case .accessoryCircular: CircularBatteryView(reading: entry.reading)
        case .accessoryRectangular: RectangularBatteryView(entry: entry)
        case .accessoryInline: InlineBatteryView(reading: entry.reading)
        case .systemMedium: MediumBatteryView(entry: entry, palette: palette)
        default: SmallBatteryView(entry: entry, palette: palette)
        }
    }
}

/// Says how old the numbers are, and where they came from. A widget can sit on the
/// Home Screen for an hour between refreshes; a power reading with no time on it
/// would read as current when it is not.
struct FreshnessLabel: View {
    let entry: BatteryEntry

    var body: some View {
        if let reading = entry.reading {
            if entry.isLive {
                Text("Updated \(Text(reading.date, style: .time))")
            } else {
                Text("From app \(Text(reading.date, style: .time))")
            }
        }
    }
}

#Preview(as: .systemSmall) {
    BatteryWidget()
} timeline: {
    BatteryEntry.preview
}

#Preview(as: .systemMedium) {
    BatteryWidget()
} timeline: {
    BatteryEntry.preview
}

#Preview(as: .accessoryRectangular) {
    BatteryWidget()
} timeline: {
    BatteryEntry.preview
}

import ActivityKit
import SwiftUI
import WidgetKit

struct ChargeLiveActivity: Widget {
    /// The island's corners cut into the outer few points of the top and bottom rows: the
    /// last letter of the status, and the End button, were clipped.
    private static let islandInset: CGFloat = 8

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargeActivityAttributes.self) { context in
            ChargeActivityLockScreenView(context: context)
        } dynamicIsland: { context in
            // The Dynamic Island is always dark.
            let palette = WidgetPalette(.dark)
            let state = context.state
            let reading = state.reading
            let tint = palette.tint(for: state.selectedMetric, in: state)
            let compactTint = context.isStale ? palette.muted : tint
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(verbatim: reading.percentText)
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: reading.symbolName)
                            .foregroundStyle(palette.tint(for: reading))
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(reading.statusTitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .padding(.trailing, Self.islandInset)
                }
                DynamicIslandExpandedRegion(.center) {
                    PrimaryMetricView(state: state,
                                      palette: palette,
                                      size: 28,
                                      isStale: context.isStale,
                                      inlineCaption: false)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        SecondaryMetrics(state: state, palette: palette)
                        LevelBar(percent: reading.percent,
                                 tint: palette.tint(for: reading),
                                 track: palette.track)
                        // The status is already in the top corner.
                        ActivityFootnote(context: context, palette: palette, showsStatus: false)
                    }
                    .padding(.horizontal, Self.islandInset)
                }
            } compactLeading: {
                Image(systemName: state.selectedMetric.symbolName)
                    .foregroundStyle(compactTint)
            } compactTrailing: {
                CompactMetricValue(state: state)
                    .foregroundStyle(compactTint)
            } minimal: {
                Image(systemName: state.selectedMetric.symbolName)
                    .foregroundStyle(compactTint)
            }
            .keylineTint(tint)
        }
    }
}

private struct ChargeActivityLockScreenView: View {
    @Environment(\.colorScheme) private var scheme
    let context: ActivityViewContext<ChargeActivityAttributes>

    var body: some View {
        let palette = WidgetPalette(scheme)
        let state = context.state
        let reading = state.reading
        // The Lock Screen gives an activity about 160 pt of height. Everything here has
        // to fit inside it, padding included, or the system clips the top and bottom.
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PrimaryMetricView(state: state, palette: palette, size: 34, isStale: context.isStale)
                Spacer(minLength: 8)
                Text(verbatim: reading.percentText)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            SecondaryMetrics(state: state, palette: palette)
                .opacity(context.isStale ? 0.55 : 1)
            LevelBar(percent: reading.percent,
                     tint: palette.tint(for: reading),
                     track: palette.track,
                     height: 6)
            ActivityFootnote(context: context, palette: palette)
        }
        .padding(16)
        .activitySystemActionForegroundColor(palette.tint(for: state.selectedMetric, in: state))
    }
}

private extension ChargeActivityContentState {
    static func preview(externalConnected: Bool) -> ChargeActivityContentState {
        var state = ChargeActivityContentState(PowerSnapshot(), selectedMetric: .chargingPower, temperatureUnit: .celsius)
        state.reading = ChargeReading(date: .now, percent: 72, externalConnected: externalConnected,
                                      isCharging: externalConnected, watts: externalConnected ? 18.4 : nil,
                                      source: externalConnected ? .charger : nil, batteryTemperature: 33.6)
        state.socTemperature = 39.2
        state.hottestTemperature = 41.3
        state.hottestSensorName = "PMU tdie1"
        return state
    }
}

#Preview("Lock Screen", as: .content,
         using: ChargeActivityAttributes(startedAt: .now.addingTimeInterval(-1_800))) {
    ChargeLiveActivity()
} contentStates: {
    ChargeActivityContentState.preview(externalConnected: true)
    ChargeActivityContentState.preview(externalConnected: false)
}

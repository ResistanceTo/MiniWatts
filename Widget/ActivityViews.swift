import AppIntents
import SwiftUI
import WidgetKit

/// The selected reading: symbol, number and a caption saying what it is. On the Lock
/// Screen the caption follows the number on the same line; the island's centre is
/// too narrow for that, so there it goes underneath.
struct PrimaryMetricView: View {
    let state: ChargeActivityContentState
    let palette: WidgetPalette
    let size: CGFloat
    let isStale: Bool
    var inlineCaption = true

    private var metric: LiveActivityMetric { state.selectedMetric }

    var body: some View {
        let layout = inlineCaption
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: metric.symbolName)
                    .font(.system(size: size * 0.5, weight: .bold))
                Text(verbatim: state.number(metric))
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(verbatim: metric.unit)
                    .font(.system(size: max(11, size * 0.42), weight: .medium, design: .rounded))
            }
            .foregroundStyle(isStale ? palette.muted : palette.tint(for: metric, in: state))
            .lineLimit(1)
            .layoutPriority(1)

            caption
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(metric.title))
        .accessibilityValue(Text(verbatim: state.spokenQuantity(metric)))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Where the power was measured, or which sensor is the hottest; the other two are
    /// their own explanation.
    @ViewBuilder
    private var caption: some View {
        if metric == .chargingPower {
            if let source = state.reading.source { Text(source.caption) }
        } else if metric == .hottestTemperature, let name = state.hottestSensorName {
            Text(verbatim: name).fontDesign(.monospaced)
        } else {
            Text(metric.title)
        }
    }
}

/// The three readings that are not the primary one, one line each. A cell of icon,
/// label and value stacked three high did not fit the Lock Screen's height, and
/// repeated the primary reading besides.
struct SecondaryMetrics: View {
    let state: ChargeActivityContentState
    let palette: WidgetPalette

    var body: some View {
        HStack(spacing: 10) {
            ForEach(LiveActivityMetric.allCases.filter { $0 != state.selectedMetric }) { metric in
                HStack(spacing: 4) {
                    Image(systemName: metric.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.tint(for: metric, in: state))
                    Text(metric.shortTitle)
                        .foregroundStyle(palette.muted)
                    Text(verbatim: state.quantity(metric))
                        .monospacedDigit()
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(metric.title))
                .accessibilityValue(Text(verbatim: state.spokenQuantity(metric)))
            }
        }
    }
}

/// The selected reading beside the island, in the longest form its slot has room for.
///
/// The slot is not the same width everywhere. A bar iPhone's island has room for
/// "35.1W"; the iPhone Duo's is a small pill — upright on the outer screen — whose
/// value slot is about 30 pt wide, where that string was cut to "3…". Nothing reports
/// the width, so the forms are offered longest first and the first that fits is drawn:
/// the unit goes first (the symbol beside it already says what is measured), then the
/// decimal. The last form shrinks rather than truncates.
struct CompactMetricValue: View {
    let state: ChargeActivityContentState

    var body: some View {
        let forms = state.compactForms(state.selectedMetric)
        ViewThatFits(in: .horizontal) {
            ForEach(forms.dropLast(), id: \.self) { Text(verbatim: $0) }
            Text(verbatim: forms.last ?? Formatting.placeholder)
                .minimumScaleFactor(0.7)
        }
        .font(.system(size: 14, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// Status and when the charge began — or, once the app has stopped updating, a plain
/// statement that the numbers above are paused. The temperatures are in the row above.
struct ActivityFootnote: View {
    let context: ActivityViewContext<ChargeActivityAttributes>
    let palette: WidgetPalette
    var showsStatus = true

    var body: some View {
        HStack(spacing: 6) {
            if context.isStale {
                Label("Paused — open MiniWatts to resume", systemImage: "pause.circle")
                    .foregroundStyle(palette.loss)
            } else if showsStatus {
                Text(context.state.reading.statusTitle)
            }
            Spacer(minLength: 6)
            // Dropped while paused: the line is too narrow for both, and the pause message
            // was the one being cut short. And once unplugged, when it would say how long
            // the phone has been on battery and mean how long ago the charge began.
            if !context.isStale, context.state.reading.externalConnected {
                Text("Since \(Text(context.state.chargeStart ?? context.attributes.startedAt, style: .time))")
            }
            // The one way to close the activity while MiniWatts is suspended or killed:
            // iOS wakes the app to perform the intent.
            Button(intent: EndChargeActivityIntent()) {
                Label("End", systemImage: "xmark")
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.track))
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

import Charts
import SwiftUI

/// Adapter power against battery power. The area is what comes in; the dashed line is what
/// reaches the cell.
private struct PowerCurves<X: Plottable & Strideable & Hashable & Sendable>: View where X.Stride == TimeInterval {
    let input: [RunPoint<X>]
    let battery: [RunPoint<X>]
    let axis: LocalizedStringResource
    let height: CGFloat
    var throttled: [ClosedRange<X>] = []

    /// A little over the highest value, so the curve does not touch the top.
    private var ceiling: Double {
        max((input.map(\.value).max() ?? 0) * 1.2, (battery.map(\.value).max() ?? 0) * 1.2, 5)
    }

    var body: some View {
        let ceiling = ceiling
        Chart {
            // Where iOS was thermally throttling, which is where the curve usually falls
            // off a cliff.
            ForEach(throttled, id: \.lowerBound) { range in
                RectangleMark(xStart: .value(String(localized: axis), range.lowerBound),
                              xEnd: .value(String(localized: axis), range.upperBound),
                              yStart: .value("Watts", 0), yEnd: .value("Watts", ceiling))
                    .foregroundStyle(Color.mwDanger.opacity(0.14))
            }
            runAreas(input, axis: axis, name: "From charger", color: .mwAccent, topOpacity: 0.45)
            runLines(input, axis: axis, name: "From charger", color: .mwAccent,
                     style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            runLines(battery, axis: axis, name: "Into battery", color: .mwBattery,
                     style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
        .chartYScale(domain: 0...ceiling)
        .mwValueAxis { "\(Int($0))W" }
        .chartLegend(.hidden)
        // The plot alone: with no labels along the bottom, "0W" hangs half below the chart.
        .chartPlotStyle { $0.clipped() }
        .frame(height: height)
    }
}

/// Rolling three-minute view of the power.
struct LivePowerChart: View {
    let window: LiveWindow

    var body: some View {
        PowerCurves(input: ChartSeries.runs(window.samples, gap: .live, x: \.date, value: \.inputWatts),
                    battery: ChartSeries.runs(window.samples, gap: .live, x: \.date, value: \.batteryWatts),
                    axis: "Time", height: 130)
            .chartXAxis(.hidden)
    }
}

/// Power over the length of a session, plotted against elapsed time.
struct SessionPowerChart: View {
    let samples: [ChargeSample]
    var height: CGFloat = 150

    var body: some View {
        PowerCurves(input: curve(\.inputWatts), battery: curve(\.batteryWatts), axis: "Elapsed", height: height,
                    // A lone throttled sample still gets a sliver to be seen by.
                    throttled: ChartSeries.throttledRanges(samples).map {
                        $0.lowerBound...max($0.upperBound, $0.lowerBound + SessionRecorder.sampleInterval)
                    })
            .mwElapsedAxis()
    }

    private func curve(_ value: (ChargeSample) -> Double?) -> [RunPoint<TimeInterval>] {
        ChartSeries.thinned(ChartSeries.runs(samples, gap: .unlikeItsNeighbours, x: \.offset, value: value))
    }
}

/// The shape of a charge, small enough for a list row.
struct SparklineView: View {
    let sparkline: Sparkline

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                let points = sparkline.points.map {
                    CGPoint(x: geometry.size.width * $0.x, y: geometry.size.height * (1 - $0.y))
                }
                guard points.count > 1 else { return }
                path.addLines(points)
            }
            .stroke(sparkline.isInput ? Color.mwAccent : .mwBattery,
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

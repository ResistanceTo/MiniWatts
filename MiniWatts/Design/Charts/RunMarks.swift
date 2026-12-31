import Charts
import SwiftUI

/// The runs of one quantity as broken lines: see `ChartSeries`. `name` is the series the
/// legend and VoiceOver give; later runs carry their number so that they stay apart.
@ChartContentBuilder
func runLines<X: Plottable & Hashable & Sendable>(_ points: [RunPoint<X>],
                                                  axis: LocalizedStringResource,
                                                  name: LocalizedStringResource,
                                                  color: Color,
                                                  style: StrokeStyle) -> some ChartContent {
    let axis = String(localized: axis)
    let name = String(localized: name)
    ForEach(points) { point in
        if point.isAlone {
            PointMark(x: .value(axis, point.x), y: .value(name, point.value))
                .symbolSize(style.lineWidth * style.lineWidth * 4)
                .foregroundStyle(color)
        } else {
            LineMark(x: .value(axis, point.x), y: .value(name, point.value),
                     series: .value("Series", point.run == 0 ? name : "\(name) \(point.run + 1)"))
                .foregroundStyle(color)
                .lineStyle(style)
                .interpolationMethod(.monotone)
        }
    }
}

/// The same runs as filled areas under the line.
@ChartContentBuilder
func runAreas<X: Plottable & Hashable & Sendable>(_ points: [RunPoint<X>],
                                                  axis: LocalizedStringResource,
                                                  name: LocalizedStringResource,
                                                  floor: Double = 0,
                                                  color: Color,
                                                  topOpacity: Double) -> some ChartContent {
    let axis = String(localized: axis)
    let name = String(localized: name)
    ForEach(points) { point in
        // Not stacked: these are stretches of one quantity, not parts of a whole.
        AreaMark(x: .value(axis, point.x), yStart: .value(name, floor), yEnd: .value(name, point.value),
                 series: .value("Series", point.run))
            .foregroundStyle(LinearGradient(colors: [color.opacity(topOpacity), color.opacity(0.02)],
                                            startPoint: .top, endPoint: .bottom))
            .interpolationMethod(.monotone)
    }
}

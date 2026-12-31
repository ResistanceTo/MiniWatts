import Charts
import SwiftUI

/// The axes every chart shares: a faint grid, and labels small enough to stay out of the
/// way of the curve.
extension View {
    /// Values down the right-hand side: about three of them, or exactly those given.
    @ViewBuilder
    func mwValueAxis(at values: [Double]? = nil, label: @escaping (Double) -> String) -> some View {
        if let values {
            chartYAxis { AxisMarks(position: .trailing, values: values) { mwValueMark($0, label) } }
        } else {
            chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { mwValueMark($0, label) } }
        }
    }

    /// Time since a session began, along the bottom.
    func mwElapsedAxis(showsLabels: Bool = true) -> some View {
        chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.mwGrid)
                if showsLabels {
                    AxisValueLabel { ChartLabel(value: value, text: Formatting.duration) }
                }
            }
        }
    }
}

@AxisMarkBuilder
private func mwValueMark(_ value: AxisValue, _ label: @escaping (Double) -> String) -> some AxisMark {
    AxisGridLine().foregroundStyle(Color.mwGrid)
    AxisValueLabel { ChartLabel(value: value, text: label) }
}

private struct ChartLabel: View {
    let value: AxisValue
    let text: (Double) -> String

    var body: some View {
        if let number = value.as(Double.self) {
            Text(verbatim: text(number)).mwMono(size: 9).foregroundStyle(Color.mwMuted)
        }
    }
}

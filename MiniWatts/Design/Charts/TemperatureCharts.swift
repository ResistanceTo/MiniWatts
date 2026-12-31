import Charts
import SwiftUI

/// The range a temperature curve is drawn over: its own, with some room, since three or
/// four degrees is all there is to see.
private func temperatureDomain(_ values: [Double], minimumPadding: Double, fallback: ClosedRange<Double>) -> ClosedRange<Double> {
    guard let low = values.min(), let high = values.max() else { return fallback }
    let padding = max((high - low) * 0.25, minimumPadding)
    return (low - padding)...(high + padding)
}

/// Rolling three-minute view of the hottest sensor in the phone.
struct LiveTemperatureChart: View {
    let window: LiveWindow
    /// Drawn in this scale; the samples themselves are Celsius.
    let unit: TemperatureDisplayUnit

    var body: some View {
        let points = ChartSeries.runs(window.samples, gap: .live, x: \.date) {
            $0.hottestTemperature.map(unit.value(fromCelsius:))
        }
        let domain = temperatureDomain(points.map(\.value), minimumPadding: 1.5,
                                       fallback: unit.value(fromCelsius: 20)...unit.value(fromCelsius: 50))
        Chart {
            runAreas(points, axis: "Time", name: "Temperature", floor: domain.lowerBound,
                     color: .mwLoss, topOpacity: 0.35)
            runLines(points, axis: "Time", name: "Temperature", color: .mwLoss, style: StrokeStyle(lineWidth: 2))
        }
        .chartYScale(domain: domain)
        .chartXAxis(.hidden)
        .mwValueAxis { "\(Formatting.number($0, decimals: 0))°" }
        .chartPlotStyle { $0.clipped() }
        .frame(height: 110)
    }
}

/// Battery percentage and temperature over a session, as two panes on one shared
/// time axis.
///
/// They used to share a Y axis as well, which was wrong: the axis was labelled
/// 0–100 for the percentage, so a 38 °C cell was drawn at the "38 %" gridline, and
/// a whole charge's worth of temperature — thirty-something to forty-something —
/// was squeezed into a tenth of the plot and read as a flat line. Two panes cost a
/// little height and let the temperature have a scale it can actually move on.
struct SessionClimateChart: View {
    let samples: [ChargeSample]
    /// The samples are Celsius; the pane is drawn in this scale, so its axis can be
    /// labelled with plain numbers.
    let unit: TemperatureDisplayUnit

    var body: some View {
        let levels = curve { Double($0.percent) }
        let temperatures = curve { $0.batteryTemperature.map(unit.value(fromCelsius:)) }
        let domain = 0...max(samples.last?.offset ?? 0, 1)
        VStack(spacing: 4) {
            Chart {
                runLines(levels, axis: "Elapsed", name: "Charge %", color: .mwWireless, style: StrokeStyle(lineWidth: 1.8))
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: domain)
            .mwElapsedAxis(showsLabels: false)
            .mwValueAxis(at: [0, 50, 100]) { "\(Int($0))%" }
            .chartPlotStyle { $0.clipped() }
            .frame(height: 82)

            if temperatures.isEmpty {
                EmptyNote(text: "No cell temperature was recorded for this session.")
            } else {
                Chart {
                    runLines(temperatures, axis: "Elapsed", name: "Battery temperature", color: .mwLoss,
                             style: StrokeStyle(lineWidth: 1.4))
                }
                .chartYScale(domain: temperatureDomain(temperatures.map(\.value), minimumPadding: 1,
                                                       fallback: unit.value(fromCelsius: 20)...unit.value(fromCelsius: 45)))
                .chartXScale(domain: domain)
                .mwElapsedAxis()
                .mwValueAxis { "\(Formatting.number($0, decimals: 0))°" }
                .chartPlotStyle { $0.clipped() }
                .frame(height: 68)
            }
        }
        .chartLegend(.hidden)
    }

    private func curve(_ value: (ChargeSample) -> Double?) -> [RunPoint<TimeInterval>] {
        ChartSeries.thinned(ChartSeries.runs(samples, gap: .unlikeItsNeighbours, x: \.offset, value: value))
    }
}

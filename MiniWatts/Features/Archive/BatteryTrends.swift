import Charts
import SwiftUI

struct BatteryTrends: View {
    let days: [BatteryDay] // newest first
    let selected: BatteryDay
    @Environment(BatteryArchive.self) private var archive
    @State private var metric = MetricKind.capacity
    @State private var period = 30
    @State private var cursor: Date?

    private enum MetricKind {
        case capacity, level, cycles, resistance

        var title: LocalizedStringResource {
            switch self {
            case .capacity: "Full charge (mAh)"
            case .level: "Daily battery range (%)"
            case .cycles: "Cycle count"
            case .resistance: "Weighted Ra (mΩ)"
            }
        }

        func value(_ day: BatteryDay) -> Double? {
            switch self {
            case .capacity: day.capacity
            case .level: day.levelRange?.lowerBound
            case .cycles: day.values["CycleCount"]
            case .resistance: day.resistance
            }
        }
    }

    private struct Point: Identifiable {
        let date: Date
        let id: String
        let low: Double
        let high: Double?
        let series: Int
    }

    private var points: [Point] {
        let calendar = Calendar.current
        let cutoff = period == 0 ? nil : calendar.date(byAdding: .day, value: 1 - period, to: days.first?.date ?? selected.date)
        var result: [Point] = []
        var series = 0
        for day in days.reversed() {
            guard let value = metric.value(day) else { continue }
            let date = day.date
            if let cutoff, date < cutoff { continue }
            if let previous = result.last,
               calendar.dateComponents([.day], from: previous.date, to: date).day != 1 {
                series += 1
            }
            result.append(Point(date: date, id: day.id, low: value,
                                high: metric == .level ? day.levelRange?.upperBound : nil,
                                series: series))
        }
        return result
    }

    /// Days between labels, for about four across whatever range is shown.
    private func labelStride(from first: Date, to last: Date) -> Int {
        let span = (Calendar.current.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        return max(1, (span + 3) / 4)
    }

    var body: some View {
        let data = points
        Panel("Trends", systemImage: "chart.xyaxis.line") {
            Picker("Trend", selection: $metric) {
                Text(MetricKind.capacity.title).tag(MetricKind.capacity)
                Text(MetricKind.level.title).tag(MetricKind.level)
                Text(MetricKind.cycles.title).tag(MetricKind.cycles)
                Text(MetricKind.resistance.title).tag(MetricKind.resistance)
            }
            .pickerStyle(.menu)
            Picker("Time range", selection: $period) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("All").tag(0)
            }
            .pickerStyle(.segmented)
            if let first = data.first, let last = data.last, data.count >= 2 {
                let label = String(localized: metric.title)
                let tint = metric == .resistance ? Color.mwAccent : .mwBattery
                Chart(data) { point in
                    // A bar's `.ratio` width is a share of its bin. Without a unit a date
                    // has no bin, and every bar came out zero points wide.
                    let x: PlottableValue<Date> = metric == .level
                        ? .value(String(localized: "Day covered"), point.date, unit: .day)
                        : .value(String(localized: "Day covered"), point.date)
                    if let high = point.high {
                        BarMark(x: x, yStart: .value(label, point.low), yEnd: .value(label, high),
                                width: .ratio(0.58))
                            .cornerRadius(4)
                            .foregroundStyle(tint.opacity(point.id == selected.id ? 1 : 0.65))
                        if high == point.low {
                            PointMark(x: x, y: .value(label, high)).foregroundStyle(tint)
                        }
                    } else {
                        LineMark(x: x, y: .value(label, point.low), series: .value("Run", point.series))
                            .foregroundStyle(tint)
                        PointMark(x: x, y: .value(label, point.low))
                            .symbolSize(point.id == selected.id ? 62 : 20)
                            .foregroundStyle(tint)
                    }
                    if point.id == selected.id {
                        RuleMark(x: x).foregroundStyle(Color.mwMuted.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: metric == .level ? .automatic(includesZero: true, dataType: Double.self) { $0.append(100) } : .automatic(includesZero: false))
                .chartXAxis {
                    if metric == .level {
                        // Automatic marks leave a single label on day bins.
                        AxisMarks(values: .stride(by: .day, count: labelStride(from: first.date, to: last.date))) {
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        }
                    } else {
                        AxisMarks(values: .automatic(desiredCount: 4))
                    }
                }
                .chartXSelection(value: $cursor)
                .frame(height: 156)
                .onChange(of: cursor) { _, date in
                    guard let date, let nearest = data.min(by: {
                        abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                    }) else { return }
                    archive.selectedID = nearest.id
                }
                HStack {
                    Text(first.date, format: .dateTime.month().day())
                    Spacer()
                    if metric != .level {
                        Text((last.low - first.low).formatted(.number.sign(strategy: .always())))
                            .monospacedDigit()
                    }
                    Spacer()
                    Text(last.date, format: .dateTime.month().day())
                }
                .font(.caption)
                .foregroundStyle(Color.mwMuted)
            } else {
                EmptyNote(text: "This trend needs at least two dates with readings in the selected range. Ranges end on the latest report.")
            }
        }
    }
}

import SwiftUI

/// Time to 80 % and to full, asked for in #27. Only while the battery is actually charging.
struct ForecastPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let snapshot = monitor.snapshot
        if let level = DashboardFigures.chargingLevel(snapshot) {
            Panel("Charge forecast", systemImage: "clock") {
                if let forecast = monitor.rate?.forecast {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 10) {
                            if level < ChargeForecast.taperStart {
                                ArrivalMetric(caption: "To 80%", now: snapshot.date,
                                              seconds: forecast.secondsRemaining(to: ChargeForecast.taperStart, from: level, at: snapshot.date))
                            }
                            ArrivalMetric(caption: "To 100%", now: snapshot.date,
                                          seconds: forecast.secondsRemaining(to: 100, from: level, at: snapshot.date))
                        }
                        Self.basis(of: forecast).mwNote(.caption2)
                    }
                } else {
                    EmptyNote(text: "Waiting for the battery level to move twice. The forecast comes from how fast it actually rises, so it takes a few minutes to appear.",
                              systemImage: "clock")
                }
            }
        }
    }

    /// What the rate was measured from, and what it cannot know.
    private static func basis(of forecast: ChargeForecast) -> Text {
        let span = Formatting.duration(forecast.measuredSpan)
        if let gained = forecast.measuredMilliampHours {
            return Text("Based on the battery gauge — \(gained) mAh in the last \(span). Charging slows past 80%, so the time beyond it follows a typical charging curve and is approximate. A charge limit or Optimized Charging stops the battery short of 100%.")
        }
        return Text("Worked out from how fast the level has been rising — \(forecast.measuredRise)% in the last \(span). Charging slows past 80%, so the time beyond it follows a typical charging curve and is approximate. A charge limit or Optimized Charging stops the battery short of 100%.")
    }
}

/// How long until a level is reached, and the time of day it will be.
private struct ArrivalMetric: View {
    let caption: LocalizedStringResource
    let now: Date
    let seconds: TimeInterval

    var body: some View {
        Metric(caption: caption,
               value: Formatting.countdown(seconds),
               tint: .mwBattery,
               footnote: Text("around \(now.addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened))"),
               size: 22)
    }
}

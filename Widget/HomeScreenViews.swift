import SwiftUI

struct SmallBatteryView: View {
    let entry: BatteryEntry
    let palette: WidgetPalette

    var body: some View {
        if let reading = entry.reading {
            let tint = palette.tint(for: reading)
            VStack(alignment: .leading, spacing: 0) {
                StatusLine(reading: reading, tint: tint)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 4)
                if let watts = reading.watts, let source = reading.source {
                    WattsReadout(watts: watts, tint: tint, palette: palette, size: 34)
                    Text(source.caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                } else {
                    PercentReadout(reading: reading, size: 34)
                        .foregroundStyle(tint)
                }
                Spacer(minLength: 6)
                LevelBar(percent: reading.percent, tint: tint, track: palette.track)
                HStack(spacing: 4) {
                    if reading.watts != nil { PercentReadout(reading: reading, size: 11) }
                    Spacer(minLength: 0)
                    FreshnessLabel(entry: entry)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.top, 5)
            }
        } else {
            NoReadingView(palette: palette)
        }
    }
}

struct MediumBatteryView: View {
    let entry: BatteryEntry
    let palette: WidgetPalette

    var body: some View {
        if let reading = entry.reading {
            let tint = palette.tint(for: reading)
            HStack(spacing: 14) {
                dial(reading, tint: tint)
                VStack(alignment: .leading, spacing: 6) {
                    StatusLine(reading: reading, tint: tint)
                        .font(.system(size: 13, weight: .semibold))
                    details(reading)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.muted)
                    Spacer(minLength: 0)
                    if let session = entry.lastSession {
                        LastChargeSummary(session: session, palette: palette)
                    }
                    FreshnessLabel(entry: entry)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            NoReadingView(palette: palette)
        }
    }

    private func dial(_ reading: ChargeReading, tint: Color) -> some View {
        ZStack {
            LevelRing(percent: reading.percent, tint: tint, track: palette.track)
            VStack(spacing: 0) {
                if let watts = reading.watts {
                    WattsReadout(watts: watts, tint: tint, palette: palette, size: 26)
                    PercentReadout(reading: reading, size: 12)
                        .foregroundStyle(palette.muted)
                } else {
                    PercentReadout(reading: reading, size: 26)
                        .foregroundStyle(tint)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(width: 118, height: 118)
    }

    @ViewBuilder
    private func details(_ reading: ChargeReading) -> some View {
        if let source = reading.source, reading.watts != nil { Text(source.caption) }
        if let celsius = reading.batteryTemperature {
            HStack(spacing: 4) {
                Text("Battery")
                Text(verbatim: TemperatureUnitSetting.shared.resolved.reading(celsius))
                    .monospacedDigit()
            }
        }
    }
}

/// The symbol in the colour of the power's source, and what the battery is doing.
private struct StatusLine: View {
    let reading: ChargeReading
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: reading.symbolName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(reading.statusTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

private struct WattsReadout: View {
    let watts: Double
    let tint: Color
    let palette: WidgetPalette
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(verbatim: Formatting.watts(watts))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: "W")
                .font(.system(size: size * 0.44, weight: .medium, design: .rounded))
                .foregroundStyle(palette.muted)
        }
    }
}

private struct PercentReadout: View {
    let reading: ChargeReading
    let size: CGFloat

    var body: some View {
        Text(verbatim: reading.percentText)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
    }
}

private struct LastChargeSummary: View {
    let session: WidgetSnapshot.Session
    let palette: WidgetPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Last charge")
                .font(.system(size: 9, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(palette.muted)
            HStack(spacing: 6) {
                Text(verbatim: "+\(max(session.endPercent - session.startPercent, 0))%")
                Text(verbatim: Formatting.wattHours(session.storedWattHours))
                if let efficiency = session.efficiencyPercent {
                    Text(verbatim: Formatting.percent(efficiency))
                        .foregroundStyle(palette.loss)
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }
}

private struct NoReadingView: View {
    let palette: WidgetPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "bolt.slash")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(palette.muted)
                .accessibilityHidden(true)
            Text("No reading")
                .font(.system(size: 14, weight: .semibold))
            Text("Open MiniWatts once, then check back.")
                .font(.system(size: 11))
                .foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

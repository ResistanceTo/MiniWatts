import SwiftUI

/// The power, large: on a page of its own, or beside the temperatures.
struct FloatingPowerReadout: View {
    let reading: ChargeReading?
    let isCompact: Bool

    var body: some View {
        VStack(alignment: isCompact ? .leading : .center, spacing: 8) {
            Label {
                // Unplugged, the figure is what the battery supplies, not charging power.
                Text(reading?.externalConnected == false
                     ? LiveActivityMetric.chargingPower.shortTitle : LiveActivityMetric.chargingPower.title)
            } icon: {
                Image(systemName: LiveActivityMetric.chargingPower.symbolName)
            }
            .font(.system(size: isCompact ? 17 : 21, weight: .semibold, design: .rounded))
            .foregroundStyle(.cyan)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: Formatting.number(reading?.watts, decimals: 1))
                    .font(.system(size: isCompact ? 62 : 94, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(reading?.watts == nil ? .secondary : .primary)
                Text(verbatim: "W")
                    .font(.system(size: isCompact ? 22 : 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            caption
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// Worded by `ReadingWording`, so the window describes a reading the same way as
    /// the widget and the live activity.
    @ViewBuilder
    private var caption: some View {
        if let source = reading?.source {
            Text(source.caption)
        } else if let reading, !reading.externalConnected {
            Text(reading.statusTitle)
        }
    }
}

/// The chosen temperatures: all four in cells of their own, or one filling the space.
struct FloatingTemperatures: View {
    let data: FloatingMeterData?
    let choice: FloatingMeterOptions.Temperatures
    let isCompact: Bool

    var body: some View {
        let shown = choice.shown
        if shown.count == 1 {
            FloatingTemperatureFocus(data: data, temperature: shown[0], isCompact: isCompact)
        } else if isCompact {
            // Beside the power readout the four readings go 2 × 2: in one row each cell was
            // a narrow strip with most of its height empty.
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { cells(shown.prefix(2)) }
                GridRow { cells(shown.dropFirst(2)) }
            }
        } else {
            // The temperature page has the whole width to itself.
            HStack(spacing: 8) { cells(shown[...]) }
        }
    }

    private func cells(_ temperatures: ArraySlice<FloatingTemperature>) -> some View {
        ForEach(temperatures, id: \.self) {
            FloatingTemperatureCell(data: data, temperature: $0, isCompact: isCompact)
        }
    }
}

private struct FloatingTemperatureCell: View {
    let data: FloatingMeterData?
    let temperature: FloatingTemperature
    let isCompact: Bool

    var body: some View {
        let celsius = data?.celsius(temperature)
        VStack(spacing: isCompact ? 4 : 8) {
            title(color: .mwTemperature(celsius, missing: .secondary))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .lineLimit(1)
            // A single concatenated Text keeps the decimal and degree sign on one
            // typographic baseline and prevents narrow cells wrapping after '.'.
            (Text(verbatim: (data?.temperatureUnit ?? .celsius).number(celsius))
                .font(.system(size: isCompact ? 34 : 29, weight: .bold, design: .rounded))
                .foregroundStyle(celsius == nil ? .secondary : .primary)
             + Text(verbatim: "°")
                .font(.system(size: isCompact ? 16 : 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .allowsTightening(true)
                .frame(maxWidth: .infinity)
            // Always there, so that the cells stay the same height.
            Text(verbatim: data?.sensorName(temperature) ?? " ")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(.vertical, isCompact ? 8 : 12)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
    }

    /// In a wide, short cell the icon sits beside its title, not above it.
    @ViewBuilder
    private func title(color: Color) -> some View {
        let icon = Image(systemName: temperature.symbolName).foregroundStyle(color)
        let text = Text(temperature.title).foregroundStyle(.secondary)
        if isCompact {
            Label { text } icon: { icon }
        } else {
            icon.font(.system(size: 18, weight: .semibold))
            text
        }
    }
}

private struct FloatingTemperatureFocus: View {
    let data: FloatingMeterData?
    let temperature: FloatingTemperature
    let isCompact: Bool

    var body: some View {
        let celsius = data?.celsius(temperature)
        VStack(spacing: isCompact ? 8 : 10) {
            Label { Text(temperature.title) } icon: { Image(systemName: temperature.symbolName) }
                .font(.system(size: isCompact ? 17 : 20, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.mwTemperature(celsius, missing: .secondary))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: (data?.temperatureUnit ?? .celsius).number(celsius))
                    .font(.system(size: isCompact ? 62 : 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(celsius == nil ? .secondary : .primary)
                Text(verbatim: (data?.temperatureUnit ?? .celsius).symbol)
                    .font(.system(size: isCompact ? 19 : 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            if let name = data?.sensorName(temperature) {
                Text(verbatim: name)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
    }
}

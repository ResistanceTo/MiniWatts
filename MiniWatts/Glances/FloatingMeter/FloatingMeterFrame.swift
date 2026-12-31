import SwiftUI

/// One 16:9 telemetry frame. Fixed dark colours are intentional: the system can
/// float this video over any app, so there is no reliable appearance behind it.
struct FloatingMeterFrame: View {
    /// PiP takes the frame's own dimensions as its aspect ratio. Rendering directly
    /// at 640×360 also gives the four compact temperature columns enough layout
    /// room to keep decimal values on one line.
    static let size = CGSize(width: 640, height: 360)

    /// Nil until the first reading.
    let data: FloatingMeterData?
    let options: FloatingMeterOptions

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.035, green: 0.055, blue: 0.09), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 16) {
                header
                page
                footer
            }
            .padding(24)
        }
        .foregroundStyle(.white)
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch (options.showsPower, options.showsTemperatures) {
        case (false, false): noSelection
        case (true, false): powerPage
        case (false, true): temperaturePage
        case (true, true):
            if options.layout == .together {
                togetherPage
            } else if isPowersTurn {
                powerPage
            } else {
                temperaturePage
            }
        }
    }

    /// On separate pages the two take turns, four seconds each.
    private var isPowersTurn: Bool {
        guard let date = data?.reading.date else { return true }
        return Int(date.timeIntervalSinceReferenceDate / 4).isMultiple(of: 2)
    }

    private var togetherPage: some View {
        HStack(spacing: 16) {
            FloatingPowerReadout(reading: data?.reading, isCompact: true)
                .frame(maxWidth: 220)
            FloatingTemperatures(data: data, choice: options.temperatures, isCompact: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var powerPage: some View {
        FloatingPowerReadout(reading: data?.reading, isCompact: false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var temperaturePage: some View {
        VStack(spacing: 12) {
            Label("Component temperatures", systemImage: "thermometer.medium")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(.orange)
            FloatingTemperatures(data: data, choice: options.temperatures, isCompact: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noSelection: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.slash")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Select content in Settings")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: data?.reading.isWireless == true
                  ? "bolt.horizontal.circle.fill" : "bolt.circle.fill")
                .foregroundStyle(.cyan)
            Text(verbatim: "MINIWATTS")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .tracking(1.8)
            Spacer()
            if let reading = data?.reading, reading.percent != nil {
                Label {
                    Text(verbatim: reading.percentText)
                } icon: {
                    Image(systemName: "battery.75percent")
                }
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.green)
            }
        }
    }

    /// The clock is there to be watched: if the seconds stop, so did the reading.
    private var footer: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(data == nil ? Color.secondary : Color.green)
                .frame(width: 8, height: 8)
            (data == nil ? Text("WAITING") : Text("LIVE · 1S"))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer()
            systemThermalStatus
            Spacer()
            if let date = data?.reading.date {
                Text(date, format: .dateTime.hour().minute().second())
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var systemThermalStatus: some View {
        let state = data?.thermalState
        return HStack(spacing: 5) {
            Image(systemName: state?.symbol ?? "thermometer.medium")
                .symbolVariant(.fill)
            Text("System thermal state")
            (state.map { Text($0.title) } ?? Text(verbatim: Formatting.placeholder))
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .foregroundStyle(Self.color(of: state))
        .lineLimit(1)
    }

    private static func color(of state: ProcessInfo.ThermalState?) -> Color {
        switch state {
        case .nominal: .green
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        default: .secondary
        }
    }
}

/// The video frame as it is, scaled down for Settings. The real sample-buffer layer
/// remains mounted behind `RootView`, so changing a preference cannot move or tear
/// down the active Picture in Picture source.
struct FloatingMeterPreview: View {
    let data: FloatingMeterData?
    let options: FloatingMeterOptions

    var body: some View {
        GeometryReader { geometry in
            FloatingMeterFrame(data: data, options: options)
                .scaleEffect(min(geometry.size.width / FloatingMeterFrame.size.width,
                                 geometry.size.height / FloatingMeterFrame.size.height),
                             anchor: .topLeading)
        }
        .background(.black)
    }
}

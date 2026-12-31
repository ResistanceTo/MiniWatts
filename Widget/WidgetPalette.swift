import SwiftUI

/// The app's palette, resolved against the colour scheme explicitly.
///
/// The app's `Color.mw…` builds a dynamic `UIColor` around a trait-resolution closure.
/// A widget is archived and drawn by the system rather than rendered live, and a
/// closure is not something to trust across that trip, so the extension picks from the
/// same `ColorPair`s by `colorScheme` itself instead of sharing `Theme.swift`.
struct WidgetPalette {
    private let scheme: ColorScheme

    init(_ scheme: ColorScheme) { self.scheme = scheme }

    var canvas: Color { color(.canvas) }
    var canvasTop: Color { color(.canvasTop) }
    var loss: Color { color(.loss) }
    var muted: Color { color(.muted) }
    var track: Color { muted.opacity(0.2) }

    /// The same rule as the app's dial: cyan from a cable, violet from a coil, amber
    /// on battery.
    func tint(for reading: ChargeReading) -> Color {
        guard reading.externalConnected else { return loss }
        return color(reading.isWireless ? .wireless : .accent)
    }

    /// A temperature in its place on the scale, the power in the colour of its source.
    func tint(for metric: LiveActivityMetric, in state: ChargeActivityContentState) -> Color {
        guard metric != .chargingPower else { return tint(for: state.reading) }
        return state.celsius(metric).map { color(TemperatureStep(celsius: $0).colors) } ?? muted
    }

    private func color(_ pair: ColorPair) -> Color {
        let rgb = scheme == .dark ? pair.dark : pair.light
        return Color(.sRGB,
                     red: Double((rgb >> 16) & 0xFF) / 255,
                     green: Double((rgb >> 8) & 0xFF) / 255,
                     blue: Double(rgb & 0xFF) / 255)
    }
}

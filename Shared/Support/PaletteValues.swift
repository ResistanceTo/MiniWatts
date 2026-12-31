import Foundation

/// The palette as plain numbers, for the two places that turn it into colours.
///
/// The app's `Color.mw…` builds dynamic colours that follow the system appearance. A widget
/// is archived and drawn by the system, and a trait-resolution closure is not something to
/// trust across that trip, so `WidgetPalette` picks from the same pairs by `colorScheme`.
nonisolated struct ColorPair: Hashable, Sendable {
    let light: UInt32
    let dark: UInt32

    init(_ light: UInt32, _ dark: UInt32) {
        self.light = light
        self.dark = dark
    }

    /// Page background, bottom and top of the canvas gradient. The top has a cool cast, so
    /// the screen reads as an instrument rather than a form.
    static let canvas = ColorPair(0xEEF1F6, 0x06070A)
    static let canvasTop = ColorPair(0xF7F9FC, 0x0C1018)
    /// Adapter side: what arrives from the charger.
    static let accent = ColorPair(0x0086B3, 0x35DFFF)
    /// Battery side: what actually reaches the cell.
    static let battery = ColorPair(0x0E9B57, 0x3FE08C)
    /// Power not observed at the battery rail.
    static let loss = ColorPair(0xB86A00, 0xFFB443)
    static let danger = ColorPair(0xC5342B, 0xFF6058)
    /// Wireless / MagSafe.
    static let wireless = ColorPair(0x6B4EE6, 0xB49BFF)
    static let muted = ColorPair(0x60687A, 0x8C93A6)
}

/// The temperature scale: cool blue below 28 °C through to red at 44 °C and above.
nonisolated enum TemperatureStep: CaseIterable, Sendable {
    case cold, cool, warm, hot, veryHot

    init(celsius: Double) {
        switch celsius {
        case ..<28: self = .cold
        case ..<34: self = .cool
        case ..<39: self = .warm
        case ..<44: self = .hot
        default: self = .veryHot
        }
    }

    var colors: ColorPair {
        switch self {
        case .cold: ColorPair(0x2C7BE5, 0x4DA3FF)
        case .cool: .battery
        case .warm: ColorPair(0xB08900, 0xF2D14B)
        case .hot: ColorPair(0xB86A00, 0xFFA340)
        case .veryHot: .danger
        }
    }
}

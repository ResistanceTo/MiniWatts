import SwiftUI
import UIKit

/// The palette. Every colour is defined for both appearances and resolved by the
/// system, so the whole app follows light/dark without a single `colorScheme` check
/// in a view body.
///
/// `nonisolated` is load-bearing, not tidiness. The project defaults to main-actor
/// isolation, which made the `UIColor` trait-resolution closure below main-actor
/// isolated too — and UIKit calls that closure from whatever thread is resolving a
/// dynamic colour during rendering. Under Swift 6 the compiler inserts an executor
/// check there, so the app trapped on the first frame that painted a gradient.
nonisolated extension Color {
    private static func mw(_ pair: ColorPair) -> Color {
        Color(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? pair.dark : pair.light)
        })
    }

    // Constants, every one of them, and that is load-bearing. `mw` builds a *new*
    // `UIColor` with a trait-resolution closure on every call, and a dynamic `UIColor`
    // compares by identity — two of them built from the same two hex values are not
    // equal. So a `Color` produced by calling `mw` in a view body was a different value on
    // every evaluation even when nothing had moved, which defeated SwiftUI's equality
    // checks: `Backdrop`'s `.animation(_:value: glow)` saw a new glow every second and
    // restarted an 0.8 s full-screen `plusLighter` animation for a temperature that had
    // not changed. What each colour stands for is in `ColorPair`.

    static let mwCanvas = mw(.canvas)
    static let mwCanvasTop = mw(.canvasTop)
    static let mwCard = mw(ColorPair(0xFFFFFF, 0x14171F))
    static let mwCardStroke = mw(ColorPair(0x0A0A0A, 0xFFFFFF)).opacity(0.08)
    static let mwGrid = mw(ColorPair(0x2B3A55, 0x6C8CC7)).opacity(0.10)
    static let mwAccent = mw(.accent)
    static let mwBattery = mw(.battery)
    static let mwLoss = mw(.loss)
    static let mwDanger = mw(.danger)
    static let mwWireless = mw(.wireless)
    static let mwMuted = mw(.muted)

    private static let mwTemperatureSteps = Dictionary(uniqueKeysWithValues: TemperatureStep.allCases.map { ($0, mw($0.colors)) })

    /// Temperature scale used by the heat map and every temperature bar.
    static func mwTemperature(_ celsius: Double) -> Color {
        mwTemperatureSteps[TemperatureStep(celsius: celsius)] ?? .mwMuted
    }

    /// The colour of a reading that may be missing.
    static func mwTemperature(_ celsius: Double?, missing: Color) -> Color {
        celsius.map { mwTemperature($0) } ?? missing
    }
}

nonisolated extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

nonisolated enum Theme {
    static let cardRadius: CGFloat = 18
    static let cardPadding: CGFloat = 16
    /// Rows and callouts inside a panel.
    static let rowRadius: CGFloat = 10

    static func gradient(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color.opacity(0.55), color],
                       startPoint: .topLeading,
                       endPoint: .bottomTrailing)
    }
}

extension View {
    /// The uppercase, tracked micro-label used above every readout.
    func mwCaption() -> some View {
        font(.system(size: 11, weight: .semibold, design: .rounded))
            .textCase(.uppercase)
            .tracking(0.9)
            .foregroundStyle(Color.mwMuted)
    }

    /// A large tabular readout. Monospaced digits so the number stops jittering
    /// while it updates once a second.
    ///
    /// Readouts snap; none of them roll. The dial's did, with `.numericText()`, and
    /// on an iPhone Air that one number cost more than everything else on the Power
    /// page: the dial's `.animation` (since removed) put it into an animated
    /// transaction every second, SwiftUI drew the digit roll — blurred glyphs, and
    /// the gradient arcs around them — into a layer rendered on the CPU, and while
    /// the page scrolled that layer was redrawn on every frame. 100–180 ms of main
    /// thread a second, against 11 with the transition off. `.identity` is explicit,
    /// not left out: a readout that ends up inside an animated transaction would
    /// otherwise cross-fade.
    func mwReadout(size: CGFloat, weight: Font.Weight = .semibold) -> some View {
        font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
            .contentTransition(.identity)
    }

    /// Explanatory copy under a reading: small, muted, and as tall as it needs to be.
    func mwNote(_ font: Font = .caption) -> some View {
        self.font(font)
            .foregroundStyle(Color.mwMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    func mwMono(size: CGFloat = 13, weight: Font.Weight = .regular) -> some View {
        font(.system(size: size, weight: weight, design: .monospaced))
    }
}

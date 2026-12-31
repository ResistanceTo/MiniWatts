import SwiftUI

// What the Home Screen, the Lock Screen and the live activity draw alike. The wording of a
// reading — the source captions, the status title, the symbol — is in
// `Shared/Reading/ReadingWording.swift`, which both targets compile, so the widget and the
// app cannot describe the same reading differently.

/// Level as a thin bar, the widget-sized cousin of the app's charge bar.
struct LevelBar: View {
    /// Nil draws the empty track.
    let percent: Int?
    let tint: Color
    let track: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if let percent {
                    Capsule()
                        .fill(tint)
                        // Never narrower than it is tall, or a low level stops being a capsule.
                        .frame(width: max(height, geometry.size.width * levelFraction(percent)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The app's 280° dial, reduced to a single level arc.
struct LevelRing: View {
    /// Nil draws the empty track.
    let percent: Int?
    let tint: Color
    let track: Color
    var lineWidth: CGFloat = 9

    private let sweep: CGFloat = 280.0 / 360.0

    var body: some View {
        ZStack {
            arc(to: 1, color: track)
            if let percent { arc(to: levelFraction(percent), color: tint) }
        }
        .rotationEffect(.degrees(130))
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }

    private func arc(to fraction: CGFloat, color: Color) -> some View {
        Circle()
            .trim(from: 0, to: sweep * fraction)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
    }
}

private func levelFraction(_ percent: Int) -> CGFloat {
    min(max(CGFloat(percent) / 100, 0), 1)
}

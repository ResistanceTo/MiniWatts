import SwiftUI

/// Shown where the input figure would be, when the input sensors answered but more
/// power is reaching the cell than they account for. See `PowerSnapshot.partialInputWatts`.
struct PartialInputNote: View {
    let sensedWatts: Double
    let cellWatts: Double

    var body: some View {
        EmptyNote(text: "The input sensors read \(Formatting.watts(sensedWatts)) W while \(Formatting.watts(cellWatts)) W is reaching the cell, so on this model they see only part of what comes in. That figure is not shown as the input, and nothing is worked out from it.",
                  systemImage: "exclamationmark.triangle")
    }
}

/// What the page knows about the iPhone 18 Pro's half reading. Neither note changes a
/// number: both say what was measured and what it implies.
struct InputShortfallNotes: View {
    let shortfall: InputShortfall
    /// Whether to show the check when it found nothing wrong. The Power page does,
    /// as a quiet confirmation; the Adapter page has no use for it.
    var showsAgreement = true

    var body: some View {
        switch shortfall {
        case .possible:
            caution
        case .confirmed(let check):
            EmptyNote(text: "The battery level is rising \(Formatting.number(check.ratio, decimals: 1))× as fast as the cell sensors account for — about \(Formatting.watts(check.levelWatts)) W from the level against \(Formatting.watts(check.cellWatts)) W measured — so they are seeing only part of the charge, and the figures here are low. Nothing is corrected. Worked out for a \(Formatting.number(check.packWattHours, decimals: 2)) Wh battery; the right value for yours goes in Settings.",
                      systemImage: "exclamationmark.triangle")
        case .ruledOut(let check):
            if showsAgreement {
                EmptyNote(text: "Battery level check: rising at about \(Formatting.watts(check.levelWatts)) W, in line with the \(Formatting.watts(check.cellWatts)) W the cell sensors measure.",
                          systemImage: "checkmark.circle")
            }
        case .undecided(let check, let isPossible):
            VStack(alignment: .leading, spacing: 8) {
                if isPossible { caution }
                if showsAgreement {
                    EmptyNote(text: "Battery level check: rising at about \(Formatting.watts(check.levelWatts)) W against \(Formatting.watts(check.cellWatts)) W measured at the cell — too far apart to agree, too close to call. It is worked out for a \(Formatting.number(check.packWattHours, decimals: 2)) Wh battery; if that is not your phone's, set it in Settings.")
                }
            }
        }
    }

    private var caution: some View {
        EmptyNote(text: "On the iPhone 18 Pro, wired charging above about 30 W can read about half on every sensor here: people with an inline meter saw the input and the cell figures both at half the real power. Nothing is corrected. Once the battery level has risen a few percent, it is used to check.",
                  systemImage: "exclamationmark.triangle")
    }
}

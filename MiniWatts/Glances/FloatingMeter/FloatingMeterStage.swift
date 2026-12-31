import AVFoundation
import SwiftUI
import UIKit

/// Holds the layer Picture in Picture draws from.
///
/// It has to be in the window hierarchy — the system will not open a window for a
/// layer that is not on screen — and it has to stay there, because PiP stops when
/// its source goes away. `RootView` keeps it behind the tab bar at a few points
/// across; the frames people actually look at are the ones in the PiP window.
struct FloatingMeterStage: UIViewRepresentable {
    let controller: FloatingMeterController

    func makeUIView(context: Context) -> Host { Host(stage: controller.stage) }

    func updateUIView(_ uiView: Host, context: Context) {}

    final class Host: UIView {
        private let stage: FloatingMeterLayer

        init(stage: FloatingMeterLayer) {
            self.stage = stage
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stage.hostDidMove(self)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }

        /// A window that is torn down whole may never tell its views they have left it.
        deinit {
            Task { @MainActor [stage] in stage.rehome() }
        }
    }
}

/// The one layer, and which window has it.
///
/// An iPad can have several windows open, each with a host for the layer. The first one
/// keeps it, rather than every new window pulling it out from under an open Picture in
/// Picture. When the window that has it closes, a host that is still on screen takes over,
/// or the floating window would close with it.
final class FloatingMeterLayer {
    let layer = AVSampleBufferDisplayLayer()

    private let hosts = NSHashTable<UIView>.weakObjects()
    private weak var holder: UIView?

    init() { layer.videoGravity = .resizeAspect }

    /// A host has entered a window, or left the one it was in.
    func hostDidMove(_ host: UIView) {
        if host.window == nil { hosts.remove(host) } else { hosts.add(host) }
        rehome()
    }

    /// Moves the layer if the host that has it is no longer in a window.
    func rehome() {
        guard holder?.window == nil else { return }
        move(to: hosts.allObjects.first { $0.window != nil })
    }

    /// Called before the floating window is asked for, from the app window in use. The layer
    /// may be in another one that has since gone to the background, which is not on screen.
    func bringToFront() {
        guard !Self.isInFront(holder) else { return }
        move(to: hosts.allObjects.first(where: Self.isInFront))
    }

    private static func isInFront(_ host: UIView?) -> Bool {
        host?.window?.windowScene?.activationState == .foregroundActive
    }

    private func move(to host: UIView?) {
        guard let host else { return }
        holder = host
        host.layer.addSublayer(layer)
        host.setNeedsLayout()
    }
}

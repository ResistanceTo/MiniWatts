import AVKit
import CoreMedia

/// Answers AVKit for the floating meter, and passes on what it needs to know.
///
/// AVKit's callbacks are not main-actor annotated, so they cannot be witnessed
/// by this project's (main-actor by default) methods. They do arrive on the main
/// thread, hence `assumeIsolated` rather than a hop, which would report a
/// stopped window a frame late.
final class PictureInPictureProxy: NSObject, AVPictureInPictureControllerDelegate,
                                   AVPictureInPictureSampleBufferPlaybackDelegate {
    enum Event {
        case started
        case stopped
        case failed(any Error)
    }

    private let onEvent: @MainActor (Event) -> Void

    init(onEvent: @escaping @MainActor (Event) -> Void) {
        self.onEvent = onEvent
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { onEvent(.started) }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { onEvent(.stopped) }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        MainActor.assumeIsolated { onEvent(.failed(error)) }
    }

    /// Tapping the window's restore button brings MiniWatts back. There is no
    /// player UI to put back together, so the window just closes.
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }

    // The window is a readout, not a player: it is always live, never paused,
    // and there is nothing to seek.
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    /// No sound of ours to protect, and silencing another app's would be rude.
    nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ controller: AVPictureInPictureController) -> Bool {
        false
    }
}

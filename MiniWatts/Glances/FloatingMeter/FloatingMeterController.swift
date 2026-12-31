import AVFoundation
import AVKit
import Observation

/// The live readout as a floating window, drawn through Picture in Picture.
///
/// Why this surface exists at all: a widget shows what it read at its last timeline
/// reload, and iOS hands out roughly one reload every 15 to 60 minutes; a live
/// activity can only be updated by the app while the app is running, because push
/// updates need a server and a team certificate. Neither can show a number that
/// moves once a second while you are somewhere else. PiP can: the system keeps the
/// app alive to produce frames, so MiniWatts keeps reading the sensors and paints
/// each reading into the window.
///
/// The price is the audio background mode in `Info.plist` — PiP is built on the
/// media playback stack and will not start without it. Nothing is ever played: see
/// `PlaybackSession`.
///
/// Everything here is one process-wide instance, injected from `MiniWattsApp`: the
/// layer PiP draws from has to stay in the window hierarchy for the whole life of
/// the app, and Settings — where the button lives — is a sheet that comes and goes.
@Observable
final class FloatingMeterController {
    enum Status: Equatable {
        /// No PiP on this device.
        case unsupported
        case idle
        /// The system would not open the window when it was asked to, or never answered.
        case notReady
        case starting
        case running
        /// The system refused. The message is AVKit's, and is shown as raw detail.
        case failed(String)
    }

    private(set) var status: Status
    /// The last reading, for the preview in Settings.
    private(set) var latest: FloatingMeterData?

    var isRunning: Bool { status == .running || status == .starting }

    /// The layer PiP draws from, hosted off screen by `RootView`.
    let stage = FloatingMeterLayer()

    /// Called when the window has opened or closed. AVKit answers in its own time, which
    /// can be when no tick is running to notice.
    @ObservationIgnored var onWindowChange: (() -> Void)?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let playback: PlaybackSession
    @ObservationIgnored private let encoder = FloatingFrameEncoder(size: FloatingMeterFrame.size)
    @ObservationIgnored private lazy var pictureInPicture = makePictureInPicture()
    @ObservationIgnored private lazy var proxy = PictureInPictureProxy { [weak self] in self?.handle($0) }
    @ObservationIgnored private var hasPainted = false
    /// What follows when the system does not answer in time.
    @ObservationIgnored private var timeout: Task<Void, Never>?

    /// How long to wait for the window to open.
    private static let startTimeout: Duration = .seconds(6)
    /// How long the audio session stays active after the window did not open.
    ///
    /// The system decides whether a window is possible only once the session is active, and
    /// may decide it a moment too late for the tap that asked. Given up at once, every tap
    /// would find the session as inactive as the one before.
    private static let sessionHold: Duration = .seconds(30)

    init(settings: AppSettings, playback: PlaybackSession) {
        self.settings = settings
        self.playback = playback
        status = AVPictureInPictureController.isPictureInPictureSupported() ? .idle : .unsupported
    }

    // MARK: Frames

    /// Takes one reading. Called from the one-second tick, which keeps running
    /// while the window is open — that is the whole point of the window.
    ///
    /// Only paints while the window is up, plus the one frame that builds the
    /// controller and gives the layer something to show. A frame is a full
    /// `ImageRenderer` pass on the main thread, and it used to be taken on every tick
    /// for the life of the app, window or no window: once a second, on every screen, the
    /// main thread stopped to draw a picture nobody could see (see *Performance* in
    /// CLAUDE.md). The layer keeps its last frame while idle, and `start()` paints a
    /// current one before asking. A change to what the window shows goes out with the
    /// next tick's frame, for the same reason.
    ///
    /// The gate is "painted once", not "the system says a window is possible". The
    /// latter was tried first and never came true on a device while the window was
    /// closed, so the frames kept coming exactly as before.
    func update(_ data: FloatingMeterData) {
        guard status != .unsupported else { return }
        latest = data
        if isRunning || !hasPainted { paint() }
        if status == .notReady, pictureInPicture.isPictureInPicturePossible { status = .idle }
    }

    private func paint() {
        guard let sample = encoder.encode(FloatingMeterFrame(data: latest, options: settings.floatingMeter)) else { return }
        let renderer = stage.layer.sampleBufferRenderer
        // A failed renderer stays failed until it is flushed, and then swallows
        // every frame in silence — which looks exactly like a frozen reading.
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        hasPainted = true

        // Built here rather than in `start()`: `isPictureInPicturePossible` is the
        // controller's own answer, so a controller that only exists once the window
        // has been asked for can never report that the window is available.
        _ = pictureInPicture
    }

    // MARK: Start and stop

    func start() {
        guard status != .unsupported, !isRunning, !settings.floatingMeter.isEmpty else { return }
        timeout?.cancel()
        stage.bringToFront()
        // Idle, the layer still holds whatever it painted last, which can be an hour
        // old, and the window opens on that frame.
        paint()
        do {
            try playback.acquire(.floatingMeter)
        } catch {
            close(as: .failed(error.localizedDescription))
            return
        }
        // Asking anyway when the system says no gets silence — no window, no delegate
        // callback, nothing to report — so that case is answered here instead.
        guard pictureInPicture.isPictureInPicturePossible else {
            becomeNotReady()
            return
        }
        status = .starting
        pictureInPicture.startPictureInPicture()
        // And a start that is accepted but never confirmed would leave the button
        // spinning on `.starting` for the rest of the run.
        after(Self.startTimeout) { $0.becomeNotReady() }
    }

    func stop() {
        guard status != .unsupported else { return }
        pictureInPicture.stopPictureInPicture()
    }

    private func becomeNotReady() {
        status = .notReady
        after(Self.sessionHold) { $0.close(as: .idle) }
    }

    /// There is no window, and nothing left that needs the session.
    private func close(as status: Status) {
        timeout?.cancel()
        self.status = status
        playback.release(.floatingMeter)
    }

    private func after(_ delay: Duration, perform action: @escaping @MainActor (FloatingMeterController) -> Void) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    // MARK: Picture in Picture

    private func handle(_ event: PictureInPictureProxy.Event) {
        switch event {
        case .started:
            timeout?.cancel()
            status = .running
            // Again: the confirmation can come after the wait for it was over, and the
            // session given back.
            try? playback.acquire(.floatingMeter)
        case .stopped:
            close(as: .idle)
        case .failed(let error):
            close(as: .failed(error.localizedDescription))
        }
        onWindowChange?()
    }

    private func makePictureInPicture() -> AVPictureInPictureController {
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: stage.layer,
                                                                playbackDelegate: proxy)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = proxy
        controller.requiresLinearPlayback = true
        // Undocumented, and the reason the window is a readout rather than a video
        // player: it drops the play/pause and skip buttons that AVKit otherwise
        // draws over the frame. Guarded by a responds check — if it ever goes away
        // the window still works, with transport controls nobody can use.
        if controller.responds(to: NSSelectorFromString("setControlsStyle:")) {
            controller.setValue(1, forKey: "controlsStyle")
        }
        return controller
    }
}

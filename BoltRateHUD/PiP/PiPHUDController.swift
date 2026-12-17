import Foundation
import AVKit
import AVFoundation
import Combine

/// Manages the AVPictureInPictureController backed by an AVSampleBufferDisplayLayer
/// so the BoltRate HUD floats above Bolt Driver on iOS.
final class PiPHUDController: NSObject, ObservableObject {
    @Published var isPiPActive = false
    @Published var isPiPPossible = false
    @Published var latestOffer: BoltOfferSnapshot?
    @Published var thresholds: RateThresholds
    @Published var isBroadcastActive: Bool
    @Published var errorMessage: String?

    let displayLayer = AVSampleBufferDisplayLayer()

    private var pipController: AVPictureInPictureController?
    private var keepAliveTimer: Timer?
    private var startTimestamp = CMTime.zero
    private let frameDuration = CMTime(value: 1, timescale: 1)

    override init() {
        self.latestOffer = AppGroupStore.loadLatestOffer()
        self.thresholds = AppGroupStore.loadThresholds()
        self.isBroadcastActive = AppGroupStore.isBroadcastActive()
        super.init()

        displayLayer.videoGravity = .resizeAspect
        configureAudioSession()
        setupPiPController()
        registerDarwinObserver()
        enqueueCurrentFrame()
    }

    deinit {
        keepAliveTimer?.invalidate()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
    }

    func startPiP() {
        configureAudioSession()
        enqueueCurrentFrame()

        guard let pipController else {
            errorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
            return
        }

        if !pipController.isPictureInPictureActive {
            pipController.startPictureInPicture()
        }
        startKeepAliveTimer()
    }

    func stopPiP() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
    }

    func refreshFromAppGroup() {
        DispatchQueue.main.async {
            self.latestOffer = AppGroupStore.loadLatestOffer()
            self.thresholds = AppGroupStore.loadThresholds()
            self.isBroadcastActive = AppGroupStore.isBroadcastActive()
            self.enqueueCurrentFrame()
        }
    }

    func updateThresholds(_ newThresholds: RateThresholds) {
        thresholds = newThresholds
        AppGroupStore.saveThresholds(newThresholds)
        enqueueCurrentFrame()
    }

    func injectSampleOffer(_ offer: BoltOfferSnapshot) {
        AppGroupStore.saveLatestOffer(offer)
        refreshFromAppGroup()
    }

    func clearOffer() {
        AppGroupStore.clearLatestOffer()
        refreshFromAppGroup()
    }

    // MARK: - Private Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            errorMessage = "AudioSession error: \(error.localizedDescription)"
        }
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            return
        }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller
        self.isPiPPossible = controller.isPictureInPicturePossible
    }

    private func startKeepAliveTimer() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.enqueueCurrentFrame()
        }
    }

    private func enqueueCurrentFrame() {
        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        startTimestamp = CMTimeAdd(startTimestamp, frameDuration)
        guard let sampleBuffer = HUDCardRenderer.makeSampleBuffer(
            offer: latestOffer,
            thresholds: thresholds,
            isBroadcastActive: isBroadcastActive,
            presentationTime: startTimestamp
        ) else {
            return
        }
        displayLayer.enqueue(sampleBuffer)
    }

    private func registerDarwinObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let controller = Unmanaged<PiPHUDController>.fromOpaque(observer).takeUnretainedValue()
                controller.refreshFromAppGroup()
            },
            AppGroupStore.offerUpdatedNotification,
            nil,
            .deliverImmediately
        )
    }
}

extension PiPHUDController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.isPiPActive = true
            self.enqueueCurrentFrame()
        }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.keepAliveTimer?.invalidate()
            self.keepAliveTimer = nil
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.errorMessage = "PiP ไม่สามารถเริ่มได้: \(error.localizedDescription)"
        }
    }
}

extension PiPHUDController: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        // Always live HUD; no pause state needed.
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(value: 86_400, timescale: 1))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        enqueueCurrentFrame()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

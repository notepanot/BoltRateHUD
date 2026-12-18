import Foundation
import AVKit
import AVFoundation
import Combine

/// Manages the AVPictureInPictureController backed by a real AVPlayerLayer
/// playing a looping 1-second MP4 generated from the HUD card.
final class PiPHUDController: NSObject, ObservableObject {
    @Published var isPiPActive = false
    @Published var isPiPPossible = false
    @Published var latestOffer: BoltOfferSnapshot?
    @Published var thresholds: RateThresholds
    @Published var isBroadcastActive: Bool
    @Published var errorMessage: String?

    let player = AVQueuePlayer()
    let playerLayer: AVPlayerLayer

    private var playerLooper: AVPlayerLooper?
    private var pipController: AVPictureInPictureController?
    private var pipPossibleObservation: NSKeyValueObservation?
    private var currentVideoURL: URL?

    override init() {
        self.latestOffer = AppGroupStore.loadLatestOffer()
        self.thresholds = AppGroupStore.loadThresholds()
        self.isBroadcastActive = AppGroupStore.isBroadcastActive()
        self.playerLayer = AVPlayerLayer(player: player)
        super.init()

        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.videoGravity = .resizeAspect

        configureAudioSession()
        registerDarwinObserver()
        rebuildVideoLoop()
    }

    deinit {
        pipPossibleObservation?.invalidate()
        playerLooper?.disableLooping()
        player.pause()
        if let currentVideoURL {
            try? FileManager.default.removeItem(at: currentVideoURL)
        }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
    }

    func attachLayerIfNeeded() {
        if pipController == nil {
            setupPiPController()
        }
        if player.timeControlStatus != .playing {
            player.play()
        }
    }

    func startPiP() {
        errorMessage = nil
        configureAudioSession()
        attachLayerIfNeeded()
        player.play()

        guard let pipController else {
            errorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
            return
        }

        if pipController.isPictureInPictureActive {
            return
        }

        if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, let controller = self.pipController else { return }
                self.player.play()
                if controller.isPictureInPicturePossible {
                    controller.startPictureInPicture()
                } else {
                    let hasVideo = self.currentVideoURL != nil
                    let itemStatus = self.player.currentItem?.status.rawValue ?? -1
                    let readyDisplay = self.playerLayer.isReadyForDisplay
                    let hasSuperlayer = self.playerLayer.superlayer != nil
                    self.errorMessage = "PiP ยังไม่พร้อม (video:\(hasVideo) item:\(itemStatus) display:\(readyDisplay) layer:\(hasSuperlayer) pipOK:\(controller.isPictureInPicturePossible))"
                }
            }
        }
    }

    func stopPiP() {
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
    }

    func refreshFromAppGroup() {
        DispatchQueue.main.async {
            self.latestOffer = AppGroupStore.loadLatestOffer()
            self.thresholds = AppGroupStore.loadThresholds()
            self.isBroadcastActive = AppGroupStore.isBroadcastActive()
            self.rebuildVideoLoop()
        }
    }

    func updateThresholds(_ newThresholds: RateThresholds) {
        thresholds = newThresholds
        AppGroupStore.saveThresholds(newThresholds)
        rebuildVideoLoop()
    }

    func injectSampleOffer(_ offer: BoltOfferSnapshot) {
        AppGroupStore.saveLatestOffer(offer)
        refreshFromAppGroup()
    }

    @discardableResult
    func parseAndUpdate(fromRawText text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        guard let snapshot = BoltOfferParser.parse(lines: lines) else {
            return false
        }
        AppGroupStore.saveLatestOffer(snapshot)
        refreshFromAppGroup()
        return true
    }

    func clearOffer() {
        AppGroupStore.clearLatestOffer()
        refreshFromAppGroup()
    }

    // MARK: - Private Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            errorMessage = "AudioSession error: \(error.localizedDescription)"
        }
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            errorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
            return
        }

        guard let controller = AVPictureInPictureController(playerLayer: playerLayer) else {
            isPiPPossible = false
            errorMessage = "ไม่สามารถสร้าง PiP Controller ได้"
            return
        }

        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller

        pipPossibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }
    }

    private func rebuildVideoLoop() {
        HUDVideoGenerator.generateMP4(
            offer: latestOffer,
            thresholds: thresholds,
            isBroadcastActive: isBroadcastActive
        ) { [weak self] newURL in
            guard let self, let newURL else { return }

            let oldURL = self.currentVideoURL
            self.currentVideoURL = newURL

            self.playerLooper?.disableLooping()
            self.playerLooper = nil
            self.player.removeAllItems()

            let item = AVPlayerItem(url: newURL)
            self.playerLooper = AVPlayerLooper(player: self.player, templateItem: item)
            self.player.play()

            if let oldURL {
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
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
        }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.isPiPActive = false
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.errorMessage = "PiP ไม่สามารถเริ่มได้: \(error.localizedDescription)"
        }
    }
}

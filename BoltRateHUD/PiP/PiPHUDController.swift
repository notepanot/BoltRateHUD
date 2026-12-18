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
    private var pipPossibleObservation: NSKeyValueObservation?
    private var keepAliveTimer: Timer?
    private var silentAudioPlayer: AVAudioPlayer?
    private var startTimestamp = CMTime.zero
    private let frameDuration = CMTime(value: 1, timescale: 2)

    override init() {
        self.latestOffer = AppGroupStore.loadLatestOffer()
        self.thresholds = AppGroupStore.loadThresholds()
        self.isBroadcastActive = AppGroupStore.isBroadcastActive()
        super.init()

        displayLayer.videoGravity = .resizeAspect
        configureTimebase()
        configureAudioSession()
        setupPiPController()
        registerDarwinObserver()
        enqueueCurrentFrame()
    }

    deinit {
        keepAliveTimer?.invalidate()
        silentAudioPlayer?.stop()
        pipPossibleObservation?.invalidate()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
    }

    func startPiP() {
        errorMessage = nil
        configureAudioSession()
        startSilentAudioKeepAlive()
        enqueueCurrentFrame()

        guard let pipController else {
            errorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
            return
        }

        if pipController.isPictureInPictureActive {
            return
        }

        if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
            startKeepAliveTimer()
        } else {
            // Give the displayLayer one runloop tick after enqueuing a frame to become PiP-ready.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
                guard let self, let controller = self.pipController else { return }
                self.enqueueCurrentFrame()
                if controller.isPictureInPicturePossible {
                    controller.startPictureInPicture()
                    self.startKeepAliveTimer()
                } else {
                    self.errorMessage = "PiP ยังไม่พร้อม (ตรวจสอบ Settings > General > Picture in Picture > เปิดใช้งาน)"
                }
            }
        }
    }

    func stopPiP() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        silentAudioPlayer?.stop()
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

    private func configureTimebase() {
        var timebase: CMTimebase?
        let status = CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase
        )
        if status == noErr, let timebase {
            CMTimebaseSetTime(timebase, time: .zero)
            CMTimebaseSetRate(timebase, rate: 1.0)
            displayLayer.controlTimebase = timebase
        }
    }

    func attachLayerIfNeeded() {
        enqueueCurrentFrame()
        if pipController == nil {
            setupPiPController()
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Note: .mixWithOthers disables Picture-in-Picture on iOS (isPictureInPicturePossible stays false).
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            errorMessage = "AudioSession error: \(error.localizedDescription)"
        }
    }

    /// Plays an inaudible 1-second silent WAV loop so iOS keeps the background
    /// PiP session alive when switching to Bolt Driver.
    private func startSilentAudioKeepAlive() {
        if silentAudioPlayer?.isPlaying == true { return }
        guard let wavData = Self.makeSilentWavData() else { return }
        do {
            let player = try AVAudioPlayer(data: wavData)
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()
            self.silentAudioPlayer = player
        } catch {
            errorMessage = "Silent audio error: \(error.localizedDescription)"
        }
    }

    private static func makeSilentWavData(sampleRate: Int = 8000, durationSeconds: Int = 1) -> Data? {
        let numSamples = sampleRate * durationSeconds
        let dataSize = numSamples * 2
        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        var chunkSize = UInt32(36 + dataSize).littleEndian
        data.append(Data(bytes: &chunkSize, count: 4))
        data.append(contentsOf: "WAVEfmt ".utf8)
        var subchunk1Size = UInt32(16).littleEndian
        data.append(Data(bytes: &subchunk1Size, count: 4))
        var audioFormat = UInt16(1).littleEndian // PCM
        data.append(Data(bytes: &audioFormat, count: 2))
        var numChannels = UInt16(1).littleEndian
        data.append(Data(bytes: &numChannels, count: 2))
        var rate = UInt32(sampleRate).littleEndian
        data.append(Data(bytes: &rate, count: 4))
        var byteRate = UInt32(sampleRate * 2).littleEndian
        data.append(Data(bytes: &byteRate, count: 4))
        var blockAlign = UInt16(2).littleEndian
        data.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample = UInt16(16).littleEndian
        data.append(Data(bytes: &bitsPerSample, count: 2))
        data.append(contentsOf: "data".utf8)
        var subchunk2Size = UInt32(dataSize).littleEndian
        data.append(Data(bytes: &subchunk2Size, count: 4))
        data.append(Data(count: dataSize))
        return data
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            errorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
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

        pipPossibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }
    }

    private func startKeepAliveTimer() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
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
            self.silentAudioPlayer?.stop()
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

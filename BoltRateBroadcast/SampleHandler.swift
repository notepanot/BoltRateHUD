import ReplayKit
import Vision
import CoreMedia

/// ReplayKit Broadcast Upload Extension that reads Bolt Driver job cards
/// from the bottom half of the screen using Vision OCR and publishes
/// parsed THB/km metrics to the main app via App Group + Darwin Notification.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ocrQueue = DispatchQueue(label: "com.panot.boltratehud.ocr", qos: .userInitiated)
    private var isProcessingFrame = false
    private var lastOCRTimestamp: CFTimeInterval = 0
    private let minIntervalSeconds: CFTimeInterval = 0.70

    private var lastPublishedSignature: String?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        AppGroupStore.setBroadcastActive(true)
    }

    override func broadcastPaused() {
        AppGroupStore.setBroadcastActive(false)
    }

    override func broadcastResumed() {
        AppGroupStore.setBroadcastActive(true)
    }

    override func broadcastFinished() {
        AppGroupStore.setBroadcastActive(false)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = CACurrentMediaTime()
        guard !isProcessingFrame, (now - lastOCRTimestamp) >= minIntervalSeconds else {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        isProcessingFrame = true
        lastOCRTimestamp = now

        // Retain pixelBuffer safely for async Vision OCR.
        ocrQueue.async { [weak self] in
            guard let self else { return }
            defer { self.isProcessingFrame = false }

            autoreleasepool {
                self.runOCR(on: pixelBuffer)
            }
        }
    }

    private func runOCR(on pixelBuffer: CVPixelBuffer) {
        let request = VNRecognizeTextRequest { [weak self] request, error in
            guard let self, error == nil,
                  let observations = request.results as? [VNRecognizedTextObservation] else {
                return
            }

            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            guard let snapshot = BoltOfferParser.parse(lines: lines) else {
                return
            }

            let signature = String(
                format: "%.2f|%.2f|%.2f",
                snapshot.fareTHB,
                snapshot.pickupKm,
                snapshot.dropoffKm
            )

            if signature != self.lastPublishedSignature {
                self.lastPublishedSignature = signature
                AppGroupStore.saveLatestOffer(snapshot)
            }
        }

        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["th-TH", "en-US"]
        request.usesLanguageCorrection = false
        // Vision coordinates have origin at bottom-left: focus on bottom 55% where Bolt's job card appears.
        request.regionOfInterest = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 0.55)

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([request])
    }
}

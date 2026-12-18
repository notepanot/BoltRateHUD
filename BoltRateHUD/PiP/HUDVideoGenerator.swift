import Foundation
import AVFoundation
import CoreVideo

/// Generates a tiny 1-second H.264 MP4 containing the rendered HUD card
/// so `AVPlayerLayer` + `AVPictureInPictureController` works reliably on all iOS versions.
enum HUDVideoGenerator {
    static func generateMP4(
        offer: BoltOfferSnapshot?,
        thresholds: RateThresholds,
        isBroadcastActive: Bool,
        completion: @escaping (URL?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let pixelBuffer = HUDCardRenderer.renderPixelBuffer(
                offer: offer,
                thresholds: thresholds,
                isBroadcastActive: isBroadcastActive
            ) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("hud_\(UUID().uuidString).mp4")

            do {
                let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mp4)
                let size = HUDCardRenderer.canvasSize
                let videoSettings: [String: Any] = [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: Int(size.width),
                    AVVideoHeightKey: Int(size.height)
                ]

                let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
                input.expectsMediaDataInRealTime = false

                let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: Int(size.width),
                        kCVPixelBufferHeightKey as String: Int(size.height)
                    ]
                )

                guard writer.canAdd(input) else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                writer.add(input)

                guard writer.startWriting() else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                writer.startSession(atSourceTime: .zero)

                // Write 10 frames (10 fps for 1.0s) so AVPlayerLooper & PiP buffer cleanly.
                let fps: Int32 = 10
                for frameIndex in 0..<10 {
                    while !input.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                    let time = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
                    adaptor.append(pixelBuffer, withPresentationTime: time)
                }

                input.markAsFinished()
                writer.endSession(atSourceTime: CMTime(value: 10, timescale: fps))
                writer.finishWriting {
                    let resultURL = (writer.status == .completed) ? tempURL : nil
                    DispatchQueue.main.async {
                        completion(resultURL)
                    }
                }
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }
}

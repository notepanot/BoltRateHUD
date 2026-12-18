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

                // Write keyframes spanning 10 seconds so iOS PiP never rejects the clip as too short.
                let frameSeconds: [Int64] = [0, 2, 4, 6, 8, 9]
                for sec in frameSeconds {
                    while !input.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                    let time = CMTime(value: sec, timescale: 1)
                    adaptor.append(pixelBuffer, withPresentationTime: time)
                }

                input.markAsFinished()
                writer.endSession(atSourceTime: CMTime(value: 10, timescale: 1))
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

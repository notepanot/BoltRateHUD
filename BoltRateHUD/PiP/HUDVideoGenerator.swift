import Foundation
import AVFoundation
import CoreVideo
import CoreMedia

/// Generates a 10-second H.264 + silent AAC MP4 containing the rendered HUD card
/// so `AVPlayerViewController` + PiP works reliably on all iOS versions.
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

                let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
                videoInput.expectsMediaDataInRealTime = false

                let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: videoInput,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: Int(size.width),
                        kCVPixelBufferHeightKey as String: Int(size.height)
                    ]
                )

                let audioSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64000
                ]
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                audioInput.expectsMediaDataInRealTime = false

                guard writer.canAdd(videoInput) else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                writer.add(videoInput)

                let hasAudio = writer.canAdd(audioInput)
                if hasAudio {
                    writer.add(audioInput)
                }

                guard writer.startWriting() else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                writer.startSession(atSourceTime: .zero)

                // Write video keyframes spanning 10 seconds.
                let frameSeconds: [Int64] = [0, 2, 4, 6, 8, 9]
                for sec in frameSeconds {
                    while !videoInput.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                    let time = CMTime(value: sec, timescale: 1)
                    adaptor.append(pixelBuffer, withPresentationTime: time)
                }
                videoInput.markAsFinished()

                // Write 10 seconds of silent PCM -> AAC so iOS treats this as a real media video for PiP.
                if hasAudio {
                    for sec in 0..<10 {
                        while !audioInput.isReadyForMoreMediaData {
                            Thread.sleep(forTimeInterval: 0.005)
                        }
                        if let audioSample = makeSilentAudioSampleBuffer(secondOffset: Int64(sec)) {
                            audioInput.append(audioSample)
                        }
                    }
                    audioInput.markAsFinished()
                }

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

    private static func makeSilentAudioSampleBuffer(secondOffset: Int64) -> CMSampleBuffer? {
        let sampleRate: Double = 44100
        let frameCount: Int = 44100
        let byteCount = frameCount * 2 // 16-bit mono PCM

        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else { return nil }

        var blockBuffer: CMBlockBuffer?
        let bbStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        guard bbStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 44100),
            presentationTimeStamp: CMTime(value: secondOffset * 44100, timescale: 44100),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: CMItemCount(frameCount),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}

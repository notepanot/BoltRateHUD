import UIKit
import CoreVideo
import CoreMedia

/// Renders the BoltRate HUD card into a CVPixelBuffer / CMSampleBuffer
/// for display inside an AVSampleBufferDisplayLayer Picture-in-Picture window.
enum HUDCardRenderer {
    // 16:10 compact PiP aspect ratio (480 x 300 px) for crisp Retina text.
    static let canvasSize = CGSize(width: 480, height: 300)

    static func makeSampleBuffer(
        offer: BoltOfferSnapshot?,
        thresholds: RateThresholds,
        isBroadcastActive: Bool,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        guard let pixelBuffer = renderPixelBuffer(
            offer: offer,
            thresholds: thresholds,
            isBroadcastActive: isBroadcastActive
        ) else {
            return nil
        }

        var formatDescription: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let formatDescription else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        return sampleBuffer
    }

    private static func renderPixelBuffer(
        offer: BoltOfferSnapshot?,
        thresholds: RateThresholds,
        isBroadcastActive: Bool
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]

        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(canvasSize.width),
            Int(canvasSize.height),
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: baseAddress,
            width: Int(canvasSize.width),
            height: Int(canvasSize.height),
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }

        // Flip coordinate system for UIKit drawing.
        context.translateBy(x: 0, y: canvasSize.height)
        context.scaleBy(x: 1, y: -1)

        drawCard(offer: offer, thresholds: thresholds, isBroadcastActive: isBroadcastActive)
        return pixelBuffer
    }

    private static func drawCard(
        offer: BoltOfferSnapshot?,
        thresholds: RateThresholds,
        isBroadcastActive: Bool
    ) {
        let rect = CGRect(origin: .zero, size: canvasSize)

        // Background (#0D1412 dark slate-emerald matching user's concept)
        let bgColor = UIColor(red: 13/255, green: 20/255, blue: 18/255, alpha: 1)
        bgColor.setFill()
        UIRectFill(rect)

        let rating = offer?.rating(using: thresholds) ?? .idle
        let accentColor: UIColor = {
            switch rating {
            case .good: return UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 1)   // #22C55E
            case .fair: return UIColor(red: 245/255, green: 158/255, blue: 11/255, alpha: 1) // #F59E0B
            case .low:  return UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 1)  // #EF4444
            case .idle: return UIColor(red: 148/255, green: 163/255, blue: 184/255, alpha: 1) // #94A3B8
            }
        }()

        // Top subtle border bar
        accentColor.withAlphaComponent(0.85).setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: canvasSize.width, height: 6))

        // Top Header: "ใบงานสด" + Broadcast status / Rating badge (icon + text, not color alone)
        let headerParagraph = NSMutableParagraphStyle()
        headerParagraph.alignment = .left

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: UIColor(red: 203/255, green: 213/255, blue: 225/255, alpha: 1),
            .paragraphStyle: headerParagraph
        ]
        ("ใบงานสด" as NSString).draw(in: CGRect(x: 24, y: 20, width: 180, height: 30), withAttributes: titleAttr)

        // Status pill on top-right
        let statusSymbol: String = {
            switch rating {
            case .good: return "✓ " + rating.thaiLabel
            case .fair: return "• " + rating.thaiLabel
            case .low:  return "! " + rating.thaiLabel
            case .idle: return isBroadcastActive ? "● กำลังสแกน" : "○ รอเริ่มแชร์จอ"
            }
        }()

        let badgeRect = CGRect(x: 256, y: 18, width: 200, height: 34)
        let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: 17)
        accentColor.withAlphaComponent(0.20).setFill()
        badgePath.fill()
        accentColor.withAlphaComponent(0.75).setStroke()
        badgePath.lineWidth = 1.5
        badgePath.stroke()

        let badgeParagraph = NSMutableParagraphStyle()
        badgeParagraph.alignment = .center
        let badgeAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 18, weight: .bold),
            .foregroundColor: accentColor,
            .paragraphStyle: badgeParagraph
        ]
        (statusSymbol as NSString).draw(in: CGRect(x: 256, y: 23, width: 200, height: 26), withAttributes: badgeAttr)

        // Main Hero Number: e.g. "12.56"
        let centerParagraph = NSMutableParagraphStyle()
        centerParagraph.alignment = .center

        let rateText: String
        if let offer {
            rateText = String(format: "%.2f", offer.ratePerKm)
        } else {
            rateText = "--.--"
        }

        let heroAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 96, weight: .heavy),
            .foregroundColor: UIColor.white,
            .paragraphStyle: centerParagraph
        ]
        (rateText as NSString).draw(in: CGRect(x: 16, y: 66, width: canvasSize.width - 32, height: 110), withAttributes: heroAttr)

        // Unit label: "บาทต่อกิโลเมตร"
        let unitAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: accentColor,
            .paragraphStyle: centerParagraph
        ]
        ("บาทต่อกิโลเมตร" as NSString).draw(in: CGRect(x: 16, y: 180, width: canvasSize.width - 32, height: 30), withAttributes: unitAttr)

        // Bottom Breakdown Bar
        let dividerColor = UIColor(red: 51/255, green: 65/255, blue: 85/255, alpha: 1)
        dividerColor.setFill()
        UIRectFill(CGRect(x: 24, y: 226, width: canvasSize.width - 48, height: 1.5))

        let footerText: String
        if let offer {
            let timePart = offer.totalMinutes.map { " • \($0) นาที" } ?? ""
            footerText = String(
                format: "฿%.2f  |  %.1f km (รับ %.1f + ส่ง %.1f)%@",
                offer.fareTHB,
                offer.totalKm,
                offer.pickupKm,
                offer.dropoffKm,
                timePart
            )
        } else {
            footerText = isBroadcastActive
                ? "เปิดแอป Bolt Driver รอรับงานได้เลย"
                : "กด 'เริ่มแชร์หน้าจอ' ในแอปก่อนออกวิ่ง"
        }

        let footerAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium),
            .foregroundColor: UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 1),
            .paragraphStyle: centerParagraph
        ]
        (footerText as NSString).draw(in: CGRect(x: 16, y: 244, width: canvasSize.width - 32, height: 32), withAttributes: footerAttr)
    }
}

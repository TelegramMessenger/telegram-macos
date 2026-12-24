import AssetBytes
import MediaDecodeFFmpeg
import Foundation
import MacVideoPixels
import MediaDecodeXPC
import PlatformRasterMac
import PlatformServices

enum MediaDecodeImages {
    static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        guard aspect.isFinite, aspect > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              transform.a.isFinite, transform.b.isFinite, transform.c.isFinite, transform.d.isFinite, transform.tx.isFinite, transform.ty.isFinite else { return nil }
        let display = CGAffineTransform(scaleX: aspect, y: 1).concatenating(CGAffineTransform(a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: transform.tx, ty: -transform.ty))
        guard display.a.isFinite, display.b.isFinite else { return nil }
        let bounds = CGRect(origin: .zero, size: size).applying(display)
        guard !bounds.isInfinite, !bounds.isNull, bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              let (scale, output) = MediaDecodeFramePlan.fit(bounds.size, within: maximumSize) else { return nil }
        let normalized = display.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        return (normalized.concatenating(CGAffineTransform(scaleX: scale, y: scale)), output)
    }

    static func firstFrameImage(_ buffer: CVPixelBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                       makeTransfer: () -> PlatformVideoTransfer? = { MacVideoTransfer()?.transfer }) -> CGImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format: MediaDecodeFramePlan.Format
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_32BGRA: format = .bgra
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: format = .videoRangeNV12
        default: format = .other
        }
        guard let (display, outputSize) = firstFrameGeometry(size: CGSize(width: width, height: height), transform: transform, aspect: aspect, maximumSize: maximumSize),
              let plan = MediaDecodeFramePlan(width: width, height: height, output: outputSize, format: format,
                                              a: transform.a, b: transform.b, c: transform.c, d: transform.d) else { return nil }
        let sourceSize = plan.transferSize
        var imageTransform = display
        let decoded: CGImage
        if plan.conversion == .bgra {
            guard let image = MacVideoImages.thumbnailImage(buffer) else { return nil }
            decoded = image
        } else {
            let defaults: [(CFString, CFString)] = [
                (kCVImageBufferColorPrimariesKey, width >= 1280 || height > 576 ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C),
                (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                (kCVImageBufferYCbCrMatrixKey, width >= 1280 || height > 576 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4)
            ]
            for (key, value) in defaults where CVBufferGetAttachment(buffer, key, nil) == nil {
                CVBufferSetAttachment(buffer, key, value, .shouldPropagate)
            }
            guard let attachments = CVBufferGetAttachments(buffer, .shouldPropagate),
                  let colorSpace = MacVideoColor.displayColorSpace(attachments: attachments) ?? CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() else { return nil }
            var transferSource = buffer
            if case let .orientedNV12(rotated, resample) = plan.conversion {
                guard let (orientation, _) = firstFrameGeometry(size: sourceSize, transform: transform, aspect: 1, maximumSize: outputSize) else { return nil }
                imageTransform = orientation
                if resample {
                    guard let sampled = MacVideoImages.resampledYUV(buffer, width: width, height: height, rotated: rotated) else { return nil }
                    transferSource = sampled
                }
            }
            var rgb: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, Int(sourceSize.width), Int(sourceSize.height), kCVPixelFormatType_32BGRA, nil, &rgb) == kCVReturnSuccess, let rgb,
                  let transfer = makeTransfer(), transfer(transferSource, rgb) else { return nil }
            CVBufferSetAttachment(rgb, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
            guard let image = MacVideoImages.thumbnailImage(rgb) else { return nil }
            decoded = image
        }
        if plan.conversion != .bgra, imageTransform.isIdentity,
           decoded.width == Int(outputSize.width),
           decoded.height == Int(outputSize.height),
           Int(sourceSize.width) == decoded.width,
           Int(sourceSize.height) == decoded.height {
            return decoded
        }
        let colorSpace = decoded.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        return MacRaster.image(width: Int(outputSize.width), height: Int(outputSize.height), space: colorSpace, .bgra) { target in
            target.interpolationQuality = .low
            target.concatenate(imageTransform)
            target.draw(decoded, in: CGRect(origin: .zero, size: sourceSize))
        }
    }
}

import AssetBytes
import MediaDecodeFFmpeg
import Foundation
import MacVideoPixels
import MediaDecodeXPC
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

    static func firstFrameImage(_ buffer: MacVideoPixels.FrameBuffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                makeTransfer: () -> PlatformVideoTransfer? = { MacVideoTransfer()?.transfer }) -> PlatformImage? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format: MediaDecodeFramePlan.Format
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case MacVideoPixels.packedFormat: format = .bgra
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: format = .videoRangeNV12
        default: format = .other
        }
        guard let (display, outputSize) = firstFrameGeometry(size: CGSize(width: width, height: height), transform: transform, aspect: aspect, maximumSize: maximumSize),
              let plan = MediaDecodeFramePlan(width: width, height: height, output: outputSize, format: format,
                                              a: transform.a, b: transform.b, c: transform.c, d: transform.d) else { return nil }
        var imageTransform = display
        var resampleRotated: Bool?
        if case let .orientedNV12(rotated, resample) = plan.conversion {
            guard let (orientation, _) = firstFrameGeometry(size: plan.transferSize, transform: transform, aspect: 1, maximumSize: outputSize) else { return nil }
            imageTransform = orientation
            if resample { resampleRotated = rotated }
        }
        return MacVideoImages.firstFrameImage(buffer: buffer, sourceSize: plan.transferSize, outputSize: outputSize, transform: imageTransform,
                                              isBGRA: plan.conversion == .bgra, resampleRotated: resampleRotated, makeTransfer: makeTransfer)
    }
}

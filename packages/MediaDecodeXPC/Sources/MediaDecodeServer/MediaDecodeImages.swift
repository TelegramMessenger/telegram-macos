import AssetBytes
import MediaDecodeFFmpeg
import Foundation
import MacVideoPixels
import MediaDecodeValidation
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

    static func firstFrameImage(_ pixels: MacVideoPixels, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                makeTransfer: () -> PlatformVideoTransfer? = { MacVideoTransfer()?.transfer }) -> PlatformImage? {
        let width = pixels.width, height = pixels.height, format: MediaDecodeFramePlan.Format
        switch pixels.pixelFormat {
        case MacVideoPixels.packedFormat: format = .bgra
        case MacVideoPixels.videoRangeFormat: format = .videoRangeNV12
        default: format = .other
        }
        guard let (display, outputSize) = firstFrameGeometry(size: CGSize(width: width, height: height), transform: transform, aspect: aspect, maximumSize: maximumSize),
              let plan = MediaDecodeFramePlan(width: width, height: height, output: outputSize, format: format,
                                              a: transform.a, b: transform.b, c: transform.c, d: transform.d) else { return nil }
        guard case let .orientedNV12(rotated, resample) = plan.conversion else {
            return pixels.firstFrame(sourceSize: plan.transferSize, outputSize: outputSize, transform: display, converts: plan.conversion != .bgra, makeTransfer: makeTransfer)
        }
        guard let (orientation, _) = firstFrameGeometry(size: plan.transferSize, transform: transform, aspect: 1, maximumSize: outputSize) else { return nil }
        return pixels.firstFrame(sourceSize: plan.transferSize, outputSize: outputSize, transform: orientation, rotated: resample ? rotated : nil, makeTransfer: makeTransfer)
    }
}

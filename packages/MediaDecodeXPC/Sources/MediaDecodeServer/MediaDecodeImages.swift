import AssetBytes
import MediaDecodeFFmpeg
import Foundation
import MacVideoPixels
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices
import TelegramRust

enum MediaDecodeImages {
    static func firstFrameGeometry(size: CGSize, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> (CGAffineTransform, CGSize)? {
        guard aspect.isFinite, aspect > 0, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              transform.a.isFinite, transform.b.isFinite, transform.c.isFinite, transform.d.isFinite, transform.tx.isFinite, transform.ty.isFinite else { return nil }
        let display = CGAffineTransform(scaleX: aspect, y: 1).concatenating(CGAffineTransform(a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: transform.tx, ty: -transform.ty))
        guard display.a.isFinite, display.b.isFinite else { return nil }
        let bounds = CGRect(origin: .zero, size: size).applying(display)
        guard !bounds.isInfinite, !bounds.isNull, bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              let (scale, output) = MediaDecodeLimits.fit(bounds.size, within: maximumSize) else { return nil }
        let normalized = display.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        return (normalized.concatenating(CGAffineTransform(scaleX: scale, y: scale)), output)
    }

    static func firstFrameImage(_ pixels: MacVideoPixels, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize,
                                makeTransfer: () -> PlatformVideoTransfer? = { MacVideoTransfer()?.transfer }) -> PlatformImage? {
        let size = CGSize(width: pixels.width, height: pixels.height)
        guard let (display, output) = firstFrameGeometry(size: size, transform: transform, aspect: aspect, maximumSize: maximumSize) else { return nil }
        var request = SIMD16<Int64>()
        request[0] = Int64(pixels.width)
        request[1] = Int64(pixels.height)
        request[2] = MediaDecodeWire.word(output.width)
        request[3] = MediaDecodeWire.word(output.height)
        request[4] = MediaDecodeWire.word(transform.a)
        request[5] = MediaDecodeWire.word(transform.b)
        request[6] = MediaDecodeWire.word(transform.c)
        request[7] = MediaDecodeWire.word(transform.d)
        request[8] = Int64(pixels.pixelFormat)
        var plan = SIMD4<Double>()
        guard telegram_media_valid_planes(0, &request, 72, &plan, 24) == TELEGRAM_RUST_DONE else { return nil }
        let transferSize = CGSize(width: plan.x, height: plan.y)
        switch plan.z {
        case 0, 1:
            return pixels.firstFrame(sourceSize: transferSize, outputSize: output, transform: display, converts: plan.z == 1, makeTransfer: makeTransfer)
        case 2, 3, 4:
            guard let (orientation, _) = firstFrameGeometry(size: transferSize, transform: transform, aspect: 1, maximumSize: output) else { return nil }
            return pixels.firstFrame(sourceSize: transferSize, outputSize: output, transform: orientation, rotated: plan.z == 2 ? nil : plan.z == 4, makeTransfer: makeTransfer)
        default: return nil
        }
    }
}

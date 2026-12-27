import Foundation
import TelegramRust

public struct CallVideoBitmap: Equatable {
    public enum Order: Equatable { case bgra, rgba }

    public let width: Int
    public let height: Int
    public let order: Order
    public let bytes: [UInt8]
}

public extension CallVideoFrame {
    func bitmap(_ pixels: Pixels, size: CallVideoPictureSize? = nil, order: CallVideoBitmap.Order = .bgra) -> CallVideoBitmap? {
        guard let planes = CallVideoPlanes(self, pixels) else { return nil }
        let targetWidth = size?.width ?? planes.width, targetHeight = size?.height ?? planes.height
        let flags: Int64 = (mirrorDirection.contains(.horizontal) ? 1 : 0) | (mirrorDirection.contains(.vertical) ? 2 : 0) | (order == .rgba ? 4 : 0)
        guard let job = planes.open(targetWidth: targetWidth, targetHeight: targetHeight, angle: rotationAngle, flags: flags) else { return nil }
        defer { _ = loom_bridge_free(job.id) }
        let joined = planes.joined
        var bytes = [UInt8](repeating: 0, count: job.length)
        guard telegram_call_paint(job.id, joined, joined.count, &bytes, bytes.count) == TELEGRAM_RUST_DONE else { return nil }
        let quarter = rotationAngle == Float.pi / 2 || rotationAngle == Float.pi * 3 / 2
        return CallVideoBitmap(width: quarter ? targetHeight : targetWidth, height: quarter ? targetWidth : targetHeight, order: order, bytes: bytes)
    }
}

struct CallVideoPlanes {
    let width: Int
    let height: Int
    let pixels: CallVideoFrame.Pixels

    init?(_ frame: CallVideoFrame, _ pixels: CallVideoFrame.Pixels) {
        guard frame.fitsSoftwareRenderer, case let .biPlanar(size, chroma) = frame.pixelLayout,
              let layout = CallVideoFrame.I420Layout(width: size.width, height: size.height), layout.chroma == chroma,
              layout.acceptsI420(y: (pixels.y.count, pixels.strideY), u: (pixels.u.count, pixels.strideU), v: (pixels.v.count, pixels.strideV)) else { return nil }
        (width, height, self.pixels) = (size.width, size.height, pixels)
    }

    var joined: [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(pixels.y.count + pixels.u.count + pixels.v.count)
        bytes.append(contentsOf: pixels.y)
        bytes.append(contentsOf: pixels.u)
        bytes.append(contentsOf: pixels.v)
        return bytes
    }

    func open(targetWidth: Int, targetHeight: Int, angle: Float = 0, flags: Int64 = 0) -> (id: UInt64, length: Int)? {
        let config: [Int64] = [
            Int64(width), Int64(height), Int64(targetWidth), Int64(targetHeight),
            Int64(pixels.strideY), Int64(pixels.strideU), Int64(pixels.strideV),
            Int64(pixels.y.count), Int64(pixels.u.count), Int64(pixels.v.count),
            Int64(angle.bitPattern), flags,
        ]
        let answer = telegram_call_open(0, config, config.count * 8)
        guard let id = answer.object else { return nil }
        return (id, answer.length)
    }
}

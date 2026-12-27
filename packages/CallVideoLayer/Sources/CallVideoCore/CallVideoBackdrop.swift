import Foundation
import TelegramRust

public enum CallVideoBackdrop {
    public static let side = 128
    public static let opacity: Float = 0.2

    public static func pixels(of picture: CallVideoBitmap) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: side * side * 4)
        guard picture.width > 0, picture.height > 0, picture.width <= Int(UInt32.max), picture.height <= Int(UInt32.max) else { return result }
        let dims = (UInt64(picture.width) << 32) | UInt64(picture.height)
        _ = telegram_call_backdrop_bitmap(dims, picture.bytes, picture.bytes.count, &result, result.count)
        return result
    }

    public static func pixels(of source: CallVideoSource) -> [UInt8]? {
        guard let planes = CallVideoPlanes(source.frame, source.pixels),
              let job = planes.open(targetWidth: planes.width, targetHeight: planes.height) else { return nil }
        defer { _ = loom_bridge_free(job.id) }
        let joined = planes.joined
        var result = [UInt8](repeating: 0, count: side * side * 4)
        guard telegram_call_backdrop_frame(job.id, joined, joined.count, &result, result.count) == TELEGRAM_RUST_DONE else { return nil }
        return result
    }
}

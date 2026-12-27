import Foundation
import TelegramRust

public final class MediaPlaneBuffer {
    public enum Format: UInt32 {
        case bgra = 0x42475241
        case videoRange = 0x34323076
        case fullRange = 0x34323066
        case videoRangeAlpha = 0x76306138
    }

    public struct Color: Equatable {
        public var matrix: Int64
        public var primaries: Int64
        public var transfer: Int64
        public init(matrix: Int64 = 0, primaries: Int64 = 0, transfer: Int64 = 0) { (self.matrix, self.primaries, self.transfer) = (matrix, primaries, transfer) }
    }

    public let format: Format
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]
    public var color = Color()
    public var lease: AnyObject?

    public static func byteCount(_ format: Format, width: Int, height: Int) -> Int {
        guard format != .bgra else { return width * height * 4 }
        let luma = width * height, row = (width + 1) / 2 * 2, chroma = row * ((height + 1) / 2)
        return luma + chroma + (format == .videoRangeAlpha ? luma : 0)
    }

    public init?(format: Format, width: Int, height: Int, bytes: [UInt8]) {
        guard MediaDecodeLimits.validDimensions(width: width, height: height), bytes.count == Self.byteCount(format, width: width, height: height) else { return nil }
        (self.format, self.width, self.height, self.bytes) = (format, width, height, bytes)
    }

    public func bgra(premultiplied: Bool = true, processors: Int = 1, turns: Int = 0) -> [UInt8] {
        guard format != .bgra || turns % 4 != 0 else { return bytes }
        let config: [Int64] = [Int64(format.rawValue), Int64(width), Int64(height), color.matrix, color.primaries, color.transfer, premultiplied ? 1 : 0, Int64(max(1, processors)), Int64(turns)]
        let answer = telegram_frame_open(0, config, config.count * 8)
        var result = [UInt8](repeating: 0, count: width * height * 4)
        guard let handle = answer.object else { return result }
        defer { _ = loom_bridge_free(handle) }
        _ = telegram_frame_bgra(handle, bytes, bytes.count, &result, result.count)
        return result
    }

    static func bands(width: Int, height: Int, processors: Int) -> [Range<Int>] {
        let count = max(1, min(processors, 8, width * height / 262_144)), pairs = (height + 1) / 2
        return (0 ..< count).map { pairs * $0 / count * 2 ..< min(height, pairs * ($0 + 1) / count * 2) }
    }
}

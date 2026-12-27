import Foundation
import TelegramRust

package struct LottieFrameIndex: Encodable {
    package struct Entry: Encodable {
        package let offset: Int
        package let length: Int
        var finished: Bool
    }

    package var dest: [Int: Entry] = [:]
    package var fps: Int32 = 0
    package var startFrame: Int32 = 0
    package var endFrame: Int32 = 0

    package init() {}

    private static func read32(_ bytes: [UInt8], at offset: Int) -> Int32 {
        Int32(bitPattern: UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
    }

    private static func read64(_ bytes: [UInt8], at offset: Int) -> Int64 {
        let lo = UInt64(bytes[offset]) | UInt64(bytes[offset + 1]) << 8 | UInt64(bytes[offset + 2]) << 16 | UInt64(bytes[offset + 3]) << 24
        let hi = UInt64(bytes[offset + 4]) | UInt64(bytes[offset + 5]) << 8 | UInt64(bytes[offset + 6]) << 16 | UInt64(bytes[offset + 7]) << 24
        return Int64(bitPattern: lo | (hi << 32))
    }

    package static func decode(_ data: Data, frameSize: Int) -> Self? {
        guard frameSize > 0, !data.isEmpty else { return nil }
        let raw = [UInt8](data)
        guard let bytes = telegram_sticker_index_decode(UInt64(frameSize), raw, raw.count).bytes, bytes.count >= 16 else { return nil }
        let count = Int(UInt32(bitPattern: read32(bytes, at: 12)))
        guard bytes.count == 16 + count * 32 else { return nil }
        var index = Self()
        index.fps = read32(bytes, at: 0)
        index.startFrame = read32(bytes, at: 4)
        index.endFrame = read32(bytes, at: 8)
        index.dest.reserveCapacity(count)
        for slot in 0 ..< count {
            let base = 16 + slot * 32
            index.record(Int(read64(bytes, at: base)), offset: Int(read64(bytes, at: base + 8)),
                         length: Int(read64(bytes, at: base + 16)), finished: read64(bytes, at: base + 24) != 0)
        }
        return index
    }

    package mutating func record(_ frame: Int, offset: Int, length: Int, finished: Bool) {
        dest[frame] = Entry(offset: offset, length: length, finished: finished)
    }

    package var isComplete: Bool {
        get { !dest.isEmpty && dest.values.allSatisfy(\.finished) }
        set { for frame in dest.keys { dest[frame]?.finished = newValue } }
    }
}

import Foundation
import TelegramRust

enum ChatAgentMarkupCodec {
    private static func put(_ value: Int, into bytes: inout [UInt8]) {
        let v = UInt64(value)
        bytes.append(UInt8(truncatingIfNeeded: v))
        bytes.append(UInt8(truncatingIfNeeded: v >> 8))
        bytes.append(UInt8(truncatingIfNeeded: v >> 16))
        bytes.append(UInt8(truncatingIfNeeded: v >> 24))
        bytes.append(UInt8(truncatingIfNeeded: v >> 32))
        bytes.append(UInt8(truncatingIfNeeded: v >> 40))
        bytes.append(UInt8(truncatingIfNeeded: v >> 48))
        bytes.append(UInt8(truncatingIfNeeded: v >> 56))
    }

    private static func u64(_ bytes: [UInt8], at i: Int) -> Int {
        let lo = UInt64(bytes[i]) | (UInt64(bytes[i + 1]) << 8) | (UInt64(bytes[i + 2]) << 16) | (UInt64(bytes[i + 3]) << 24)
        let hi = UInt64(bytes[i + 4]) | (UInt64(bytes[i + 5]) << 8) | (UInt64(bytes[i + 6]) << 16) | (UInt64(bytes[i + 7]) << 24)
        return Int(lo | (hi << 32))
    }

    static func encode(_ text: String, ranges: [Range<Int>]) -> String? {
        guard !ranges.isEmpty else { return text }
        var input: [UInt8] = []
        input.reserveCapacity(8 + ranges.count * 16 + text.utf8.count)
        put(ranges.count, into: &input)
        for range in ranges {
            guard range.lowerBound >= 0, range.lowerBound < range.upperBound else { return nil }
            put(range.lowerBound, into: &input)
            put(range.upperBound, into: &input)
        }
        input.append(contentsOf: text.utf8)
        let perTag = ranges.count <= 1000 ? 13 : 48
        var output = [UInt8](repeating: 0, count: 8 + text.utf8.count * 2 + ranges.count * perTag)
        guard telegram_agent_markup_encode(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        let length = u64(output, at: 0)
        guard length >= 0, 8 + length <= output.count else { return nil }
        return String(decoding: output[8 ..< 8 + length], as: UTF8.self)
    }

    static func decode(_ marked: String, count: Int) -> (text: String, ranges: [Range<Int>])? {
        guard count >= 0, count <= 1000 else { return nil }
        var input: [UInt8] = []
        input.reserveCapacity(8 + marked.utf8.count)
        put(count, into: &input)
        input.append(contentsOf: marked.utf8)
        let textOffset = 8 + count * 16
        var output = [UInt8](repeating: 0, count: textOffset + marked.utf8.count)
        guard telegram_agent_markup_decode(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        let length = u64(output, at: 0)
        guard length >= 0, textOffset + length <= output.count else { return nil }
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(count)
        for index in 0 ..< count {
            let base = 8 + index * 16
            ranges.append(u64(output, at: base) ..< u64(output, at: base + 8))
        }
        return (String(decoding: output[textOffset ..< textOffset + length], as: UTF8.self), ranges)
    }
}

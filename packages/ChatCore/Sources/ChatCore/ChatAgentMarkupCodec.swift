import Foundation
import TelegramRust

enum ChatAgentMarkupCodec {
    static func encode(_ text: String, ranges: [Range<Int>]) -> String? {
        guard !ranges.isEmpty else { return text }
        var input: [UInt8] = []
        input.reserveCapacity(8 + ranges.count * 16 + text.utf8.count)
        input.append(littleEndian: ranges.count)
        for range in ranges {
            guard range.lowerBound >= 0, range.lowerBound < range.upperBound else { return nil }
            input.append(littleEndian: range.lowerBound)
            input.append(littleEndian: range.upperBound)
        }
        input.append(contentsOf: text.utf8)
        let perTag = ranges.count <= 1000 ? 13 : 48
        var output = [UInt8](repeating: 0, count: 8 + text.utf8.count * 2 + ranges.count * perTag)
        guard telegram_agent_markup_encode(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        var reader = TelegramRustReader(output)
        guard let length: Int = reader.word(), length >= 0, 8 + length <= output.count else { return nil }
        return String(decoding: output[8 ..< 8 + length], as: UTF8.self)
    }

    static func decode(_ marked: String, count: Int) -> (text: String, ranges: [Range<Int>])? {
        guard count >= 0, count <= 1000 else { return nil }
        var input: [UInt8] = []
        input.reserveCapacity(8 + marked.utf8.count)
        input.append(littleEndian: count)
        input.append(contentsOf: marked.utf8)
        let textOffset = 8 + count * 16
        var output = [UInt8](repeating: 0, count: textOffset + marked.utf8.count)
        guard telegram_agent_markup_decode(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        var reader = TelegramRustReader(output)
        guard let length: Int = reader.word(), length >= 0, textOffset + length <= output.count else { return nil }
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let lower: Int = reader.word(), let upper: Int = reader.word() else { return nil }
            ranges.append(lower ..< upper)
        }
        return (String(decoding: output[textOffset ..< textOffset + length], as: UTF8.self), ranges)
    }
}

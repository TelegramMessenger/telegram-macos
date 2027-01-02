import Foundation
import TelegramRust

package enum ChatInputDictationText {
    private static func ask(_ operation: UInt64, _ texts: String..., numbers: [Int] = []) -> TelegramRustReader {
        var input: [UInt8] = []
        for text in texts { input.append(counted: text.utf8) }
        for number in numbers { input.append(littleEndian: UInt64(number)) }
        return TelegramRustReader(telegram_speech_routing_codes(operation, input, input.count).bytes ?? [])
    }

    package static func insertion(prefix: String, transcript: String, consumed: String = "", suffix: String) -> String {
        var answer = ask(14, prefix, transcript, consumed, suffix)
        return answer.string() ?? ""
    }

    package static func join(_ head: String, _ tail: String) -> String {
        var answer = ask(15, head, tail)
        return answer.string() ?? head + tail
    }

    package static func enhanceableText(_ segment: String) -> String? {
        var answer = ask(16, segment)
        return answer.string()
    }

    package static func changes(from old: String, to new: String, at location: Int, selection: Range<Int>) -> (selection: Range<Int>, changed: [NSRange]) {
        var answer = ask(17, old, new, numbers: [location, selection.lowerBound, selection.upperBound])
        var ranges: [NSRange] = []
        while let start = answer.u64(), let end = answer.u64() { ranges.append(NSRange(Int(start) ..< Int(end))) }
        guard let moved = ranges.first.flatMap(Range.init) else { return (selection, []) }
        return (moved, Array(ranges.dropFirst()))
    }

    package static func sessionRange(_ inserted: NSRange, from sessionStart: Int?) -> NSRange {
        guard let sessionStart, sessionStart <= inserted.location else { return inserted }
        return NSRange(location: sessionStart, length: NSMaxRange(inserted) - sessionStart)
    }
}

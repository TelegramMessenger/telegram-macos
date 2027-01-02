import Foundation
import TelegramRust

enum PreviewEdits {
    typealias Moved = (units: [UInt16], marks: [[Range<Int>]], added: [(index: Int, original: Range<Int>, moved: Range<Int>?)], ranges: [Range<Int>?])

    static func edit(_ units: [UInt16], _ backToFront: [(range: NSRange, text: String)], inherits: Bool,
                     marks: [(range: Range<Int>, keep: Bool, whole: Bool)], ranges: [Range<Int>]) -> Moved? {
        var input: [UInt8] = [73]
        input.append(positions: inherits ? 1 : 0, units.count)
        for unit in units { input.append(littleEndian: unit) }
        input.append(position: backToFront.count)
        for edit in backToFront {
            input.append(positions: edit.range.location, edit.range.length)
            input.append(counted: edit.text.utf8)
        }
        input.append(position: marks.count)
        for mark in marks {
            input.append(positions: mark.range.lowerBound, mark.range.upperBound, mark.keep ? 1 : 0, mark.whole ? 1 : 0)
        }
        input.append(position: ranges.count)
        for range in ranges { input.append(positions: range.lowerBound, range.upperBound) }
        guard var reply = reply(input), let length = reply.items(of: 2) else { return nil }
        var result: Moved = ([], [], [], [])
        for _ in 0 ..< length {
            guard let unit = reply.word(UInt16.self) else { return nil }
            result.units.append(unit)
        }
        for _ in marks {
            guard let count = reply.items(of: 8) else { return nil }
            var parts: [Range<Int>] = []
            for _ in 0 ..< count {
                guard let part = reply.range(within: length) else { return nil }
                parts.append(part)
            }
            result.marks.append(parts)
        }
        guard let count = reply.items(of: 16) else { return nil }
        for _ in 0 ..< count {
            guard let index = reply.position(), index < backToFront.count,
                  let original = reply.range(within: units.count), let moved = reply.kept(within: length) else { return nil }
            result.added.append((index, original, moved))
        }
        for _ in ranges {
            guard let moved = reply.kept(within: length) else { return nil }
            result.ranges.append(moved)
        }
        return reply.offset == reply.bytes.count ? result : nil
    }

    static func delete(_ text: String, _ cuts: [NSRange], ranges: [NSRange]) -> (text: String, ranges: [NSRange?])? {
        var input: [UInt8] = [74]
        input.append(counted: text.utf8)
        for list in [cuts, ranges] {
            input.append(position: list.count)
            for range in list { input.append(positions: range.location, range.length) }
        }
        guard var reply = reply(input), let edited = reply.string() else { return nil }
        var moved: [NSRange?] = []
        for _ in ranges {
            guard let range = reply.kept(within: edited.utf16.count) else { return nil }
            moved.append(range.map(NSRange.init))
        }
        return reply.offset == reply.bytes.count ? (edited, moved) : nil
    }

    private static func reply(_ input: [UInt8]) -> TelegramRustReader? {
        telegram_helper_rules(0, input, input.count).bytes.map(TelegramRustReader.init)
    }
}

private extension [UInt8] {
    mutating func append(position: Int) {
        append(littleEndian: Int32(clamping: position))
    }

    mutating func append(positions: Int...) {
        for position in positions { append(position: position) }
    }
}

private extension TelegramRustReader {
    mutating func position() -> Int? {
        u32().map(Int.init)
    }

    mutating func range(within length: Int) -> Range<Int>? {
        guard let lower = position(), let upper = position(), lower <= upper, upper <= length else { return nil }
        return lower ..< upper
    }

    mutating func kept(within length: Int) -> Range<Int>?? {
        switch u32() {
        case 0: return .some(nil)
        case 1: return range(within: length).map { .some($0) }
        default: return nil
        }
    }
}

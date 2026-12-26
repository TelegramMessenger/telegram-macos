import Foundation

enum ChatAgentMarkupCodec {
    private struct ParsedTag {
        let isClosing: Bool
        let index: Int
        let next: String.UTF8View.Index
    }

    static func encode(_ text: String, ranges: [Range<Int>]) -> String? {
        guard !ranges.isEmpty else { return text }
        let utf16 = text.utf16
        let length = utf16.count
        guard ranges.allSatisfy({ !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= length }) else { return nil }
        let ordered = ranges.indices.sorted { lhs, rhs in
            let left = ranges[lhs], right = ranges[rhs]
            if left.lowerBound != right.lowerBound { return left.lowerBound < right.lowerBound }
            if left.upperBound != right.upperBound { return left.upperBound > right.upperBound }
            return lhs < rhs
        }
        var active: [Int] = []
        active.reserveCapacity(ranges.count)
        for index in ordered {
            let range = ranges[index]
            while let end = active.last, end <= range.lowerBound { active.removeLast() }
            if let end = active.last, range.upperBound > end { return nil }
            active.append(range.upperBound)
        }
        active.removeAll(keepingCapacity: true)
        var result = ""
        result.reserveCapacity(text.utf8.count + ranges.count * 10)
        var cursor = utf16.startIndex
        var offset = 0
        func appendTag(_ index: Int, opening: Bool, at position: Int) {
            if position > offset {
                let next = utf16.index(cursor, offsetBy: position - offset)
                appendUTF16Slice(utf16[cursor ..< next], to: &result)
                cursor = next
                offset = position
            }
            result.append(opening ? "<f" : "</f")
            result.append(String(index))
            result.append(">")
        }

        for index in ordered {
            let range = ranges[index]
            while let previous = active.last, ranges[previous].upperBound <= range.lowerBound {
                appendTag(previous, opening: false, at: ranges[previous].upperBound)
                active.removeLast()
            }
            appendTag(index, opening: true, at: range.lowerBound)
            active.append(index)
        }
        for index in active.reversed() {
            appendTag(index, opening: false, at: ranges[index].upperBound)
        }
        if cursor < utf16.endIndex {
            appendUTF16Slice(utf16[cursor ..< utf16.endIndex], to: &result)
        }
        return result
    }

    static func decode(_ marked: String, count: Int) -> (text: String, ranges: [Range<Int>])? {
        guard count >= 0 else {
            return nil
        }
        let utf8 = marked.utf8
        var text = ""
        text.reserveCapacity(utf8.count)
        var utf16Length = 0
        var chunkStart = utf8.startIndex
        var cursor = utf8.startIndex
        var starts = [Int](repeating: -1, count: count)
        var closed = [Range<Int>?](repeating: nil, count: count)
        var closedCount = 0
        var stack: [Int] = []
        stack.reserveCapacity(min(count, 16))
        while cursor < utf8.endIndex {
            let byte = utf8[cursor]
            if byte == 60, let tag = parseTag(in: utf8, at: cursor) {
                guard tag.index < count else {
                    return nil
                }
                if chunkStart < cursor {
                    text.append(contentsOf: marked[chunkStart ..< cursor])
                }
                if tag.isClosing {
                    guard stack.last == tag.index else {
                        return nil
                    }
                    let start = starts[tag.index]
                    guard start >= 0, utf16Length > start else {
                        return nil
                    }
                    stack.removeLast()
                    closed[tag.index] = start ..< utf16Length
                    closedCount += 1
                } else {
                    guard starts[tag.index] < 0 else {
                        return nil
                    }
                    starts[tag.index] = utf16Length
                    stack.append(tag.index)
                }
                cursor = tag.next
                chunkStart = cursor
                continue
            }
            if (byte & 0xC0) != 0x80 {
                utf16Length += byte >= 0xF0 ? 2 : 1
            }
            utf8.formIndex(after: &cursor)
        }
        guard stack.isEmpty, closedCount == count else {
            return nil
        }
        if chunkStart < utf8.endIndex {
            text.append(contentsOf: marked[chunkStart ..< utf8.endIndex])
        }
        var resolved: [Range<Int>] = []
        resolved.reserveCapacity(count)
        for range in closed {
            guard let range else {
                return nil
            }
            resolved.append(range)
        }
        return (text, resolved)
    }

    private static func appendUTF16Slice(_ slice: String.UTF16View.SubSequence, to output: inout String) {
        if let string = String(slice) {
            output.append(string)
        } else {
            output.append(String(decoding: slice, as: UTF16.self))
        }
    }

    private static func parseTag(in utf8: String.UTF8View, at start: String.UTF8View.Index) -> ParsedTag? {
        var i = utf8.index(after: start)
        let end = utf8.endIndex
        guard i < end else { return nil }
        let isClosing: Bool
        if utf8[i] == 47 {
            isClosing = true
            utf8.formIndex(after: &i)
            guard i < end else { return nil }
        } else {
            isClosing = false
        }
        guard utf8[i] == 102 else { return nil }
        utf8.formIndex(after: &i)
        var digits = 0
        var value = 0
        while i < end, digits < 3 {
            let b = utf8[i]
            guard b >= 48 && b <= 57 else { break }
            value = value * 10 + Int(b - 48)
            digits += 1
            utf8.formIndex(after: &i)
        }
        guard digits > 0, i < end, utf8[i] == 62 else { return nil }
        return ParsedTag(isClosing: isClosing, index: value, next: utf8.index(after: i))
    }
}

import Foundation

public enum ChatAgentMarkupCodec {
    private struct TagEvent {
        let position: Int
        let isOpen: Bool
        let length: Int
        let index: Int
    }

    private struct ParsedTag {
        let isClosing: Bool
        let index: Int
        let next: String.UTF8View.Index
    }

    public static func encode(_ text: String, ranges: [Range<Int>]) -> String? {
        guard !ranges.isEmpty else {
            return text
        }
        let utf16 = text.utf16
        let totalLength = utf16.count
        guard rangesAreValidAndWellNested(ranges, totalLength: totalLength) else {
            return nil
        }
        var events: [TagEvent] = []
        events.reserveCapacity(ranges.count * 2)
        for (index, range) in ranges.enumerated() {
            let length = range.count
            events.append(TagEvent(position: range.lowerBound, isOpen: true, length: length, index: index))
            events.append(TagEvent(position: range.upperBound, isOpen: false, length: length, index: index))
        }
        events.sort { lhs, rhs in
            if lhs.position != rhs.position { return lhs.position < rhs.position }
            if lhs.isOpen != rhs.isOpen { return !lhs.isOpen }
            if lhs.isOpen {
                return lhs.length != rhs.length ? lhs.length > rhs.length : lhs.index < rhs.index
            }
            return lhs.length != rhs.length ? lhs.length < rhs.length : lhs.index > rhs.index
        }
        var result = ""
        result.reserveCapacity(text.utf8.count + ranges.count * 10)
        var previousOffset = 0
        var cursor = utf16.startIndex
        for event in events {
            if event.position > previousOffset {
                let next = utf16.index(cursor, offsetBy: event.position - previousOffset)
                appendUTF16Slice(utf16[cursor ..< next], to: &result)
                cursor = next
                previousOffset = event.position
            }
            if event.isOpen {
                result.append("<f")
            } else {
                result.append("</f")
            }
            result.append(String(event.index))
            result.append(">")
        }
        if cursor < utf16.endIndex {
            appendUTF16Slice(utf16[cursor ..< utf16.endIndex], to: &result)
        }
        return result
    }

    public static func decode(_ marked: String, count: Int) -> (text: String, ranges: [Range<Int>])? {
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

    private static func rangesAreValidAndWellNested(_ ranges: [Range<Int>], totalLength: Int) -> Bool {
        for range in ranges {
            if range.lowerBound < 0 || range.upperBound > totalLength || range.isEmpty {
                return false
            }
        }
        var order = Array(ranges.indices)
        order.sort { lhs, rhs in
            let a = ranges[lhs], b = ranges[rhs]
            if a.lowerBound != b.lowerBound { return a.lowerBound < b.lowerBound }
            if a.upperBound != b.upperBound { return a.upperBound > b.upperBound }
            return lhs < rhs
        }
        var activeEnds: [Int] = []
        activeEnds.reserveCapacity(ranges.count)
        for index in order {
            let range = ranges[index]
            while let top = activeEnds.last, top <= range.lowerBound {
                activeEnds.removeLast()
            }
            if let enclosingEnd = activeEnds.last, range.upperBound > enclosingEnd {
                return false
            }
            activeEnds.append(range.upperBound)
        }
        return true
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

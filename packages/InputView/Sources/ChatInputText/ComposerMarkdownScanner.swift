import Foundation

package struct ComposerMarkdownMatch {
    package let range: NSRange
    package let delimitedRange: NSRange
    package let groups: [NSRange]

    package func range(at index: Int) -> NSRange {
        return index == 0 ? range : groups[index - 1]
    }
}

package struct ComposerMarkdownScanner {
    private static let backtick: UInt16 = 0x60

    package static func mayContainMarkup(_ text: String) -> Bool {
        text.utf8.contains { byte in
            switch byte {
            case UInt8(ascii: "`"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "|"):
                return true
            default:
                return false
            }
        }
    }

    private enum Delimiter: Int, CaseIterable {
        case code, bold, italic, strike, spoiler

        init?(at index: Int, in units: [UInt16]) {
            let unit = units[index]
            if unit == ComposerMarkdownScanner.backtick {
                self = .code
                return
            }
            guard index + 1 < units.count, units[index + 1] == unit else { return nil }
            switch unit {
            case 0x2A: self = .bold
            case 0x5F: self = .italic
            case 0x7E: self = .strike
            case 0x7C: self = .spoiler
            default: return nil
            }
        }

        var width: Int { self == .code ? 1 : 2 }
    }

    private static let missing = NSRange(location: NSNotFound, length: 0)

    private let units: [UInt16]
    private let length: Int
    private let backtickRuns: [Int]
    private let fenceClosers: [Int: [Int]]
    private let inlineClosers: [Int]

    package init(_ string: NSString) {
        let length = string.length
        var units = [UInt16](repeating: 0, count: length)
        if length > 0 {
            string.getCharacters(&units, range: NSRange(location: 0, length: length))
        }
        self.length = length
        self.units = units

        var backtickRuns = [Int](repeating: 0, count: length + 1)
        for index in units.indices.reversed() where units[index] == Self.backtick {
            backtickRuns[index] = backtickRuns[index + 1] + 1
        }
        var fenceClosers: [Int: [Int]] = [:]
        var inlineClosers = [Int](repeating: length, count: length)
        var nextInlineBoundary = [Int](repeating: 0, count: Delimiter.allCases.count)
        for position in 0 ..< length {
            let count = backtickRuns[position]
            if count >= 3, Self.fenceTrailing(units, length, at: position + count) != nil {
                fenceClosers[count, default: []].append(position)
            }
            guard let delimiter = Delimiter(at: position, in: units) else { continue }
            let body = position + delimiter.width
            guard body < length, units[body] != 0x0A else { continue }
            var closing = nextInlineBoundary[delimiter.rawValue]
            if closing <= body {
                closing = body + 1
                while closing < length, units[closing] != 0x0A {
                    if units[closing] == units[position], Delimiter(at: closing, in: units) == delimiter,
                       Self.trailing(units, length, at: closing + delimiter.width) != nil {
                        break
                    }
                    closing += 1
                }
                nextInlineBoundary[delimiter.rawValue] = closing
            }
            if closing < length, units[closing] != 0x0A {
                inlineClosers[position] = closing
            }
        }
        self.backtickRuns = backtickRuns
        self.fenceClosers = fenceClosers
        self.inlineClosers = inlineClosers
    }

    package static func isSpace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09 ... 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000 ... 0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }

    package static func isLineTerminator(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x0A ... 0x0D, 0x85, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }

    private static func isTrailing(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x2E, 0x2C, 0x3A, 0x3F, 0x21, 0x3B:
            return true
        default:
            return isSpace(unit)
        }
    }

    private static func trailing(_ units: [UInt16], _ length: Int, at index: Int) -> NSRange? {
        if index >= length {
            return NSRange(location: length, length: 0)
        }
        if isTrailing(units[index]) {
            return NSRange(location: index, length: 1)
        }
        if isLineTerminator(units[index]) {
            return NSRange(location: index, length: 0)
        }
        return nil
    }

    private static func fenceTrailing(_ units: [UInt16], _ length: Int, at index: Int) -> NSRange? {
        if let trailing = trailing(units, length, at: index) {
            return trailing
        }
        return units[index] == backtick ? nil : NSRange(location: index, length: 0)
    }

    private func fenceCloser(count: Int, from start: Int) -> Int? {
        guard let positions = fenceClosers[count] else {
            return nil
        }
        var low = 0
        var high = positions.count
        while low < high {
            let middle = (low + high) / 2
            if positions[middle] < start {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < positions.count ? positions[low] : nil
    }

    private func fence(lead: NSRange, opening: Int) -> ComposerMarkdownMatch? {
        let run = backtickRuns[opening]
        let counts = (run >= 5 ? [run] : []) + [4, 3].filter { run >= $0 }
        for count in counts {
            let body = opening + count
            guard body < length, let closingIndex = fenceCloser(count: count, from: body + 1), let trailing = Self.fenceTrailing(units, length, at: closingIndex + count) else {
                continue
            }
            let closing = NSRange(location: closingIndex, length: count)
            let groups = [lead, NSRange(location: opening, length: count), NSRange(location: body, length: closingIndex - body), closing, trailing, Self.missing, Self.missing, Self.missing, Self.missing]
            return ComposerMarkdownMatch(range: NSRange(location: lead.location, length: NSMaxRange(trailing) - lead.location),
                                         delimitedRange: NSRange(location: opening, length: NSMaxRange(closing) - opening), groups: groups)
        }
        return nil
    }

    private func inline(lead: NSRange, opening: Int, delimiter: Delimiter) -> ComposerMarkdownMatch? {
        let width = delimiter.width
        let body = opening + width
        let closingIndex = inlineClosers[opening]
        guard closingIndex < length, let trailing = Self.trailing(units, length, at: closingIndex + width) else {
            return nil
        }
        let groups = [Self.missing, Self.missing, Self.missing, Self.missing, Self.missing, lead, NSRange(location: opening, length: width), NSRange(location: body, length: closingIndex - body), trailing]
        return ComposerMarkdownMatch(range: NSRange(location: lead.location, length: NSMaxRange(trailing) - lead.location),
                                     delimitedRange: NSRange(location: opening, length: closingIndex + width - opening), groups: groups)
    }

    package func firstMatch(anchorStart: Int, from start: Int) -> ComposerMarkdownMatch? {
        guard start < length else { return nil }
        for position in start ..< length {
            let hasLeadingSpace = Self.isSpace(units[position])
            let opening = hasLeadingSpace ? position + 1 : position
            guard opening < length else { break }
            guard let delimiter = Delimiter(at: opening, in: units) else { continue }
            let atLineStart = position == anchorStart || (position > 0 && Self.isLineTerminator(units[position - 1]))
            let lead = NSRange(location: position, length: opening - position)
            if delimiter == .code, backtickRuns[opening] >= 3 {
                let afterBacktick = position > anchorStart && units[position - 1] == Self.backtick
                if hasLeadingSpace || atLineStart || !afterBacktick, let match = fence(lead: lead, opening: opening) {
                    return match
                }
            }
            if hasLeadingSpace || atLineStart, let match = inline(lead: lead, opening: opening, delimiter: delimiter) {
                return match
            }
        }
        return nil
    }
}

extension UInt8 {
    var isMarkdownDigit: Bool { self &- 0x30 < 10 }
    var isMarkdownLetter: Bool { (self | 0x20) &- 0x61 < 26 }
    var isMarkdownAlphanumeric: Bool { isMarkdownDigit || isMarkdownLetter }
    var isMarkdownBlank: Bool { self == 0x20 || self == 0x09 }
    var isMarkdownSpace: Bool { self == 0x20 || self == 0x09 || self == 0x0a || self == 0x0d }
    var isMarkdownPunctuation: Bool { self > 0x20 && self < 0x7f && !isMarkdownAlphanumeric }
}

extension Unicode.Scalar {
    var isMarkdownSpace: Bool {
        value < 0x80 ? value == 0x20 || (0x09 ... 0x0a).contains(value) || (0x0c ... 0x0d).contains(value) : properties.generalCategory == .spaceSeparator
    }

    var isMarkdownPunctuation: Bool {
        if value < 0x80 { return UInt8(value).isMarkdownPunctuation }
        switch properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }
}

extension Array where Element == UInt8 {
    func byte(_ index: Int) -> UInt8? { index >= 0 && index < count ? self[index] : nil }

    func starts(with text: String, at index: Int) -> Bool {
        index >= 0 && index <= count && self[index...].starts(with: text.utf8)
    }

    func markdownTrimmed(_ range: Range<Int>) -> Range<Int> {
        var lower = range.lowerBound, upper = range.upperBound
        while lower < upper, self[lower].isMarkdownSpace { lower += 1 }
        while upper > lower, self[upper - 1].isMarkdownSpace { upper -= 1 }
        return lower ..< upper
    }

    func scalar(before index: Int) -> Unicode.Scalar {
        var start = index - 1
        while start > 0, self[start] & 0xc0 == 0x80 { start -= 1 }
        return start < 0 ? "\n" : scalar(at: start)
    }

    func scalar(at index: Int) -> Unicode.Scalar {
        guard index < count else { return "\n" }
        return String(decoding: self[index ..< Swift.min(index + 4, count)], as: UTF8.self).unicodeScalars.first ?? "\n"
    }

    func markdownEscape(at index: Int) -> UInt8? {
        guard index + 1 < count, self[index] == UInt8(ascii: "\\"), self[index + 1].isMarkdownPunctuation else { return nil }
        return self[index + 1]
    }

    func markdownReference(at index: Int) -> (value: Unicode.Scalar, end: Int)? {
        guard byte(index) == UInt8(ascii: "&"), let first = byte(index + 1) else { return nil }
        if first != UInt8(ascii: "#") {
            var end = index + 1
            while end < count, end - index <= DocumentHTMLReference.longestName, self[end].isMarkdownAlphanumeric { end += 1 }
            guard byte(end) == UInt8(ascii: ";") else { return nil }
            return DocumentHTMLReference.scalar(named: self[index + 1 ..< end]).map { ($0, end + 1) }
        }
        let isHex = byte(index + 2).map { $0 | 0x20 } == UInt8(ascii: "x")
        let start = index + (isHex ? 3 : 2)
        var end = start
        while end < count, end - start < (isHex ? 7 : 8), isHex ? Character(Unicode.Scalar(self[end])).isHexDigit : self[end].isMarkdownDigit { end += 1 }
        guard end > start, byte(end) == UInt8(ascii: ";"), let value = UInt32(String(decoding: self[start ..< end], as: UTF8.self), radix: isHex ? 16 : 10) else { return nil }
        return (value == 0 ? "\u{fffd}" : Unicode.Scalar(value) ?? "\u{fffd}", end + 1)
    }

    func markdownUnescaped(_ range: Range<Int>) -> [UInt8] {
        let decoded = markdownDecoded(range)
        var result: [UInt8] = []
        result.reserveCapacity(decoded.count)
        var index = 0
        while index < decoded.count {
            if decoded.markdownEscape(at: index) != nil { index += 1 }
            result.append(decoded[index])
            index += 1
        }
        return result
    }

    func markdownDecoded(_ range: Range<Int>) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(range.count)
        var index = range.lowerBound
        while index < range.upperBound {
            if let reference = markdownReference(at: index), reference.end <= range.upperBound {
                result.append(contentsOf: String(reference.value).utf8)
                index = reference.end
            } else {
                result.append(self[index])
                index += 1
            }
        }
        return result
    }
}

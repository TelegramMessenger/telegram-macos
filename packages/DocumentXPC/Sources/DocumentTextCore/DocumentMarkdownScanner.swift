import Foundation

public enum DocumentMarkdownScanner {
    public typealias RawTag = (range: NSRange, name: NSRange)

    public static func content(of line: String) -> (content: String, ending: String) {
        line.hasSuffix("\n") ? (String(line.dropLast()), "\n") : (line, "")
    }

    public static func rawTags(in line: String) -> [RawTag] {
        line.utf8.contains(60) ? rawTags(Array(line.utf16)) : []
    }

    public static func replacingFormulas(in text: String, maximumLength: Int, accept: (String) -> String?) -> String {
        guard markdownContainsFormulaTrigger(text) else { return text }
        return replacingFormulas(text, maximumLength: maximumLength, accept: accept) ?? text
    }

    static func markdownContainsFormulaTrigger(_ text: String) -> Bool {
        for byte in text.utf8 where byte == 0x24 || byte == 0x5c { return true }
        return false
    }

    static func rawTags<Units: RandomAccessCollection>(_ units: Units) -> [RawTag] where Units.Element == UInt16, Units.Index == Int {
        var tags: [RawTag] = []
        var start = units.startIndex
        while let open = units[start...].firstIndex(of: 60) {
            let first = open + (open + 1 < units.endIndex && units[open + 1] == 47 ? 2 : 1)
            start = first
            guard first < units.endIndex, isLetter(units[first]) else { continue }
            var end = first + 1
            while end < units.endIndex, isLetter(units[end]) || (48 ... 58).contains(units[end]) || units[end] == 45 { end += 1 }
            start = end
            while end > first, !endsWord(units, at: end) { end -= 1 }
            guard end > first else { continue }
            guard let close = units[end...].firstIndex(of: 62) else { break }
            tags.append((NSRange(location: open, length: close + 1 - open), NSRange(location: first, length: end - first)))
            start = close + 1
        }
        return tags
    }

    static func hasFormula<Units: RandomAccessCollection>(_ units: Units) -> Bool where Units.Element == UInt16, Units.Index == Int {
        var paren: Int?
        var isOpen = false
        var isMarked = false
        var previous: UInt16 = 0
        for index in units.indices {
            let unit = units[index]
            let next = index + 1 < units.endIndex ? units[index + 1] : nil
            switch unit {
            case 10 ... 13, 0x85, 0x2028, 0x2029:
                paren = nil
            case 92:
                if next == 41, let paren, index > paren + 2 { return true }
                if next == 40, paren == nil, previous != 92 { paren = index }
                if next.map(isLetter) == true { isMarked = true }
            case 94, 95, 123, 125:
                isMarked = true
            case 36:
                if isOpen, isMarked, !isSpace(previous), next != 36 { return true }
                isOpen = previous != 92 && previous != 36 && next.map(isSpace) == false
                isMarked = false
            default:
                break
            }
            previous = unit
        }
        return false
    }

    static func unclosedLinks<Units: RandomAccessCollection>(_ units: Units) -> [Int] where Units.Element == UInt16, Units.Index == Int {
        var unclosed: [Int] = []
        var index = units.endIndex
        var next: UInt16 = 0
        var written: UInt16 = 0
        var isTitle = false
        var closesAfterQuote = false
        var opens: Int?
        while index > units.startIndex {
            index -= 1
            let unit = units[index]
            if unit > 62, unit < 128 {
                (next, written) = (unit, unit)
                continue
            }
            let closesAfterSpace = written == 41 || written == 34 && isTitle
            if isSpace(unit) {
                opens = closesAfterSpace ? .min : nil
                next = unit
                continue
            }
            let previous = index > units.startIndex ? units[index - 1] : 0
            switch unit {
            case 34:
                (isTitle, closesAfterQuote) = (closesAfterQuote, written == 41)
            case 40:
                if previous == 93, !isSpace(next), opens.map({ $0 > 2 }) != false { unclosed.append(index) }
                if previous != 92, let count = opens { opens = count + 1 }
            case 41:
                opens = .min
            case 62:
                let closes = next == 41 || isSpace(next) && closesAfterSpace
                opens = closes ? .min : previous == 92 && opens != nil ? 0 : nil
            default:
                break
            }
            (next, written) = (unit, unit)
        }
        return unclosed
    }

    static func replacingFormulas<Text: BidirectionalCollection>(_ text: Text, maximumLength: Int, accept: (String) -> String?) -> String? where Text.Element == Character {
        var result = ""
        var copied = text.startIndex
        var index = text.startIndex
        var code: Int?
        var isEscaped = false
        var closer: (range: Range<Text.Index>, earliest: Text.Index)?
        var isClosed = true
        func replace(_ body: Range<Text.Index>, through end: Text.Index) -> Bool {
            guard let replacement = accept(String(text[body])) else { return false }
            result.append(contentsOf: text[copied ..< index])
            result += replacement
            (copied, index, isEscaped) = (end, end, false)
            return true
        }
        while index < text.endIndex {
            let character = text[index]
            if character == "`" {
                let end = text[index...].firstIndex { $0 != "`" } ?? text.endIndex
                let length = text.distance(from: index, to: end)
                code = code == length ? nil : length
                (index, isEscaped) = (end, false)
                continue
            }
            let next = text.index(after: index)
            let opens = code == nil && !isEscaped && next < text.endIndex
            isEscaped = character == "\\" && !isEscaped
            if opens, character == "\\", text[next] == "(" {
                let body = text.index(after: next)
                if isClosed, closer.map({ $0.range.lowerBound < body }) != false {
                    closer = text.firstUnescaped("\\)", from: body).map { ($0, text.index($0.lowerBound, offsetBy: -maximumLength, limitedBy: body) ?? body) }
                    isClosed = closer != nil
                }
                if let closer, body >= closer.earliest, replace(body ..< closer.range.lowerBound, through: closer.range.upperBound) { continue }
            } else if opens, character == "$", text[next] != "$", !text[next].isWhitespace, let close = text.firstUnescaped("$", from: next),
                      !text[text.index(before: close.lowerBound)].isWhitespace,
                      ![text[next], text[close.upperBound...].first ?? " "].allSatisfy(("0" ... "9").contains),
                      replace(next ..< close.lowerBound, through: close.upperBound) {
                continue
            }
            index = next
        }
        guard copied > text.startIndex else { return nil }
        result.append(contentsOf: text[copied...])
        return result
    }

    private static func isLetter(_ unit: UInt16) -> Bool {
        (65 ... 90).contains(unit & ~32)
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit < 128 ? unit == 32 || (9 ... 13).contains(unit) : Unicode.Scalar(unit)?.properties.isWhitespace == true
    }

    private static func endsWord<Units: RandomAccessCollection>(_ units: Units, at index: Int) -> Bool where Units.Element == UInt16, Units.Index == Int {
        func isWord(_ unit: UInt16) -> Bool { isLetter(unit) || (48 ... 57).contains(unit) || unit == 95 }
        guard index < units.endIndex else { return isWord(units[index - 1]) }
        guard units[index] >= 128 else { return isWord(units[index]) != isWord(units[index - 1]) }
        guard let scalar = String(decoding: units[index ..< Swift.min(index + 2, units.endIndex)], as: UTF16.self).unicodeScalars.first else { return false }
        let properties = scalar.properties
        if properties.isGraphemeExtend || properties.generalCategory == .format { return false }
        let continues = properties.isAlphabetic || [.nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .connectorPunctuation].contains(properties.generalCategory)
        return continues != isWord(units[index - 1])
    }
}

public struct DocumentMarkdownBlockFormulas<Lines: RandomAccessCollection> where Lines.Element == String, Lines.Index == Int {
    public typealias Match = (indentation: String, latex: String, ending: String, nextLine: Int)
    private typealias Closer = (line: Int, body: String, following: [Int: Int])

    private let lines: Lines
    private let isFenced: [Bool]
    private var closers: [String: Closer] = [:]

    public init(_ lines: Lines, isFenced: [Bool] = []) {
        self.lines = lines
        self.isFenced = isFenced
    }

    public mutating func match(at start: Int, maximumLength: Int) -> Match? {
        let rawLine = lines[start]
        var hasBlockPrefix = false
        for byte in rawLine.utf8 {
            if byte == 0x20 || byte == 0x09 { continue }
            hasBlockPrefix = byte == 0x24 || byte == 0x5c
            break
        }
        guard hasBlockPrefix else { return nil }
        let (content, ending) = DocumentMarkdownScanner.content(of: rawLine)
        let indentation = content.prefix { $0 == " " || $0 == "\t" }
        let text = content[indentation.endIndex...]
        guard text.hasPrefix("$$") || text.hasPrefix("\\[") else { return nil }
        let mark = text.hasPrefix("$$") ? "$$" : "\\]"
        let opening = text.dropFirst(2)
        if let close = opening.firstUnescaped(mark, from: opening.startIndex) {
            guard Self.isBlank(opening[close.upperBound...]) else { return nil }
            return (String(indentation), String(opening[..<close.lowerBound]), ending, start + 1)
        }
        let closer = closers[mark].flatMap { $0.line > start ? $0 : nil } ?? self.closer(mark, after: start, maximumLength: maximumLength)
        closers[mark] = closer
        guard let length = closer.following[start], length <= maximumLength else { return nil }
        let latex = opening + ending + lines[start + 1 ..< closer.line].joined() + closer.body
        return (String(indentation), latex, DocumentMarkdownScanner.content(of: lines[closer.line]).ending, closer.line + 1)
    }

    private func closer(_ mark: String, after start: Int, maximumLength: Int) -> Closer {
        for line in lines.indices[(start + 1)...] {
            if line < isFenced.count, isFenced[line] { return (line, "", [:]) }
            let content = DocumentMarkdownScanner.content(of: lines[line]).content
            guard let close = content.firstUnescaped(mark, from: content.startIndex) else { continue }
            guard Self.isBlank(content[close.upperBound...]) else { return (line, "", [:]) }
            let body = String(content[..<close.lowerBound])
            return (line, body, followingLengths(from: start, to: line, body: body, maximumLength: maximumLength))
        }
        return (lines.endIndex, "", [:])
    }

    private func followingLengths(from start: Int, to closer: Int, body: String, maximumLength: Int) -> [Int: Int] {
        var following: [Int: Int] = [:]
        var length = 0
        var gap = 0
        for line in (start ... closer).reversed() where length <= maximumLength {
            let text = line == closer ? body : lines[line]
            let scalars = text.unicodeScalars
            if let first = scalars.firstIndex(where: Self.isWritten), let last = scalars.lastIndex(where: Self.isWritten) {
                following[line] = length
                length += gap + text.utf16.distance(from: first, to: length == 0 ? scalars.index(after: last) : text.endIndex)
                gap = text.utf16.distance(from: text.startIndex, to: first)
            } else if length > 0 {
                gap += text.utf16.count
            }
        }
        return following
    }

    private static func isWritten(_ scalar: Unicode.Scalar) -> Bool {
        !CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func isBlank(_ text: Substring) -> Bool {
        !text.unicodeScalars.contains(where: isWritten)
    }
}

private extension Collection where Element == Character {
    func firstUnescaped(_ mark: String, from start: Index) -> Range<Index>? {
        let first = mark.first
        var index = start
        var isEscaped = false
        while index < endIndex {
            let character = self[index]
            if character == first, self[index...].starts(with: mark) {
                let end = self.index(index, offsetBy: mark.count)
                if !isEscaped { return index ..< end }
                (index, isEscaped) = (end, false)
            } else {
                isEscaped = character == "\\" && !isEscaped
                index = self.index(after: index)
            }
        }
        return nil
    }
}

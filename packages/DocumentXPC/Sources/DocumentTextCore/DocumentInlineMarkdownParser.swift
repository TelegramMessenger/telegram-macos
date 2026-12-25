import Foundation
import DocumentRecords
import TextDetection

public enum DocumentInlineMarkdownParser {
    private typealias Entity = DocumentInlineMarkdown.Entity

    public static func parse(data: Data, arriving: Bool, display: Bool = true, lockdown: DocumentMarkdownLockdown? = nil) -> DocumentInlineMarkdown? {
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let encoding: String.Encoding
        let bytes: Data
        if data.starts(with: [0xff, 0xfe]) {
            encoding = .utf16LittleEndian
            bytes = data.dropFirst(2)
        } else if data.starts(with: [0xfe, 0xff]) {
            encoding = .utf16BigEndian
            bytes = data.dropFirst(2)
        } else {
            encoding = .utf8
            bytes = data
        }
        guard let decoded = String(data: bytes, encoding: encoding) else { return nil }
        let input: [UInt8]
        if let lockdown {
            guard let sanitized = DocumentLockdownMarkdown.sanitize(decoded, labels: lockdown) else { return nil }
            input = Array(sanitized.utf8)
        } else {
            input = Array(decoded.utf8)
        }
        guard Output.units(input[...]) <= DocumentTextPolicy.maximumTextUnits else { return nil }
        var source = Source(input, holdsBackOpeningMarks: display && arriving)
        let chars = source.chars
        let count = chars.count
        let markers = DocumentInlineMarkdownParser.markers
        var out = Output(capacity: count)
        var entities: [Entity] = []
        var i = 0
        var atLineStart = true
        var isInLink = false

        while i < count {
            var plainEnd = i
            while plainEnd < count {
                let byte = chars[plainEnd]
                guard byte >= 128 || !markers[Int(byte)] else { break }
                if byte <= space || byte >= 128 {
                    isInLink = false
                } else if byte == colon && source.matches(schemeEnd, at: plainEnd) {
                    isInLink = true
                }
                plainEnd += 1
            }
            if plainEnd > i {
                out.append(chars[i ..< plainEnd])
                atLineStart = chars[plainEnd - 1] == newline
                i = plainEnd
                continue
            }
            if source.matches(fence, at: i) {
                let closing = source.find(fence, slot: fenceSlot, from: i + 3, stopAtNewline: false)
                if closing != nil || (display && source.startsLine(at: i)) {
                    let close = closing ?? count
                    var start = i + 3
                    var language: String?
                    if let lineEnd = chars[start ..< close].firstIndex(of: newline) {
                        let name = source.string(start ..< lineEnd).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.contains(" ") {
                            language = name.isEmpty ? nil : name
                            start = lineEnd + 1
                        }
                    } else if closing == nil {
                        start = close
                    }
                    var end = close
                    while end > start && chars[end - 1] == newline {
                        end -= 1
                        if end > start && chars[end - 1] == carriageReturn {
                            end -= 1
                        }
                    }
                    let begin = out.units
                    out.append(chars[start ..< end])
                    if out.units > begin {
                        entities.append(Entity(range: begin ..< out.units, type: .Pre(language: language)))
                    }
                    i = closing == nil ? count : close + 3
                    atLineStart = false
                    continue
                }
            }
            if atLineStart && chars[i] == hash {
                var level = i
                while level < count && chars[level] == hash {
                    level += 1
                }
                if level < count && chars[level] == space {
                    let lineEnd = chars[level...].firstIndex(of: newline) ?? count
                    let begin = out.units
                    out.append(chars[level + 1 ..< lineEnd])
                    if out.units > begin {
                        entities.append(Entity(range: begin ..< out.units, type: .Bold))
                    }
                    i = lineEnd
                    atLineStart = false
                    continue
                }
            }
            if chars[i] == backtick, let close = source.find(codeMark, slot: codeSlot, from: i + 1, stopAtNewline: true), close > i + 1 {
                let begin = out.units
                out.append(chars[i + 1 ..< close])
                if chars[i + 1] != letterH || !isBareUrl(source.string(i + 1 ..< close)) {
                    entities.append(Entity(range: begin ..< out.units, type: .Code))
                }
                i = close + 1
                atLineStart = false
                continue
            }
            if atLineStart && source.matches(quote, at: i) {
                let lineEnd = chars[i...].firstIndex(of: newline) ?? count
                if lineEnd > i + 2 {
                    let begin = out.units
                    out.append(chars[i + 2 ..< lineEnd])
                    entities.append(Entity(range: begin ..< out.units, type: .BlockQuote(isCollapsed: false)))
                    i = lineEnd
                    atLineStart = false
                    continue
                }
            }
            if let marker = wrapped.firstIndex(where: { source.matches($0.0, at: i) }), wrapped[marker].0 != italic || !isInLink && !source.isNameCharacter(at: i - 1), let close = source.find(wrapped[marker].0, slot: wrappedSlot + marker, from: i + 2, stopAtNewline: true), close > i + 2 {
                let begin = out.units
                out.append(chars[i + 2 ..< close])
                entities.append(Entity(range: begin ..< out.units, type: wrapped[marker].1))
                i = close + 2
                atLineStart = false
                continue
            }
            if chars[i] == openBracket, let middle = source.find(linkMiddle, slot: linkMiddleSlot, from: i + 1, stopAtNewline: true), middle > i + 1, source.labelStart(end: middle, from: i) == i, let close = source.linkEnd(open: middle + 1) {
                let written = source.linkDestination(middle + 2 ..< close)
                let begin = out.units
                out.append(chars[i + 1 ..< middle])
                if let url = translatedLink(written) {
                    entities.append(Entity(range: begin ..< out.units, type: .TextUrl(url: url)))
                }
                i = close + 1
                atLineStart = false
                continue
            }
            out.append(chars[i ... i])
            atLineStart = chars[i] == newline
            i += 1
        }

        let text = String(decoding: out.bytes, as: UTF8.self)
        let takenCount = entities.count
        lazy var written = Array(text.utf16)
        lazy var lastCloser = written.lastIndex(of: 41) ?? -1
        for match in TextDetector.matches(in: text, links: true, phoneNumbers: false) {
            let range = match.range
            guard !overlaps(entities, count: takenCount, range), let url = match.url, let safe = translatedLink(url) else { continue }
            if arriving, safe.lowercased().hasPrefix("tg:"), range.upperBound == out.units { continue }
            if arriving, url.lowercased().hasPrefix("tg:"), range.lowerBound >= 2,
               written[range.lowerBound - 2] == 93, written[range.lowerBound - 1] == 40,
               lastCloser < range.upperBound { continue }
            entities.append(Entity(range: range, type: .TextUrl(url: safe)))
            guard entities.count <= DocumentTextPolicy.maximumRuns else { return nil }
        }
        if lockdown != nil {
            entities.removeAll { if case .TextUrl = $0.type { return true }; return false }
        }
        let result = DocumentInlineMarkdown(text: text, entities: entities.sorted { $0.range.lowerBound < $1.range.lowerBound }, wantsPage: lockdown == nil && wantsPage(input))
        return result.isValid ? result : nil
    }

    private static func translatedLink(_ written: String) -> String? {
        let lower = written.lowercased()
        guard lower.hasPrefix("tg://chat") || lower.hasPrefix("tg://user") else {
            return DocumentTextPolicy.safeLink(written)
        }
        let chat = lower.hasPrefix("tg://chat?id=")
        guard chat || lower.hasPrefix("tg://user?id=") else { return nil }
        let fields = lower.dropFirst(13).split(separator: "&", omittingEmptySubsequences: false)
        func number(_ value: Substring) -> Int64? {
            guard !value.isEmpty, value.count <= 18, value.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int64(value), id > 0 else { return nil }
            return id
        }
        guard let packed = fields.first.flatMap(number), packed >> 35 < 1 << 24, fields.count <= (chat ? 2 : 1) else { return nil }
        let namespace = (packed >> 32) & 7
        let id = ((packed >> 35) << 32) | (packed & 0xffffffff)
        guard id > 0, namespace <= 2, chat || namespace == 0 else { return nil }
        var message: Int64?
        if fields.count == 2 {
            guard fields[1].hasPrefix("message="), let value = number(fields[1].dropFirst(8)), value <= Int32.max else { return nil }
            message = value
        }
        switch namespace {
        case 0:
            return chat ? "tg://openmessage?user_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "") : "tg://user?id=\(id)"
        case 1:
            return "tg://openmessage?chat_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "")
        default:
            return "tg://privatepost?channel=\(id)" + (message.map { "&post=\($0)" } ?? "")
        }
    }

    private struct Output {
        private(set) var bytes: [UInt8] = []
        private(set) var units = 0

        init(capacity: Int) {
            bytes.reserveCapacity(capacity)
        }

        mutating func append(_ part: ArraySlice<UInt8>) {
            bytes.append(contentsOf: part)
            units += Self.units(part)
        }

        static func units(_ bytes: ArraySlice<UInt8>) -> Int {
            var units = 0
            for byte in bytes { units &+= (byte & 0xc0 == 0x80 ? 0 : 1) &+ (byte < 0xf0 ? 0 : 1) }
            return units
        }
    }

    private struct Source {
        let chars: [UInt8]
        private var scanFrom: [Int]
        private var scanUntil: [Int]
        private var scanResult: [Int]
        private var linkScanEnd = 0
        private var linkEnds: [Int: Int] = [:]
        private var label: (end: Int, start: Int?)?

        init(_ input: [UInt8], holdsBackOpeningMarks: Bool) {
            var input = input
            if holdsBackOpeningMarks {
                var marks = 0
                while marks < 3 && marks < input.count && input[input.count - 1 - marks] == backtick {
                    marks += 1
                }
                if marks == 1 || marks == 2 {
                    var before = input.count - marks - 1
                    while before >= 0 && (input[before] == space || input[before] == tab) {
                        before -= 1
                    }
                    if before < 0 || input[before] == newline {
                        input.removeLast(marks)
                    }
                }
            }
            chars = input
            scanFrom = Array(repeating: 0, count: slotCount)
            scanUntil = Array(repeating: -1, count: slotCount)
            scanResult = Array(repeating: -1, count: slotCount)
        }

        func matches(_ token: [UInt8], at index: Int) -> Bool {
            guard index + token.count <= chars.count else {
                return false
            }
            for offset in 0 ..< token.count {
                if chars[index + offset] != token[offset] {
                    return false
                }
            }
            return true
        }

        func isNameCharacter(at index: Int) -> Bool {
            guard chars.indices.contains(index) else { return false }
            return (48 ... 57).contains(chars[index]) || (65 ... 90).contains(chars[index]) || (97 ... 122).contains(chars[index])
        }

        mutating func find(_ token: [UInt8], slot: Int, from index: Int, stopAtNewline: Bool) -> Int? {
            if index >= scanFrom[slot] && index <= scanUntil[slot] {
                return scanResult[slot] < 0 ? nil : scanResult[slot]
            }
            scanFrom[slot] = index
            var j = index
            while j + token.count <= chars.count {
                if stopAtNewline && chars[j] == newline {
                    scanUntil[slot] = j
                    scanResult[slot] = -1
                    return nil
                }
                if matches(token, at: j) && (token != italic || !isNameCharacter(at: j + token.count)) {
                    scanUntil[slot] = j
                    scanResult[slot] = j
                    return j
                }
                j += 1
            }
            scanUntil[slot] = Int.max
            scanResult[slot] = -1
            return nil
        }

        mutating func labelStart(end: Int, from lowerBound: Int) -> Int? {
            if let label, label.end == end { return label.start }
            var openings: [Int] = []
            var hasCode = true
            var j = lowerBound
            while j < end {
                let unit = chars[j]
                if unit == backslash {
                    j += 1
                } else if unit == backtick, hasCode {
                    if let close = chars[j + 1 ..< end].firstIndex(of: backtick) {
                        if close > j + 1 { j = close }
                    } else {
                        hasCode = false
                    }
                } else if unit == openBracket {
                    openings.append(j)
                } else if unit == closeBracket {
                    _ = openings.popLast()
                }
                j += 1
            }
            label = (end, openings.last)
            return openings.last
        }

        mutating func linkEnd(open: Int) -> Int? {
            if open >= linkScanEnd {
                var openings = [open]
                var j = open + 1
                while j < chars.count && !openings.isEmpty && !isLinkSeparator(at: j) {
                    let unit = chars[j]
                    if isDestinationEscape(at: j) {
                        j += 1
                    } else if unit == openParen {
                        openings.append(j)
                    } else if unit == closeParen, let start = openings.popLast(), chars[start - 1] == closeBracket {
                        linkEnds[start] = j
                    }
                    j += 1
                }
                linkScanEnd = j
            }
            return linkEnds.removeValue(forKey: open)
        }

        func linkDestination(_ range: Range<Int>) -> String {
            guard chars[range].contains(backslash) else { return string(range) }
            var bytes: [UInt8] = []
            var i = range.lowerBound
            while i < range.upperBound {
                if isDestinationEscape(at: i) { i += 1 }
                bytes.append(chars[i])
                i += 1
            }
            return String(decoding: bytes, as: UTF8.self)
        }

        private func isLinkSeparator(at index: Int) -> Bool {
            let unit = chars[index]
            if unit < 128 { return unit <= space || unit == 127 }
            return unit >= 0xc0 && string(index ..< min(index + 4, chars.count)).unicodeScalars.first.map(DocumentTextPolicy.linkSeparators.contains) == true
        }

        private func isDestinationEscape(at index: Int) -> Bool {
            guard chars[index] == backslash, index + 1 < chars.count else { return false }
            let next = chars[index + 1]
            return next == openParen || next == closeParen || next == backslash
        }

        func startsLine(at index: Int) -> Bool {
            var j = index - 1
            while j >= 0 && (chars[j] == space || chars[j] == tab) {
                j -= 1
            }
            return j < 0 || chars[j] == newline
        }

        func string(_ range: Range<Int>) -> String {
            String(decoding: chars[range], as: UTF8.self)
        }
    }

    private static func overlaps(_ entities: [Entity], count: Int, _ range: Range<Int>) -> Bool {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if entities[middle].range.upperBound > range.lowerBound {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low < count && entities[low].range.overlaps(range)
    }

    static let tableSeparator = try! NSRegularExpression(pattern: "^\\s*+(?:\\|\\s*+)?+:?-{3,}+:?\\s*+(?:\\|\\s*+:?-{3,}+:?\\s*+)+\\|?\\s*+$")

    private static func isSpaceOnly(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || (scalar.value >= 128 && CharacterSet.whitespaces.contains(scalar))
    }

    private static func isRegexWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" || scalar == "\u{0B}" || scalar == "\u{0C}" || (scalar.value >= 128 && CharacterSet.whitespacesAndNewlines.contains(scalar))
    }

    private static func isRegexDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0" ... "9").contains(scalar) || (scalar.value >= 128 && scalar.properties.generalCategory == .decimalNumber)
    }

    private static func isFenceLine(_ line: Substring) -> Bool {
        line.unicodeScalars.drop(while: isSpaceOnly).starts(with: "```".unicodeScalars)
    }

    private static func isHeading(_ line: Substring) -> Bool {
        let scalars = line.unicodeScalars
        var index = scalars.startIndex
        var hashes = 0
        while index < scalars.endIndex, scalars[index] == "#" {
            hashes += 1
            if hashes > 6 { return false }
            index = scalars.index(after: index)
        }
        guard hashes >= 1, index < scalars.endIndex, scalars[index] == " " else { return false }
        index = scalars.index(after: index)
        guard index < scalars.endIndex else { return false }
        return !isRegexWhitespace(scalars[index])
    }

    private static func hasDisplayMath(_ line: Substring) -> Bool {
        line.contains("$$") || line.unicodeScalars.drop(while: isSpaceOnly).starts(with: "\\[".unicodeScalars)
    }

    private static func isListItem(_ line: Substring) -> Bool {
        let scalars = line.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex, isRegexWhitespace(scalars[index]) {
            index = scalars.index(after: index)
        }
        guard index < scalars.endIndex else { return false }
        let first = scalars[index]
        if first == "-" || first == "*" || first == "+" {
            index = scalars.index(after: index)
        } else if isRegexDigit(first) {
            repeat {
                index = scalars.index(after: index)
            } while index < scalars.endIndex && isRegexDigit(scalars[index])
            guard index < scalars.endIndex, scalars[index] == "." || scalars[index] == ")" else { return false }
            index = scalars.index(after: index)
        } else {
            return false
        }
        guard index < scalars.endIndex, scalars[index] == " " else { return false }
        index = scalars.index(after: index)
        guard index < scalars.endIndex else { return false }
        return !isRegexWhitespace(scalars[index])
    }

    private static func isTableSeparator(_ line: Substring) -> Bool {
        guard line.contains("|"), line.contains("---") else { return false }
        let text = String(line)
        return tableSeparator.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func containsEscapedParen(_ line: Substring) -> Bool {
        var sawBackslash = false
        for byte in line.utf8 {
            if sawBackslash && byte == 40 { return true }
            sawBackslash = byte == 92
        }
        return false
    }

    public static func wantsPage(_ input: String) -> Bool {
        wantsPage(Array(input.utf8))
    }

    private static func wantsPage(_ bytes: [UInt8]) -> Bool {
        var next = 0
        var inFence = false
        var listItems = 0
        var previousHadPipe = false
        while next < bytes.count {
            let start = next
            var hasPipe = false
            var hasMathMark = false
            while next < bytes.count {
                let byte = bytes[next]
                if byte < 128 && lineMarks[Int(byte)] {
                    if byte == newline {
                        if next == start || bytes[next - 1] != carriageReturn { break }
                    } else if byte == pipe {
                        hasPipe = true
                    } else {
                        hasMathMark = true
                    }
                }
                next += 1
            }
            let end = next
            next += 1
            let opening = bytes[start ..< end].first { $0 > space } ?? 0
            let opens = opening >= 128 || blockMarks[Int(opening)]
            guard opens || !inFence else { continue }
            guard opens || hasPipe || hasMathMark else {
                previousHadPipe = false
                continue
            }
            let line = String(decoding: bytes[start ..< end], as: UTF8.self)[...]
            if isFenceLine(line) {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            if isHeading(line) || hasMathMark && (hasDisplayMath(line) || hasInlineFormula(line)) {
                return true
            }
            if isListItem(line) {
                listItems += 1
                if listItems >= 2 { return true }
            }
            if previousHadPipe && hasPipe && isTableSeparator(line) {
                return true
            }
            previousHadPipe = hasPipe && line.contains("|")
        }
        return false
    }

    private static let inlineCode = try! NSRegularExpression(pattern: "`+[^`]*`+")

    public static func hasInlineFormula(_ line: Substring) -> Bool {
        let hasDollar = line.utf8.contains(36)
        let hasBacktick = line.utf8.contains(96)
        guard hasDollar || containsEscapedParen(line) || (hasBacktick && line.utf8.contains(92) && line.utf8.contains(40)) else { return false }
        let text = String(line)
        let stripped = hasBacktick ? inlineCode.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "") : text
        return DocumentMarkdownScanner.hasFormula(Array(stripped.utf16))
    }

    private static func isBareUrl(_ text: String) -> Bool {
        return (text.hasPrefix("http://") || text.hasPrefix("https://")) && text.count > 8 && !text.contains(where: { $0.isWhitespace })
    }

    private static let newline: UInt8 = 10
    private static let carriageReturn: UInt8 = 13
    private static let tab: UInt8 = 9
    private static let space: UInt8 = 32
    private static let hash: UInt8 = 35
    private static let colon: UInt8 = 58
    private static let backtick: UInt8 = 96
    private static let openBracket: UInt8 = 91
    private static let letterH: UInt8 = 104
    private static let closeBracket: UInt8 = 93
    private static let backslash: UInt8 = 92
    private static let openParen: UInt8 = 40
    private static let dollar: UInt8 = 36
    private static let pipe: UInt8 = 124
    private static let closeParen: UInt8 = 41
    private static let fence: [UInt8] = Array("```".utf8)
    private static let bold: [UInt8] = Array("**".utf8)
    private static let italic: [UInt8] = Array("__".utf8)
    private static let quote: [UInt8] = Array("> ".utf8)
    private static let wrapped: [([UInt8], Entity.Kind)] = [(bold, .Bold), (italic, .Italic), (Array("~~".utf8), .Strikethrough), (Array("||".utf8), .Spoiler)]
    private static let schemeEnd: [UInt8] = Array("://".utf8)
    private static let linkMiddle: [UInt8] = Array("](".utf8)
    private static let codeMark: [UInt8] = [backtick]
    private static let fenceSlot = 0
    private static let codeSlot = 1
    private static let linkMiddleSlot = 2
    private static let wrappedSlot = 3
    private static let slotCount = wrappedSlot + wrapped.count
    private static let markers = table([backtick, hash, openBracket, quote[0]] + wrapped.map { $0.0[0] })
    private static let blockMarks = table(Array("`#-*+0123456789".utf8))
    private static let lineMarks = table([newline, pipe, dollar, backslash])

    private static func table(_ marks: [UInt8]) -> [Bool] {
        (0 ..< 128).map { marks.contains($0) }
    }
}

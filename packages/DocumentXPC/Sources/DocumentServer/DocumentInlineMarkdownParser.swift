import Foundation
import DocumentXPC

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
        guard let decoded = String(data: bytes, encoding: encoding), decoded.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        guard lockdown?.isValid != false else { return nil }
        let input: String
        if let lockdown {
            guard let sanitized = DocumentLockdownMarkdown.sanitize(decoded, labels: lockdown) else { return nil }
            input = sanitized
        } else {
            input = decoded
        }
        guard input.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        var source = Source(input, holdsBackOpeningMarks: display && arriving)
        let chars = source.chars
        let count = chars.count
        let markers = DocumentInlineMarkdownParser.markers
        var out: [UInt16] = []
        out.reserveCapacity(count)
        var entities: [Entity] = []
        var i = 0
        var atLineStart = true

        while i < count {
            var plainEnd = i
            while plainEnd < count && (chars[plainEnd] >= 128 || !markers[Int(chars[plainEnd])]) {
                plainEnd += 1
            }
            if plainEnd > i {
                out.append(contentsOf: chars[i ..< plainEnd])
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
                    }
                    let begin = out.count
                    out.append(contentsOf: chars[start ..< end])
                    if out.count > begin {
                        entities.append(Entity(range: begin ..< out.count, type: .Pre(language: language)))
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
                    let begin = out.count
                    out.append(contentsOf: chars[level + 1 ..< lineEnd])
                    if out.count > begin {
                        entities.append(Entity(range: begin ..< out.count, type: .Bold))
                    }
                    i = lineEnd
                    atLineStart = false
                    continue
                }
            }
            if chars[i] == backtick, let close = source.find(codeMark, slot: codeSlot, from: i + 1, stopAtNewline: true), close > i + 1 {
                let begin = out.count
                out.append(contentsOf: chars[i + 1 ..< close])
                if !isBareUrl(source.string(i + 1 ..< close)) {
                    entities.append(Entity(range: begin ..< out.count, type: .Code))
                }
                i = close + 1
                atLineStart = false
                continue
            }
            if atLineStart && source.matches(quote, at: i) {
                let lineEnd = chars[i...].firstIndex(of: newline) ?? count
                if lineEnd > i + 2 {
                    let begin = out.count
                    out.append(contentsOf: chars[i + 2 ..< lineEnd])
                    entities.append(Entity(range: begin ..< out.count, type: .BlockQuote(isCollapsed: false)))
                    i = lineEnd
                    atLineStart = false
                    continue
                }
            }
            if let marker = wrapped.firstIndex(where: { source.matches($0.0, at: i) }), let close = source.find(wrapped[marker].0, slot: wrappedSlot + marker, from: i + 2, stopAtNewline: true), close > i + 2 {
                let begin = out.count
                out.append(contentsOf: chars[i + 2 ..< close])
                entities.append(Entity(range: begin ..< out.count, type: wrapped[marker].1))
                i = close + 2
                atLineStart = false
                continue
            }
            if chars[i] == openBracket, let middle = source.find(linkMiddle, slot: linkMiddleSlot, from: i + 1, stopAtNewline: true), let close = source.find(linkEnd, slot: linkEndSlot, from: middle + 2, stopAtNewline: true), middle > i + 1 {
                let written = source.string(middle + 2 ..< close)
                let begin = out.count
                out.append(contentsOf: chars[i + 1 ..< middle])
                if let url = translatedLink(written) {
                    entities.append(Entity(range: begin ..< out.count, type: .TextUrl(url: url)))
                }
                i = close + 1
                atLineStart = false
                continue
            }
            out.append(chars[i])
            atLineStart = chars[i] == newline
            i += 1
        }

        let text = String(utf16CodeUnits: out, count: out.count)
        if let detector = linkDetector {
            let taken = entities.map(\.range)
            for match in detector.matches(in: text, options: [], range: NSRange(location: 0, length: out.count)) {
                let range = match.range.location..<(match.range.location + match.range.length)
                guard !overlaps(taken, range), let url = match.url?.absoluteString, let safe = translatedLink(url) else { continue }
                if arriving, safe.lowercased().hasPrefix("tg:"), range.upperBound == out.count { continue }
                if arriving, url.lowercased().hasPrefix("tg:"), range.lowerBound >= 2,
                   out[range.lowerBound - 2] == 93, out[range.lowerBound - 1] == 40,
                   !out[range.upperBound...].contains(41) { continue }
                entities.append(Entity(range: range, type: .TextUrl(url: safe)))
                guard entities.count <= DocumentTextPolicy.maximumRuns else { return nil }
            }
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

    private struct Source {
        let chars: [UInt16]
        private var scanFrom: [Int]
        private var scanUntil: [Int]
        private var scanResult: [Int]

        init(_ input: String, holdsBackOpeningMarks: Bool) {
            var units = Array(input.utf16)
            if holdsBackOpeningMarks {
                var marks = 0
                while marks < 3 && marks < units.count && units[units.count - 1 - marks] == backtick {
                    marks += 1
                }
                if marks == 1 || marks == 2 {
                    var before = units.count - marks - 1
                    while before >= 0 && (units[before] == space || units[before] == tab) {
                        before -= 1
                    }
                    if before < 0 || units[before] == newline {
                        units.removeLast(marks)
                    }
                }
            }
            chars = units
            scanFrom = Array(repeating: 0, count: slotCount)
            scanUntil = Array(repeating: -1, count: slotCount)
            scanResult = Array(repeating: -1, count: slotCount)
        }

        func matches(_ token: [UInt16], at index: Int) -> Bool {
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

        mutating func find(_ token: [UInt16], slot: Int, from index: Int, stopAtNewline: Bool) -> Int? {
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
                if matches(token, at: j) {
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

        func startsLine(at index: Int) -> Bool {
            var j = index - 1
            while j >= 0 && (chars[j] == space || chars[j] == tab) {
                j -= 1
            }
            return j < 0 || chars[j] == newline
        }

        func string(_ range: Range<Int>) -> String {
            return chars[range].withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else {
                    return ""
                }
                return String(utf16CodeUnits: base, count: buffer.count)
            }
        }
    }

    private static func overlaps(_ taken: [Range<Int>], _ range: Range<Int>) -> Bool {
        var low = 0
        var high = taken.count
        while low < high {
            let middle = (low + high) / 2
            if taken[middle].upperBound > range.lowerBound {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low < taken.count && taken[low].overlaps(range)
    }

    public static func wantsPage(_ input: String) -> Bool {
        var lines: [Substring] = []
        var inFence = false
        for line in input.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
            } else if !inFence {
                lines.append(line)
            }
        }
        if lines.contains(where: { $0.range(of: "^#{1,6} \\S", options: .regularExpression) != nil }) {
            return true
        }
        if lines.contains(where: { $0.contains("$$") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("\\[") }) {
            return true
        }
        if lines.contains(where: hasInlineFormula) {
            return true
        }
        if lines.filter({ $0.range(of: "^\\s*([-*+]|\\d+[.)]) \\S", options: .regularExpression) != nil }).count >= 2 {
            return true
        }
        return zip(lines, lines.dropFirst()).contains { header, separator in
            header.contains("|") && separator.range(of: "^\\s*\\|?\\s*:?-{3,}:?\\s*(\\|\\s*:?-{3,}:?\\s*)+\\|?\\s*$", options: .regularExpression) != nil
        }
    }

    private static let inlineCode = try! NSRegularExpression(pattern: "`+[^`]*`+")
    private static let parenFormula = try! NSRegularExpression(pattern: "(?<!\\\\)\\\\\\(.+?\\\\\\)")
    private static let dollarFormula = try! NSRegularExpression(pattern: "(?<![\\\\$])\\$(?=\\S)[^$]*?(?:\\\\[A-Za-z]+|[\\^_{}])[^$]*?(?<=\\S)\\$(?!\\$)")

    static func hasInlineFormula(_ line: Substring) -> Bool {
        let text = String(line)
        let stripped = inlineCode.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        let range = NSRange(stripped.startIndex..., in: stripped)
        return parenFormula.firstMatch(in: stripped, range: range) != nil || dollarFormula.firstMatch(in: stripped, range: range) != nil
    }

    private static func isBareUrl(_ text: String) -> Bool {
        return (text.hasPrefix("http://") || text.hasPrefix("https://")) && text.count > 8 && !text.contains(where: { $0.isWhitespace })
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static let newline: UInt16 = 10
    private static let tab: UInt16 = 9
    private static let space: UInt16 = 32
    private static let hash: UInt16 = 35
    private static let backtick: UInt16 = 96
    private static let openBracket: UInt16 = 91
    private static let closeParen: UInt16 = 41
    private static let fence: [UInt16] = Array("```".utf16)
    private static let bold: [UInt16] = Array("**".utf16)
    private static let quote: [UInt16] = Array("> ".utf16)
    private static let wrapped: [([UInt16], Entity.Kind)] = [(bold, .Bold), (Array("__".utf16), .Italic), (Array("~~".utf16), .Strikethrough), (Array("||".utf16), .Spoiler)]
    private static let linkMiddle: [UInt16] = Array("](".utf16)
    private static let linkEnd: [UInt16] = [closeParen]
    private static let codeMark: [UInt16] = [backtick]
    private static let fenceSlot = 0
    private static let codeSlot = 1
    private static let linkMiddleSlot = 2
    private static let linkEndSlot = 3
    private static let wrappedSlot = 4
    private static let slotCount = wrappedSlot + wrapped.count
    private static let markers: [Bool] = {
        var table = Array(repeating: false, count: 128)
        for unit in [backtick, hash, openBracket, quote[0]] + wrapped.map({ $0.0[0] }) where unit < 128 {
            table[Int(unit)] = true
        }
        return table
    }()
}

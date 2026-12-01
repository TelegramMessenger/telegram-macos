import Foundation
import Postbox
import TelegramCore

public enum AIAssistantMarkdown {
    public static func parse(_ input: String, display: Bool = false, arriving: Bool = true) -> (text: String, entities: [MessageTextEntity]) {
        var source = Source(input, holdsBackOpeningMarks: display && arriving)
        let chars = source.chars
        let count = chars.count
        let markers = AIAssistantMarkdown.markers
        var out: [UInt16] = []
        out.reserveCapacity(count)
        var entities: [MessageTextEntity] = []
        var i = 0
        var atLineStart = true
        var rejectedLink = -1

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
                        entities.append(MessageTextEntity(range: begin ..< out.count, type: .Pre(language: language)))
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
                        entities.append(MessageTextEntity(range: begin ..< out.count, type: .Bold))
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
                    entities.append(MessageTextEntity(range: begin ..< out.count, type: .Code))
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
                    entities.append(MessageTextEntity(range: begin ..< out.count, type: .BlockQuote(isCollapsed: false)))
                    i = lineEnd
                    atLineStart = false
                    continue
                }
            }
            if let marker = wrapped.firstIndex(where: { source.matches($0.0, at: i) }), let close = source.find(wrapped[marker].0, slot: wrappedSlot + marker, from: i + 2, stopAtNewline: true), close > i + 2 {
                let begin = out.count
                out.append(contentsOf: chars[i + 2 ..< close])
                entities.append(MessageTextEntity(range: begin ..< out.count, type: wrapped[marker].1))
                i = close + 2
                atLineStart = false
                continue
            }
            if chars[i] == openBracket, let middle = source.find(linkMiddle, slot: linkMiddleSlot, from: i + 1, stopAtNewline: true), middle != rejectedLink, let close = source.find(linkEnd, slot: linkEndSlot, from: middle + 2, stopAtNewline: true), middle > i + 1 {
                let target = linkTarget(source.string(middle + 2 ..< close), display: display)
                if target != .rejected {
                    let begin = out.count
                    out.append(contentsOf: chars[i + 1 ..< middle])
                    switch target {
                    case let .mention(peerId):
                        entities.append(MessageTextEntity(range: begin ..< out.count, type: .TextMention(peerId: peerId)))
                    case let .url(url):
                        entities.append(MessageTextEntity(range: begin ..< out.count, type: .TextUrl(url: url)))
                    case .titleOnly, .rejected:
                        break
                    }
                    i = close + 1
                    atLineStart = false
                    continue
                }
                rejectedLink = middle
            }
            out.append(chars[i])
            atLineStart = chars[i] == newline
            i += 1
        }

        let text = String(utf16CodeUnits: out, count: out.count)
        if let detector = linkDetector {
            let taken = entities.map(\.range)
            let lastBreak = display && arriving ? out.lastIndex(where: { $0 == closeParen || $0 == newline }) ?? -1 : -1
            for match in detector.matches(in: text, options: [], range: NSRange(location: 0, length: out.count)) {
                let range = match.range.location ..< match.range.location + match.range.length
                if display {
                    if arriving && (isUnfinishedAppLinkTarget(out, range, lastBreak: lastBreak) || (range.upperBound == out.count && isAppAddress(out, range))) {
                        continue
                    }
                    let written = String(utf16CodeUnits: Array(out[range]), count: range.count)
                    if isHiddenAppLink(written) {
                        if !overlaps(taken, range), endsAtBoundary(out, range), let type = writtenPeerLink(written) {
                            entities.append(MessageTextEntity(range: range, type: type))
                        }
                        continue
                    }
                }
                if !overlaps(taken, range) {
                    entities.append(MessageTextEntity(range: range, type: .Url))
                }
            }
        }
        return (text, entities.sorted { $0.range.lowerBound < $1.range.lowerBound })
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

    public static func pageLink(_ written: String) -> String? {
        switch linkTarget(written, display: true) {
        case let .mention(peerId):
            return appLink(peerId, message: nil, opensChat: false)
        case let .url(url):
            return url.lowercased().hasPrefix("t.me/") ? "https://" + url : url
        case .titleOnly:
            return nil
        case .rejected:
            return isHiddenAppLink(written) ? nil : written
        }
    }

    private enum LinkTarget: Equatable {
        case mention(PeerId)
        case url(String)
        case titleOnly
        case rejected
    }

    private static func linkTarget(_ url: String, display: Bool) -> LinkTarget {
        guard display else {
            if let peerId = mentionPeer(url) {
                return .mention(peerId)
            }
            return url.hasPrefix("http://") || url.hasPrefix("https://") ? .url(url) : .rejected
        }
        let lower = url.lowercased()
        if lower.hasPrefix(mentionPrefix) {
            return mentionPeer(lower).map { .mention($0) } ?? .titleOnly
        }
        if url.hasPrefix("http://") || url.hasPrefix("https://") {
            return LocalAgentActionDispatcher.blockedAppLink(url) != nil ? .titleOnly : .url(url)
        }
        if lower.hasPrefix(chatPrefix) {
            return chatLink(lower).map { .url($0) } ?? .titleOnly
        }
        guard lower.hasPrefix("tg://") || lower.hasPrefix("t.me/"), !url.contains(where: { $0.isWhitespace }) else {
            return .rejected
        }
        if let command = LocalAgentActionDispatcher.appLinkCommand(url), agentCommands.contains(command) {
            return .titleOnly
        }
        return LocalAgentActionDispatcher.appLinkProblem(url) == nil ? .url(url) : .titleOnly
    }

    private static func isHiddenAppLink(_ text: String) -> Bool {
        if let command = LocalAgentActionDispatcher.appLinkCommand(text), agentCommands.contains(command) {
            return true
        }
        return LocalAgentActionDispatcher.blockedAppLink(text) != nil
    }

    private static func writtenPeerLink(_ written: String) -> MessageTextEntityType? {
        let lower = written.lowercased()
        guard lower.hasPrefix(mentionPrefix) || lower.hasPrefix(chatPrefix) else {
            return nil
        }
        switch linkTarget(written, display: true) {
        case let .mention(peerId):
            return .TextMention(peerId: peerId)
        case let .url(url):
            return .TextUrl(url: url)
        case .titleOnly, .rejected:
            return nil
        }
    }

    private static func chatLink(_ url: String) -> String? {
        let fields = url.dropFirst(chatPrefix.count).split(separator: "&", omittingEmptySubsequences: false)
        guard let chat = fields.first.flatMap(number), let peerId = TelegramAgentEnvironment.peerId(chat), fields.count <= 2 else {
            return nil
        }
        guard fields.count == 2 else {
            return appLink(peerId, message: nil, opensChat: true)
        }
        guard fields[1].hasPrefix(messageField), let message = number(fields[1].dropFirst(messageField.count)).flatMap({ Int32(exactly: $0) }) else {
            return nil
        }
        return appLink(peerId, message: message, opensChat: true)
    }

    private static func appLink(_ peerId: PeerId, message: Int32?, opensChat: Bool) -> String? {
        let id = peerId.id._internalGetInt64Value()
        guard id > 0 else {
            return nil
        }
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return opensChat ? "tg://openmessage?user_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "") : "tg://user?id=\(id)"
        case Namespaces.Peer.CloudGroup:
            return "tg://openmessage?chat_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "")
        case Namespaces.Peer.CloudChannel:
            return "tg://privatepost?channel=\(id)" + (message.map { "&post=\($0)" } ?? "")
        default:
            return nil
        }
    }

    private static func number(_ text: Substring) -> Int64? {
        guard !text.isEmpty, text.count <= 18, text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int64(text), value > 0 else {
            return nil
        }
        return value
    }

    private static func isUnfinishedAppLinkTarget(_ text: [UInt16], _ range: Range<Int>, lastBreak: Int) -> Bool {
        return lastBreak < range.upperBound && range.lowerBound >= 2 && text[range.lowerBound - 2] == linkMiddle[0] && text[range.lowerBound - 1] == linkMiddle[1] && isAppAddress(text, range)
    }

    private static func endsAtBoundary(_ text: [UInt16], _ range: Range<Int>) -> Bool {
        guard range.upperBound < text.count else {
            return true
        }
        let unit = text[range.upperBound]
        return unit < 0x80 && !(unit >= 48 && unit <= 57) && !(unit | 0x20 >= 97 && unit | 0x20 <= 122)
    }

    private static func isAppAddress(_ text: [UInt16], _ range: Range<Int>) -> Bool {
        return range.count >= appScheme.count && !zip(text[range], appScheme).contains(where: { $0 | 0x20 != $1 })
    }

    private static func mentionPeer(_ url: String) -> PeerId? {
        guard url.hasPrefix(mentionPrefix), let value = Int64(url.dropFirst(mentionPrefix.count)), let peerId = TelegramAgentEnvironment.peerId(value), peerId.namespace == Namespaces.Peer.CloudUser else {
            return nil
        }
        return peerId
    }

    private static let mentionPrefix = "tg://user?id="
    private static let chatPrefix = "tg://chat?id="
    private static let agentCommands = ["chat", "user"]
    private static let messageField = "message="
    private static let appScheme: [UInt16] = Array("tg://".utf16)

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
    private static let wrapped: [([UInt16], MessageTextEntityType)] = [(bold, .Bold), (Array("__".utf16), .Italic), (Array("~~".utf16), .Strikethrough), (Array("||".utf16), .Spoiler)]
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

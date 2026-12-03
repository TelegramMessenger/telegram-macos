import Foundation
import Postbox
import TelegramCore

public enum HTMLDocumentBubbles {
    public static let maxSize: Int64 = 256 * 1024
    public static let botIds: Set<Int64> = [8736535756]

    static let debugBotIdsKey = "HTMLBubbles.documentBotIds"

    public static var allowedBotIds: Set<Int64> {
        return botIds.union(debugBotIds(UserDefaults.standard))
    }

    static func debugBotIds(_ defaults: UserDefaults) -> Set<Int64> {
        guard let values = defaults.array(forKey: debugBotIdsKey) else {
            return []
        }
        return Set(values.compactMap { value -> Int64? in
            if let number = value as? NSNumber {
                return number.int64Value
            }
            if let string = value as? String {
                return Int64(string)
            }
            return nil
        })
    }

    public static func isHTMLDocument(mimeType: String, fileName: String?, size: Int64?) -> Bool {
        guard let size = size, size > 0, size <= maxSize else {
            return false
        }
        if mimeType.lowercased().trimmingCharacters(in: .whitespaces) == "text/html" {
            return true
        }
        if let fileName = fileName, fileName.lowercased().hasSuffix(".html") {
            return true
        }
        return false
    }

    public static func isAllowedAuthor(_ authorId: PeerId?, allowlist: Set<Int64> = allowedBotIds) -> Bool {
        guard let authorId = authorId, authorId.namespace == Namespaces.Peer.CloudUser else {
            return false
        }
        return allowlist.contains(authorId.id._internalGetInt64Value())
    }

    public static func document(in message: Message, allowlist: Set<Int64> = allowedBotIds) -> TelegramMediaFile? {
        guard message.flags.contains(.Incoming), message.id.namespace == Namespaces.Message.Cloud, isAllowedAuthor(message.author?.id, allowlist: allowlist) else {
            return nil
        }
        guard message.media.count == 1, let file = message.media.first as? TelegramMediaFile else {
            return nil
        }
        guard isHTMLDocument(mimeType: file.mimeType, fileName: file.fileName, size: file.size) else {
            return nil
        }
        return file
    }

    public static func decode(_ data: Data) -> String? {
        guard !data.isEmpty, Int64(data.count) <= maxSize, let html = String(data: data, encoding: .utf8) else {
            return nil
        }
        return html
    }

    public enum Style: String {
        case bare
        case card
        case bubble
        case full
    }

    static let styleKey = "HTMLBubbles.documentStyle"
    static let statsKey = "HTMLBubbles.documentStats"

    public static var style: Style {
        return style(UserDefaults.standard)
    }

    static func style(_ defaults: UserDefaults) -> Style {
        return defaults.string(forKey: styleKey).flatMap { Style(rawValue: $0.lowercased()) } ?? .bare
    }

    public static let bubbleWidth: CGFloat = 440
    public static let bubbleWidthRange: ClosedRange<CGFloat> = 200 ... 480

    public static func widthHint(_ html: String) -> CGFloat? {
        HTMLPreview(html).number(attribute: "data-width").map {
            min(max(CGFloat($0), bubbleWidthRange.lowerBound), bubbleWidthRange.upperBound)
        }
    }

    public static func bubbleWidth(_ html: String) -> CGFloat {
        widthHint(html) ?? bubbleWidth
    }

    public static func isMorphable(_ html: String) -> Bool {
        HTMLPreview(html).isMorphable
    }

    public static let skeletonHeight: CGFloat = 180
    public static let heightHintRange: ClosedRange<CGFloat> = 40 ... 1200

    public static func heightHint(_ html: String) -> CGFloat? {
        HTMLPreview(html).number(attribute: "data-height").map {
            min(max(CGFloat($0), heightHintRange.lowerBound), heightHintRange.upperBound)
        }
    }

    public static func makeState(html: String) -> HTMLBubbleState {
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        state.heightHint = heightHint(html) ?? 0
        state.showsStats = UserDefaults.standard.bool(forKey: statsKey)
        return state
    }
}

struct HTMLPreview {
    private static let maximumBytes = 4 << 20

    private struct Tag {
        let start: Int
        let name: Range<Int>
        let attributes: Range<Int>
        let opening: Bool
        let comment: Bool
    }

    private let bytes: [UInt8]

    init(_ html: String) {
        bytes = Array(html.utf8.prefix(Self.maximumBytes))
    }

    var hasMarkup: Bool {
        var cursor = 0
        return nextTag(&cursor) != nil
    }

    var isWidget: Bool {
        guard let tag = root(skippingMeta: false),
              let value = attribute("class", in: tag), value.quoted, value.range.count <= 4096 else { return false }
        return bytes[value.range].split(whereSeparator: Self.isSpace).contains { matches($0.indices, "widget") }
    }

    var isMorphable: Bool {
        guard let tag = root(skippingMeta: true) else { return false }
        return attribute("data-morph", in: tag) != nil
    }

    func number(attribute name: String) -> Int? {
        var cursor = 0
        while let tag = nextTag(&cursor) {
            if let value = attribute(name, in: tag) {
                let digits = bytes[value.range].drop(while: Self.isSpace).prefix(5).prefix { (48...57).contains($0) }
                if !digits.isEmpty { return digits.reduce(0) { $0 * 10 + Int($1 - 48) } }
            }
            skipTextBlock(tag, cursor: &cursor)
        }
        return nil
    }

    var plainText: String {
        var body = [UInt8]()
        var cursor = 0
        var textStart = 0
        while let tag = nextTag(&cursor) {
            body.append(contentsOf: bytes[textStart..<tag.start])
            body.append(32)
            skipTextBlock(tag, cursor: &cursor)
            textStart = cursor
        }
        body.append(contentsOf: bytes[textStart...])
        var text = String(decoding: body, as: UTF8.self)
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        var result = ""
        var needsSpace = false
        for character in text {
            if character.isWhitespace {
                needsSpace = !result.isEmpty
            } else {
                if needsSpace { result.append(" ") }
                result.append(character)
                needsSpace = false
            }
        }
        return result
    }

    private func root(skippingMeta: Bool) -> Tag? {
        var cursor = 0
        var start = 0
        while let tag = nextTag(&cursor), bytes[start..<tag.start].allSatisfy(Self.isSpace) {
            if !tag.comment {
                guard tag.opening else { return nil }
                if skippingMeta, matches(tag.name, "meta") {
                    start = cursor
                    continue
                }
                if !skipTextBlock(tag, cursor: &cursor) { return tag }
            }
            start = cursor
        }
        return nil
    }

    @discardableResult
    private func skipTextBlock(_ tag: Tag, cursor: inout Int) -> Bool {
        guard tag.opening else { return false }
        let name: String
        if matches(tag.name, "script") {
            name = "script"
        } else if matches(tag.name, "style") {
            name = "style"
        } else {
            return false
        }
        let pattern = Array(("</" + name).utf8)
        while cursor <= bytes.count - pattern.count {
            let end = cursor + pattern.count
            if matches(cursor..<end, pattern), end < bytes.count,
               bytes[end] == 62 || Self.isSpace(bytes[end]) {
                cursor = end
                while cursor < bytes.count, Self.isSpace(bytes[cursor]) { cursor += 1 }
                if cursor < bytes.count, bytes[cursor] == 62 {
                    cursor += 1
                    return true
                }
            } else {
                cursor += 1
            }
        }
        cursor = bytes.count
        return true
    }

    private func nextTag(_ cursor: inout Int) -> Tag? {
        while cursor + 1 < bytes.count {
            let start = cursor
            cursor += 1
            guard bytes[start] == 60 else { continue }
            if bytes[start...].starts(with: [60, 33, 45, 45]) {
                cursor = start + 4
                while cursor < bytes.count, !bytes[cursor...].starts(with: [45, 45, 62]) { cursor += 1 }
                guard bytes.count - cursor >= 3 else { return nil }
                cursor += 3
                return Tag(start: start, name: start..<start, attributes: start..<start, opening: false, comment: true)
            }
            let opening = Self.isLetter(bytes[cursor])
            guard opening || bytes[cursor] == 33 || bytes[cursor] == 47 else { continue }
            if !opening { cursor += 1 }
            let nameStart = cursor
            while cursor < bytes.count, Self.isNameByte(bytes[cursor]) { cursor += 1 }
            let name = nameStart..<cursor
            let attributesStart = cursor
            var quote: UInt8?
            while cursor < bytes.count {
                let byte = bytes[cursor]
                cursor += 1
                if let active = quote {
                    if byte == active { quote = nil }
                } else if byte == 34 || byte == 39 {
                    quote = byte
                } else if byte == 62 {
                    return Tag(start: start, name: name, attributes: attributesStart..<(cursor - 1), opening: opening, comment: false)
                } else if byte == 60 {
                    cursor -= 1
                    break
                }
            }
        }
        return nil
    }

    private func attribute(_ name: String, in tag: Tag) -> (range: Range<Int>, quoted: Bool)? {
        guard tag.opening else { return nil }
        let end = tag.attributes.upperBound
        var cursor = tag.attributes.lowerBound
        while cursor < end {
            while cursor < end, Self.isSpace(bytes[cursor]) || bytes[cursor] == 47 { cursor += 1 }
            let start = cursor
            while cursor < end, !Self.isSpace(bytes[cursor]), bytes[cursor] != 47, bytes[cursor] != 61 { cursor += 1 }
            guard start < cursor else { cursor += 1; continue }
            let key = start..<cursor
            while cursor < end, Self.isSpace(bytes[cursor]) { cursor += 1 }
            var value = cursor..<cursor
            var quoted = false
            if cursor < end, bytes[cursor] == 61 {
                cursor += 1
                while cursor < end, Self.isSpace(bytes[cursor]) { cursor += 1 }
                if cursor < end, bytes[cursor] == 34 || bytes[cursor] == 39 {
                    let quote = bytes[cursor]
                    quoted = true
                    cursor += 1
                    let valueStart = cursor
                    while cursor < end, bytes[cursor] != quote { cursor += 1 }
                    value = valueStart..<cursor
                    if cursor < end { cursor += 1 }
                } else {
                    let valueStart = cursor
                    while cursor < end, !Self.isSpace(bytes[cursor]) { cursor += 1 }
                    value = valueStart..<cursor
                }
            }
            if matches(key, name) { return (value, quoted) }
        }
        return nil
    }

    private func matches(_ range: Range<Int>, _ word: String) -> Bool {
        matches(range, word.utf8)
    }

    private func matches(_ range: Range<Int>, _ word: some Collection<UInt8>) -> Bool {
        range.count == word.count && bytes[range].lazy.map { (65...90).contains($0) ? $0 + 32 : $0 }.elementsEqual(word)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        byte != 47 && byte != 60 && byte != 62 && !isSpace(byte)
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        (9...13).contains(byte) || byte == 32
    }
}

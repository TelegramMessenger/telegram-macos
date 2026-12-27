import Foundation; import PlatformServices
import Localization
import LoomCore
import Strings
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramRust

package let chatInputAnalyticsExcludedAttribute = NSAttributedString.Key(rawValue: "TelegramLocalInputAnalyticsExcluded")

private struct MessagePartsReader {
    let bytes: [UInt8]
    var cursor = 0

    mutating func number() -> Int? {
        guard bytes.count - cursor >= 8 else { return nil }
        var result = 0
        for offset in 0 ..< 8 { result |= Int(bytes[cursor + offset]) << (8 * offset) }
        cursor += 8
        return result
    }

    mutating func string() -> String? {
        guard let n = number(), n >= 0, n <= bytes.count - cursor else { return nil }
        defer { cursor += n }
        return String(validating: bytes[cursor ..< cursor + n], as: UTF8.self)
    }

    mutating func marks(_ source: [ChatTextInputAttribute], length: Int) -> [ChatTextInputAttribute]? {
        guard let n = number(), n >= 0, n <= (bytes.count - cursor) / 25 else { return nil }
        var result = [ChatTextInputAttribute]()
        result.reserveCapacity(n)
        for _ in 0 ..< n {
            guard cursor < bytes.count else { return nil }
            let kind = bytes[cursor]
            cursor += 1
            guard let start = number(), let end = number(), start >= 0, start < end, end <= length else { return nil }
            let range = start ..< end
            if kind == 2 {
                guard let language = string() else { return nil }
                result.append(.pre(range, language))
                continue
            }
            guard let index = number(), index >= 0 else { return nil }
            switch kind {
            case 0: result.append(.bold(range))
            case 1: result.append(.italic(range))
            case 3: result.append(.code(range))
            case 4: result.append(.strikethrough(range))
            case 7: result.append(.spoiler(range))
            case 8: result.append(.underline(range))
            case 12: result.append(.analyticsExcluded(range))
            case 5, 6, 9, 10, 11:
                guard source.indices.contains(index), source[index].weight == kind else { return nil }
                result.append(source[index].updateRange(range))
            default: return nil
            }
        }
        return result
    }
}

public enum ChatTextInputAttribute : Equatable, ValueComparable, Codable {
    case bold(Range<Int>)
    case strikethrough(Range<Int>)
    case spoiler(Range<Int>)
    case underline(Range<Int>)
    case italic(Range<Int>)
    case pre(Range<Int>, String?)
    case code(Range<Int>)
    case uid(Range<Int>, Int64)
    case url(Range<Int>, String)
    case animated(Range<Int>, String, Int64, TelegramMediaFile?, ItemCollectionId?)
    case quote(Range<Int>, Bool)
    case date(Range<Int>, Int32, format: MessageTextEntityType.DateTimeFormat? = .dateAndTime)
    case analyticsExcluded(Range<Int>)
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        let lowerBound = Int(try container.decode(Int32.self, forKey: "start"))
        let upperBound = Int(try container.decode(Int32.self, forKey: "end"))
        let range = lowerBound ..< upperBound

        let type: Int32 = try container.decode(Int32.self, forKey: "_rawValue")
        switch type {
        case 0:
            self = .bold(range)
        case 1:
            self = .italic(range)
        case 2:
            self = .pre(range, try container.decodeIfPresent(String.self, forKey: "language"))
        case 3:
            self = .uid(range, try container.decode(Int64.self, forKey: "uid"))
        case 4:
            self = .code(range)
        case 5:
            self = .url(range, try container.decode(String.self, forKey: "url"))
        case 6:
            self = .strikethrough(range)
        case 7:
            self = .spoiler(range)
        case 8:
            self = .underline(range)
        case 9:
            self = .animated(range, try container.decode(String.self, forKey: "id"), try container.decode(Int64.self, forKey: "fileId"), try container.decodeIfPresent(TelegramMediaFile.self, forKey: "file"), try container.decodeIfPresent(ItemCollectionId.self, forKey: "info"))
        case 10:
            self = .quote(range, try container.decodeIfPresent(Bool.self, forKey: "collapsed") ?? false)
        case 11:
            let format = try container.decodeIfPresent(Int32.self, forKey: "format")
            self = .date(range, try container.decode(Int32.self, forKey: "date"), format: format.map(MessageTextEntityType.DateTimeFormat.init(stored:)) ?? .dateAndTime)
        case 12:
            self = .analyticsExcluded(range)
        default:
            self = .bold(range)
            //fatalError("input attribute not supported")
        }
    }
    public var weight: Int {
        switch self {
        case .bold:
            return 0
        case .italic:
            return 1
        case .pre:
            return 2
        case .code:
            return 3
        case .strikethrough:
            return 4
        case .uid:
            return 5
        case .url:
            return 6
        case .spoiler:
            return 7
        case .underline:
            return 8
        case .animated:
            return 9
        case .quote:
            return 11
        case .date:
            return 10
        case .analyticsExcluded:
            return 12
        }
    }

    public func isValueLess(than rhs: ChatTextInputAttribute) -> Bool {
        let lhs = self
        if lhs.weight != rhs.weight {
            return lhs.weight < rhs.weight
        }
        return lhs.range.lowerBound < rhs.range.lowerBound
    }

    public func encode(to encoder: Encoder) throws {

        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(Int32(self.range.lowerBound), forKey: "start")
        try container.encode(Int32(self.range.upperBound), forKey: "end")
        switch self {
        case .bold:
            try container.encode(Int32(0), forKey: "_rawValue")
        case .italic:
            try container.encode(Int32(1), forKey: "_rawValue")
        case let .pre(_, language):
            try container.encode(Int32(2), forKey: "_rawValue")
            try container.encodeIfPresent(language, forKey: "language")
        case .code:
            try container.encode(Int32(4), forKey: "_rawValue")
        case .strikethrough:
            try container.encode(Int32(6), forKey: "_rawValue")
        case .spoiler:
            try container.encode(Int32(7), forKey: "_rawValue")
        case .underline:
            try container.encode(Int32(8), forKey: "_rawValue")
        case let .uid(_, uid):
            try container.encode(Int32(3), forKey: "_rawValue")
            try container.encode(uid, forKey: "uid")
        case let .url(_, url):
            try container.encode(Int32(5), forKey: "_rawValue")
            try container.encode(url, forKey: "url")
        case let .animated(_, id, fileId, file, info):
            try container.encode(Int32(9), forKey: "_rawValue")
            try container.encode(id, forKey: "id")
            try container.encode(fileId, forKey: "fileId")
            if let file = file {
                try container.encode(file, forKey: "file")
            }
            if let info = info {
                try container.encode(info, forKey: "info")
            }
        case let .quote(_, collapsed):
            try container.encode(Int32(10), forKey: "_rawValue")
            try container.encode(collapsed, forKey: "collapsed")
        case let .date(_, date, format):
            try container.encode(Int32(11), forKey: "_rawValue")
            try container.encode(date, forKey: "date")
            try container.encode(format?.rawValue ?? 0, forKey: "format")
        case .analyticsExcluded:
            try container.encode(Int32(12), forKey: "_rawValue")
        }
    }

}

public extension ChatTextInputAttribute {
    internal var isAnimated: Bool { if case .animated = self { true } else { false } }
    internal var isExcluded: Bool { if case .analyticsExcluded = self { true } else { false } }

    func isSameAttribute(_ rhs: ChatTextInputAttribute) -> Bool {
        switch self {
        case .bold, .strikethrough, .spoiler, .underline, .italic, .code, .analyticsExcluded:
            return self.weight == rhs.weight
        case let .pre(_, language):
            guard case let .pre(_, otherLanguage) = rhs else { return false }
            return language == otherLanguage
        case let .uid(_, id):
            guard case let .uid(_, otherId) = rhs else { return false }
            return id == otherId
        case let .url(_, url):
            guard case let .url(_, otherUrl) = rhs else { return false }
            return url.utf8.elementsEqual(otherUrl.utf8)
        case let .date(_, date, format):
            guard case let .date(_, otherDate, otherFormat) = rhs else { return false }
            return date == otherDate && format == otherFormat
        case .quote, .animated:
            return false
        }
    }

    func intersectsOrAdjacent(with attribute: ChatTextInputAttribute) -> Bool {
        return self.range.upperBound >= attribute.range.lowerBound && self.range.lowerBound <= attribute.range.upperBound
    }

    // Merge two attributes into one with a combined range
    mutating func merge(with attribute: ChatTextInputAttribute) {
        let newStart = min(self.range.lowerBound, attribute.range.lowerBound)
        let newEnd = max(self.range.upperBound, attribute.range.upperBound)
        self = self.updateRange(newStart..<newEnd)
    }

    public var range:Range<Int> {
        switch self {
        case let .bold(range), let .italic(range), let .pre(range, _), let .code(range), let .strikethrough(range), let .spoiler(range), let .underline(range),
             let .uid(range, _), let .url(range, _), let .animated(range, _, _, _, _), let .quote(range, _), let .date(range, _, _), let .analyticsExcluded(range):
            return range
        }
    }

    public func updateRange(_ range: Range<Int>) -> ChatTextInputAttribute {
        switch self {
        case .bold:
            return .bold(range)
        case .italic:
            return .italic(range)
        case let .pre(_, language):
            return .pre(range, language)
        case .code:
            return .code(range)
        case .strikethrough:
            return .strikethrough(range)
        case .spoiler:
            return .spoiler(range)
        case .underline:
            return .underline(range)
        case let .uid(_, uid):
            return .uid(range, uid)
        case let .url(_, url):
            return .url(range, url)
        case let .animated(_, id, fileId, file, info):
            return .animated(range, id, fileId, file, info)
        case let .quote(_, collapsed):
            return .quote(range, collapsed)
        case let .date(_, date, format):
            return .date(range, date, format: format)
        case .analyticsExcluded:
            return .analyticsExcluded(range)
        }
    }
}


public func chatTextAttributes(from entities: TextEntitiesMessageAttribute) -> [ChatTextInputAttribute] {
    entities.entities.compactMap { entity in
        switch entity.type {
        case .Bold: .bold(entity.range)
        case .Italic: .italic(entity.range)
        case .Code: .code(entity.range)
        case let .Pre(language): .pre(entity.range, language)
        case let .TextMention(peerId): .uid(entity.range, peerId.id._internalGetInt64Value())
        case let .TextUrl(url): .url(entity.range, url)
        case .Strikethrough: .strikethrough(entity.range)
        case .Spoiler: .spoiler(entity.range)
        case .Underline: .underline(entity.range)
        case let .CustomEmoji(_, fileId): .animated(entity.range, "\(UInt32.random(in: .min ... .max))", fileId, nil, nil)
        case let .BlockQuote(collapsed): .quote(entity.range, collapsed)
        case let .FormattedDate(format, date): .date(entity.range, date, format: format)
        default: nil
        }
    }
}

#if canImport(ObjectiveC)
public func comparableValue(_ value: some Hashable) -> Any { value }
public func originalValue(_ value: Any?) -> Any? { value }
#else
public func comparableValue(_ value: some Hashable) -> Any { NSArray(object: value) }
public func originalValue(_ value: Any?) -> Any? { (value as? [Any])?.first ?? value }
#endif

public func chatTextAttributes(from attributedText: NSAttributedString) -> [ChatTextInputAttribute] {

    var parsedAttributes: [ChatTextInputAttribute] = []
    var lastEmoji: (value: TextInputTextCustomEmojiAttribute, index: Int)?
    var hasCode = false
    var hasQuote = false
    attributedText.enumerateAttributes(in: NSRange(location: 0, length: attributedText.length), options: [], using: { attributes, range, _ in
        for (key, value) in attributes {
            #if canImport(ObjectiveC)
            if key == .font || key == .foregroundColor { continue }
            #endif
            let range = range.location ..< (range.location + range.length), value = originalValue(value)
            if key == chatInputAnalyticsExcludedAttribute {
                parsedAttributes.append(.analyticsExcluded(range))
            } else if key == TextInputAttributes.bold {
                parsedAttributes.append(.bold(range))
            } else if key == TextInputAttributes.italic {
                parsedAttributes.append(.italic(range))
            } else if key == TextInputAttributes.monospace, attributes[TextInputAttributes.code] == nil {
                parsedAttributes.append(.code(range))
            } else if key == TextInputAttributes.textMention, let value = value as? ChatTextInputTextMentionAttribute {
                parsedAttributes.append(.uid(range, value.peerId.id._internalGetInt64Value()))

            } else if key == TextInputAttributes.textUrl, let value = value as? TextInputTextUrlAttribute {
                parsedAttributes.append(.url(range, value.url))
            } else if key == TextInputAttributes.customEmoji, let value = value as? TextInputTextCustomEmojiAttribute {
                if let lastEmoji, lastEmoji.value === value, parsedAttributes[lastEmoji.index].range.upperBound == range.lowerBound {
                    let start = parsedAttributes[lastEmoji.index].range.lowerBound
                    parsedAttributes[lastEmoji.index] = .animated(start ..< range.upperBound, value.emoji, value.fileId, value.file, value.collectionId)
                } else {
                    lastEmoji = (value, parsedAttributes.count)
                    parsedAttributes.append(.animated(range, value.emoji, value.fileId, value.file, value.collectionId))
                }
            } else if key == TextInputAttributes.embedded, let value = value as? EmbeddedCustomEmojiAttributeValue, let emoji = value.customEmojiAttribute {
                parsedAttributes.append(.animated(range, emoji.emoji, emoji.fileId, emoji.file, nil))
            } else if key == TextInputAttributes.strikethrough {
                parsedAttributes.append(.strikethrough(range))
            } else if key == TextInputAttributes.underline {
                parsedAttributes.append(.underline(range))
            } else if key == TextInputAttributes.spoiler {
                parsedAttributes.append(.spoiler(range))
            } else if key == TextInputAttributes.formattedDate, let value = value as? TextInputTextDateAttribute {
                parsedAttributes.append(.date(range, value.date, format: value.format))
            } else if key == TextInputAttributes.code {
                hasCode = true
            } else if key == TextInputAttributes.quote {
                hasQuote = true
            }
        }
    })
    if hasCode {
        attributedText.enumerateAttribute(TextInputAttributes.code, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            if let language = value as? String {
                parsedAttributes.append(.pre(range.location ..< NSMaxRange(range), language))
            }
        }
    }
    if hasQuote {
        attributedText.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            if let value = originalValue(value) as? TextInputTextQuoteAttribute {
                parsedAttributes.append(.quote(range.location ..< (range.location + range.length), value.collapsed))
            }
        }
    }
    return parsedAttributes
}

public final class ChatTextInputState: Codable, ValueEquatable {
    public func isValueEqual(to rhs: ChatTextInputState) -> Bool {
        let lhs = self
        if lhs === rhs {
            return true
        }
        return lhs.selectionRange == rhs.selectionRange && lhs.attributes == rhs.attributes && lhs.inputText.utf16.elementsEqual(rhs.inputText.utf16)
    }

    public let inputText: String


    public let attributes:[ChatTextInputAttribute]
    public var hasExcludedAnalytics: Bool { attributes.contains { $0.isExcluded && !$0.range.isEmpty } }
    public var excludingAnalytics: ChatTextInputState {
        let length = inputText.utf16.count
        guard length > 0 else { return self }
        return ChatTextInputState(inputText: inputText, selectionRange: selectionRange, attributes: attributes + [.analyticsExcluded(0 ..< length)])
    }
    public let selectionRange: Range<Int>


    public init() {
        self.inputText = ""
        self.selectionRange = 0 ..< 0
        self.attributes = []
    }

    public init(inputText: String, selectionRange: Range<Int>, attributes:[ChatTextInputAttribute]) {
        self.inputText = inputText
        self.selectionRange = selectionRange
        self.attributes = attributes.sorted(by: <)
    }



    public var inlineMedia: [MediaId: Media] {
        attributes.reduce(into: [:]) { media, attribute in
            if case let .animated(_, _, fileId, file?, _) = attribute { media[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] = file }
        }
    }

    public var upstairCollections: [ItemCollectionId] {
        attributes.reduce(into: []) { collections, attribute in
            if case let .animated(_, _, _, _, collection?) = attribute, !collections.contains(collection) { collections.append(collection) }
        }
    }

    public var withoutAnimatedEmoji: ChatTextInputState {
        .init(inputText: inputText, selectionRange: selectionRange, attributes: attributes.filter { !$0.isAnimated })
    }

    public func withUpdatedRange(_ range: Range<Int>) -> ChatTextInputState {
        return .init(inputText: self.inputText, selectionRange: range, attributes: attributes)
    }

    public func isFirstAnimatedEmoji(_ string: String) -> Bool { attributes.contains { $0.isAnimated && $0.range == 0 ..< string.length } }
    public func isAnimatedEmoji(at query: NSRange) -> Bool { attributes.contains { $0.isAnimated && NSRange($0.range) == query } }

    public init(inputText: String) {
        self.inputText = inputText
        self.selectionRange = inputText.length ..< inputText.length
        self.attributes = []
    }

    public init(from decoder: Decoder) throws {

        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.inputText = try container.decode(String.self, forKey: "t")
        let lowerBound = try container.decode(Int32.self, forKey: "s0")
        let upperBound = try container.decode(Int32.self, forKey: "s1")

        self.selectionRange = Int(lowerBound) ..< Int(upperBound)
        var attributes = try container.decode([ChatTextInputAttribute].self, forKey: "t.a")
        let count = self.inputText.utf16.count
        let bounds = (try? container.decodeIfPresent([Int32].self, forKey: "t.ae")) ?? [0, Int32(clamping: count)]
        if bounds.count % 2 != 0 {
            attributes.append(.analyticsExcluded(0 ..< count))
        } else {
            for index in stride(from: 0, to: bounds.count, by: 2) {
                let lower = Int(bounds[index])
                let upper = Int(bounds[index + 1])
                guard lower >= 0, upper >= lower, upper <= count else {
                    attributes.append(.analyticsExcluded(0 ..< count))
                    continue
                }
                if lower < upper { attributes.append(.analyticsExcluded(lower ..< upper)) }
            }
        }
        self.attributes = attributes.sorted(by: <)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.inputText, forKey: "t")
        try container.encode(Int32(self.selectionRange.lowerBound), forKey: "s0")
        try container.encode(Int32(self.selectionRange.upperBound), forKey: "s1")
        try container.encode(self.attributes.filter { !$0.isExcluded }, forKey: "t.a")
        let exclusions = self.attributes.flatMap { attribute -> [Int32] in
            if case let .analyticsExcluded(range) = attribute, !range.isEmpty {
                guard let lower = Int32(exactly: range.lowerBound), let upper = Int32(exactly: range.upperBound) else {
                    return [0, Int32(clamping: self.inputText.utf16.count)]
                }
                return [lower, upper]
            }
            return []
        }
        try container.encode(exclusions, forKey: "t.ae")
    }

    public func unique(isPremium: Bool) -> ChatTextInputState {
        let attributes:[ChatTextInputAttribute] = self.attributes.compactMap { attr in
            switch attr {
            case let .animated(range, _, fileId, file, info):
                if !isPremium && file?.isPremiumEmoji == true {
                    return nil
                }
                return .animated(range, "\(Int64.random(in: .min ... .max))", fileId, file, info)
            default:
                return attr
            }
        }
        return .init(inputText: self.inputText, selectionRange: self.selectionRange, attributes: attributes)
    }

    public func textInputState() -> Updated_ChatTextInputState {
        return Updated_ChatTextInputState(string: inputText, attributes: attributes, selectionRange: selectionRange)
    }

    public static let markdownParsingLimit = 16_384

    public var literalRanges: [NSRange] {
        var input: [UInt8] = []
        draftEditsPut(inputText, &input); draftEditsPutMarks(attributes, languages: nil, &input)
        guard let bytes = telegram_draft_literals(0, input, input.count).bytes, bytes.count >= 8 else { return [] }
        let count = Int((0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[$1]) << ($1 * 8) })
        guard bytes.count == 8 + count * 16 else { return [] }
        return (0 ..< count).map { i in
            let b = 8 + i * 16
            let lo = Int((0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[b + $1]) << ($1 * 8) })
            let hi = Int((0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[b + 8 + $1]) << ($1 * 8) })
            return NSRange(location: lo, length: max(0, hi - lo))
        }
    }

    public func expandingEmojiShortcuts(handle: UInt64) -> ChatTextInputState {
        var input: [UInt8] = []
        draftEditsPut(inputText, &input); draftEditsPut(UInt64(max(0, selectionRange.lowerBound)), &input); draftEditsPut(UInt64(max(0, selectionRange.upperBound)), &input); draftEditsPutMarks(attributes, languages: nil, &input)
        guard let bytes = telegram_draft_expand(handle, input, input.count).bytes, let decoded = draftEditsDecode(bytes, attributes: attributes) else { return self }
        return ChatTextInputState(inputText: decoded.text, selectionRange: decoded.selection, attributes: decoded.attributes)
    }

    public func messageParts(limit: Int) -> [ChatTextInputState]? {
        guard limit >= 0 else { return nil }
        let input = draftEditsInput(inputText, attributes)
        guard let bytes = telegram_message_parts(UInt64(limit), input, input.count).bytes else { return nil }
        var answer = MessagePartsReader(bytes: bytes)
        guard let count = answer.number(), count > 0, count <= (bytes.count - answer.cursor) / 24 else { return nil }
        let length = inputText.utf16.count
        var parts = [ChatTextInputState]()
        parts.reserveCapacity(count)
        var offset = 0
        for _ in 0 ..< count {
            guard let end = answer.number(), end >= offset, end <= length, end > offset || length == 0,
                  let text = answer.string(), let marks = answer.marks(attributes, length: text.utf16.count) else { return nil }
            parts.append(ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: marks))
            offset = end
        }
        return answer.cursor == bytes.count && offset == length ? parts : nil
    }

    public func subInputState(from range: NSRange) -> ChatTextInputState {
        let length = inputText.utf16.count
        guard range.location >= 0, range.location <= length, range.length >= 0, range.length <= length - range.location else { return self }
        let source = range.length == length ? self : textInputState().fragment(in: range.location ..< NSMaxRange(range)).textInputState()
        return source.messageParts(limit: 0)?.first ?? source
    }

    public func messageTextEntities(_ detectLinks: [MessageTextEntityType] = [.Hashtag], extractDates extractDate: Bool = false) -> [MessageTextEntity] {
        var entities:[MessageTextEntity] = []
        for attribute in attributes {
            sw: switch attribute {
            case let .bold(range):
                entities.append(.init(range: range, type: .Bold))
            case let .strikethrough(range):
                entities.append(.init(range: range, type: .Strikethrough))
            case let .spoiler(range):
                entities.append(.init(range: range, type: .Spoiler))
            case let .underline(range):
                entities.append(.init(range: range, type: .Underline))
            case let .italic(range):
                entities.append(.init(range: range, type: .Italic))
            case let .pre(range, language):
                entities.append(.init(range: range, type: .Pre(language: language)))
            case let .code(range):
                entities.append(.init(range: range, type: .Code))
            case let .uid(range, uid):
                entities.append(.init(range: range, type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(uid)))))
            case let .url(range, url):
                entities.append(.init(range: range, type: .TextUrl(url: url)))
            case let .animated(range, _, fileId, _, _):
                entities.append(.init(range: range, type: .CustomEmoji(stickerPack: nil, fileId: fileId)))
            case let .quote(range, collapsed):
                entities.append(.init(range: range, type: .BlockQuote(isCollapsed: collapsed)))
            case let .date(range, date, format):
                entities.append(.init(range: range, type: .FormattedDate(format: format, date: date)))
            case .analyticsExcluded:
                break
            }
        }

        for link in detectedTextLinks(in: inputText, mentions: detectLinks.contains(.Mention), hashtags: detectLinks.contains(.Hashtag), commands: detectLinks.contains(.BotCommand)).sorted(by: { $0.range.location < $1.range.location }) {
            if link.text.hasPrefix("#") {
                entities.append(MessageTextEntity(range: link.range.lowerBound ..< link.range.upperBound, type: .Hashtag))
            } else if detectLinks.contains(.Url) {
                entities.append(MessageTextEntity(range: link.range.lowerBound ..< link.range.upperBound, type: .Url))
            }
        }

        let dateDetectionKey = "AutomaticDateDetectionEnabled1TGGrowingTextView"
        let dateDetectionEnabled = UserDefaults.settings.bool(forKey: dateDetectionKey)
        if extractDate && dateDetectionEnabled {
            let extractedDates = extractDates(from: inputText, words: appDateLexicon())
            for extracted in extractedDates {
                let overlaps = entities.contains { entity in
                    switch entity.type {
                    case .Bold, .Italic, .Strikethrough, .Underline, .Spoiler:
                        return false
                    default:
                        return entity.range.overlaps(extracted.range)
                    }
                }
                if !overlaps, let timestamp = Int32(exactly: extracted.date.timeIntervalSince1970.rounded(.towardZero)) {
                    let dateFormat: MessageTextEntityType.DateTimeFormat
                    switch extracted.format {
                    case .relative:
                        dateFormat = .relative
                    case let .full(hasTime, hasDate):
                        let timeFormat: MessageTextEntityType.DateTimeFormat.TimeFormat? = hasTime ? .short : nil
                        let dateFmt: MessageTextEntityType.DateTimeFormat.DateFormat? = hasDate ? .short : nil
                        dateFormat = .full(timeFormat: timeFormat, dateFormat: dateFmt, dayOfWeek: false)
                    }
                    entities.append(MessageTextEntity(range: extracted.range, type: .FormattedDate(format: dateFormat, date: timestamp)))
                }
            }
        }

        return entities
    }


}

package func chatInputStateText(_ inputText: String, attributes: [ChatTextInputAttribute], in sourceRange: NSRange? = nil, reusing live: NSAttributedString? = nil) -> NSAttributedString {
    let text = sourceRange.map { (inputText as NSString).substring(with: $0) } ?? inputText
    let result = NSMutableAttributedString(string: text)
    let reusable = live.flatMap { $0.string.utf8.elementsEqual(inputText.utf8) && sourceRange == nil ? $0 : nil }
    for attribute in attributes {
        let bounds = attribute.range
        var range = NSMakeRange(bounds.lowerBound, bounds.count)
        if let sourceRange {
            range = NSIntersectionRange(range, sourceRange)
            guard range.length > 0 else { continue }
            range.location -= sourceRange.location
        }
        switch attribute {
        case .bold:
            result.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
        case .italic:
            result.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
        case .code:
            result.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
        case let .pre(_, language):
            result.addAttribute(TextInputAttributes.code, value: language ?? "", range: range)
        case let .uid(_, id):
            result.addAttribute(TextInputAttributes.textMention, value: comparableValue(ChatTextInputTextMentionAttribute(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)))), range: range)
        case let .url(_, url):
            result.addAttribute(TextInputAttributes.textUrl, value: comparableValue(TextInputTextUrlAttribute(url: url)), range: range)
        case let .animated(_, emoji, fileId, file, collectionId):
            result.addAttribute(TextInputAttributes.customEmoji, value: comparableValue(TextInputTextCustomEmojiAttribute(collectionId: collectionId, fileId: fileId, file: file, emoji: emoji)), range: range)
        case .strikethrough:
            result.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
        case .underline:
            result.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
        case .spoiler:
            result.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range)
        case let .quote(_, collapsed):
            result.addAttribute(TextInputAttributes.quote, value: comparableValue(reusable.flatMap { reusableQuote(in: $0, range: range, collapsed: collapsed) } ?? TextInputTextQuoteAttribute(collapsed: collapsed)), range: range)
        case let .date(_, date, format):
            result.addAttribute(TextInputAttributes.formattedDate, value: comparableValue(TextInputTextDateAttribute(date: date, format: format)), range: range)
        case .analyticsExcluded:
            result.addAttribute(chatInputAnalyticsExcludedAttribute, value: true as NSNumber, range: range)
        }
    }
    return result
}

private func reusableQuote(in live: NSAttributedString, range: NSRange, collapsed: Bool) -> TextInputTextQuoteAttribute? {
    var effective = NSRange()
    guard let quote = originalValue(live.attribute(TextInputAttributes.quote, at: range.location, longestEffectiveRange: &effective, in: NSRange(location: 0, length: live.length))) as? TextInputTextQuoteAttribute,
          effective == range, quote.collapsed == collapsed else { return nil }
    return quote
}

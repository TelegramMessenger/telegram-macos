import Foundation; import PlatformServices
import Localization
import LoomCore
import Strings
import TelegramCore
import SwiftSignalKit
import TelegramRust

package let chatInputAnalyticsExcludedAttribute = NSAttributedString.Key(rawValue: "TelegramLocalInputAnalyticsExcluded")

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
    case animated(Range<Int>, String, Int64, TelegramMediaFile?, EngineItemCollectionId?)
    case quote(Range<Int>, Bool)
    case date(Range<Int>, Int32, format: MessageTextEntityType.DateTimeFormat? = .dateAndTime)
    case analyticsExcluded(Range<Int>)

    private static func flag(_ type: Int32, in range: Range<Int>) -> Self {
        switch type {
        case 1:
            .italic(range)
        case 4:
            .code(range)
        case 6:
            .strikethrough(range)
        case 7:
            .spoiler(range)
        case 8:
            .underline(range)
        case 12:
            .analyticsExcluded(range)
        default:
            .bold(range)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        let lowerBound = Int(try container.decode(Int32.self, forKey: "start"))
        let upperBound = Int(try container.decode(Int32.self, forKey: "end"))
        let range = lowerBound ..< upperBound

        let type: Int32 = try container.decode(Int32.self, forKey: "_rawValue")
        switch type {
        case 2:
            self = .pre(range, try container.decodeIfPresent(String.self, forKey: "language"))
        case 3:
            self = .uid(range, try container.decode(Int64.self, forKey: "uid"))
        case 5:
            self = .url(range, try container.decode(String.self, forKey: "url"))
        case 9:
            self = .animated(range, try container.decode(String.self, forKey: "id"), try container.decode(Int64.self, forKey: "fileId"), try container.decodeIfPresent(TelegramMediaFile.self, forKey: "file"), try container.decodeIfPresent(EngineItemCollectionId.self, forKey: "info"))
        case 10:
            self = .quote(range, try container.decodeIfPresent(Bool.self, forKey: "collapsed") ?? false)
        case 11:
            let format = try container.decodeIfPresent(Int32.self, forKey: "format")
            self = .date(range, try container.decode(Int32.self, forKey: "date"), format: format.map(MessageTextEntityType.DateTimeFormat.init(stored:)) ?? .dateAndTime)
        default:
            self = Self.flag(type, in: range)
        }
    }

    private var fields: (range: Range<Int>, weight: Int, storedType: Int32) {
        switch self {
        case let .bold(r):
            (r, 0, 0)
        case let .italic(r):
            (r, 1, 1)
        case let .pre(r, _):
            (r, 2, 2)
        case let .code(r):
            (r, 3, 4)
        case let .strikethrough(r):
            (r, 4, 6)
        case let .uid(r, _):
            (r, 5, 3)
        case let .url(r, _):
            (r, 6, 5)
        case let .spoiler(r):
            (r, 7, 7)
        case let .underline(r):
            (r, 8, 8)
        case let .animated(r, _, _, _, _):
            (r, 9, 9)
        case let .date(r, _, _):
            (r, 10, 11)
        case let .quote(r, _):
            (r, 11, 10)
        case let .analyticsExcluded(r):
            (r, 12, 12)
        }
    }

    public var range: Range<Int> { fields.range }
    public var weight: Int { fields.weight }

    public func isValueLess(than rhs: ChatTextInputAttribute) -> Bool {
        let left = fields, right = rhs.fields
        return (left.weight, left.range.lowerBound) < (right.weight, right.range.lowerBound)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        let fields = self.fields
        try container.encode(Int32(fields.range.lowerBound), forKey: "start")
        try container.encode(Int32(fields.range.upperBound), forKey: "end")
        try container.encode(fields.storedType, forKey: "_rawValue")
        switch self {
        case .bold, .italic, .code, .strikethrough, .spoiler, .underline, .analyticsExcluded:
            break
        case let .pre(_, language):
            try container.encodeIfPresent(language, forKey: "language")
        case let .uid(_, uid):
            try container.encode(uid, forKey: "uid")
        case let .url(_, url):
            try container.encode(url, forKey: "url")
        case let .animated(_, id, fileId, file, info):
            try container.encode(id, forKey: "id")
            try container.encode(fileId, forKey: "fileId")
            try container.encodeIfPresent(file, forKey: "file")
            try container.encodeIfPresent(info, forKey: "info")
        case let .quote(_, collapsed):
            try container.encode(collapsed, forKey: "collapsed")
        case let .date(_, date, format):
            try container.encode(date, forKey: "date")
            try container.encode(format?.rawValue ?? 0, forKey: "format")
        }
    }
}

public extension ChatTextInputAttribute {
    internal var isAnimated: Bool { if case .animated = self { true } else { false } }
    internal var isExcluded: Bool { if case .analyticsExcluded = self { true } else { false } }

    func isSameAttribute(_ rhs: ChatTextInputAttribute) -> Bool {
        switch (self, rhs) {
        case (.quote, _), (.animated, _):
            false
        case let (.url(_, left), .url(_, right)):
            left.utf8.elementsEqual(right.utf8)
        default:
            updateRange(rhs.range) == rhs
        }
    }

    func updateRange(_ range: Range<Int>) -> ChatTextInputAttribute {
        switch self {
        case .bold, .italic, .code, .strikethrough, .spoiler, .underline, .analyticsExcluded:
            Self.flag(fields.storedType, in: range)
        case let .pre(_, language):
            .pre(range, language)
        case let .uid(_, uid):
            .uid(range, uid)
        case let .url(_, url):
            .url(range, url)
        case let .animated(_, id, fileId, file, info):
            .animated(range, id, fileId, file, info)
        case let .quote(_, collapsed):
            .quote(range, collapsed)
        case let .date(_, date, format):
            .date(range, date, format: format)
        }
    }
}


public func chatTextAttributes(from entities: TextEntitiesMessageAttribute) -> [ChatTextInputAttribute] {
    entities.entities.compactMap { entity in
        switch entity.type {
        case .Bold:
            .bold(entity.range)
        case .Italic:
            .italic(entity.range)
        case .Code:
            .code(entity.range)
        case let .Pre(language):
            .pre(entity.range, language)
        case let .TextMention(peerId):
            .uid(entity.range, peerId.id._internalGetInt64Value())
        case let .TextUrl(url):
            .url(entity.range, url)
        case .Strikethrough:
            .strikethrough(entity.range)
        case .Spoiler:
            .spoiler(entity.range)
        case .Underline:
            .underline(entity.range)
        case let .CustomEmoji(_, fileId):
            .animated(entity.range, "\(UInt32.random(in: .min ... .max))", fileId, nil, nil)
        case let .BlockQuote(collapsed):
            .quote(entity.range, collapsed)
        case let .FormattedDate(format, date):
            .date(entity.range, date, format: format)
        default:
            nil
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
        selectionRange == rhs.selectionRange && hasSameContent(as: rhs)
    }

    public func hasSameContent(as rhs: ChatTextInputState) -> Bool {
        self === rhs || attributes == rhs.attributes && inputText.utf16.elementsEqual(rhs.inputText.utf16)
    }

    public let inputText: String
    public let selectionRange: Range<Int>
    public let attributes: [ChatTextInputAttribute]
    public var hasExcludedAnalytics: Bool { attributes.contains { $0.isExcluded && !$0.range.isEmpty } }
    public var excludingAnalytics: ChatTextInputState {
        let length = inputText.utf16.count
        guard length > 0 else { return self }
        return ChatTextInputState(inputText: inputText, selectionRange: selectionRange, attributes: attributes + [.analyticsExcluded(0 ..< length)])
    }

    public convenience init() { self.init(inputText: "") }

    public convenience init(inputText: String) {
        let end = inputText.length
        self.init(inputText: inputText, selectionRange: end ..< end, attributes: [])
    }

    public init(inputText: String, selectionRange: Range<Int>, attributes: [ChatTextInputAttribute]) {
        self.inputText = inputText
        self.selectionRange = selectionRange
        self.attributes = attributes.sorted(by: <)
    }

    public var inlineMedia: [EngineMedia.Id: EngineRawMedia] {
        attributes.reduce(into: [:]) { media, attribute in
            if case let .animated(_, _, fileId, file?, _) = attribute { media[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] = file }
        }
    }

    public var upstairCollections: [EngineItemCollectionId] {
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
        let attributes = self.attributes.compactMap { attr -> ChatTextInputAttribute? in
            guard case let .animated(range, _, fileId, file, info) = attr else { return attr }
            guard isPremium || file?.isPremiumEmoji != true else { return nil }
            return .animated(range, "\(Int64.random(in: .min ... .max))", fileId, file, info)
        }
        return .init(inputText: self.inputText, selectionRange: self.selectionRange, attributes: attributes)
    }

    public func textInputState() -> Updated_ChatTextInputState {
        return Updated_ChatTextInputState(string: inputText, attributes: attributes, selectionRange: selectionRange)
    }

    public static let markdownParsingLimit = 16_384

    public func expandingEmojiShortcuts(handle: UInt64) -> ChatTextInputState {
        var input: [UInt8] = []
        draftEditsPut(inputText, &input); draftEditsPut(UInt64(max(0, selectionRange.lowerBound)), &input); draftEditsPut(UInt64(max(0, selectionRange.upperBound)), &input); draftEditsPutMarks(attributes, languages: nil, &input)
        guard let bytes = telegram_draft_expand(handle, input, input.count).bytes, let decoded = draftEditsDecode(bytes, attributes: attributes) else { return self }
        return ChatTextInputState(inputText: decoded.text, selectionRange: decoded.selection, attributes: decoded.attributes)
    }

    private func splitWithRust(mode: UInt8, a: Int, b: Int) -> [(sourceEnd: Int, state: ChatTextInputState)] {
        var input: [UInt8] = [mode]
        func putU32(_ value: UInt32) {
            for shift in stride(from: 0, to: 32, by: 8) { input.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        putU32(UInt32(clamping: max(0, a)))
        if mode == 1 { putU32(UInt32(clamping: max(0, b))) }
        draftEditsAppendInput(inputText, attributes, to: &input)
        guard let bytes = telegram_message_parts_split(0, input, input.count).bytes else { return [] }
        var reader = DraftReader(bytes: bytes[...], wordSize: 4)
        guard let langCount = reader.number(), langCount <= reader.bytes.count / 4 else { return [] }
        var outLanguages: [String] = []
        outLanguages.reserveCapacity(langCount)
        for _ in 0 ..< langCount {
            guard let language = reader.text() else { return [] }
            outLanguages.append(language)
        }
        guard let partCount = reader.number(), partCount <= reader.bytes.count / 12 else { return [] }
        var parts: [(sourceEnd: Int, state: ChatTextInputState)] = []
        parts.reserveCapacity(partCount)
        for _ in 0 ..< partCount {
            guard let sourceEnd = reader.number(), let text = reader.text(), let marks = reader.marks(attributes, languages: outLanguages) else { return [] }
            parts.append((sourceEnd, ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: marks)))
        }
        return reader.bytes.isEmpty ? parts : []
    }

    public func splitParts(limit: Int) -> [ChatTextInputState] {
        splitWithRust(mode: 0, a: limit, b: 0).map(\.state)
    }

    public func splitPartsWithSource(limit: Int) -> [(source: String, state: ChatTextInputState)] {
        let parts = splitWithRust(mode: 0, a: limit, b: 0)
        if parts.count == 1 && parts[0].sourceEnd == inputText.utf16.count {
            return [(inputText, parts[0].state)]
        }
        let units = Array(inputText.utf16)
        var start = 0
        return parts.map { part in
            let end = min(units.count, max(start, part.sourceEnd))
            let source = String(decoding: units[start ..< end], as: UTF16.self)
            start = end
            return (source, part.state)
        }
    }

    public func subInputState(from range: NSRange) -> ChatTextInputState {
        splitWithRust(mode: 1, a: range.location, b: NSMaxRange(range)).first?.state ?? ChatTextInputState()
    }


    public func messageTextEntities(_ detectLinks: [MessageTextEntityType] = [.Hashtag], extractDates extractDate: Bool = false) -> [MessageTextEntity] {
        var entities = attributes.compactMap { attribute -> MessageTextEntity? in
            let type: MessageTextEntityType
            switch attribute {
            case .bold:
                type = .Bold
            case .strikethrough:
                type = .Strikethrough
            case .spoiler:
                type = .Spoiler
            case .underline:
                type = .Underline
            case .italic:
                type = .Italic
            case let .pre(_, language):
                type = .Pre(language: language)
            case .code:
                type = .Code
            case let .uid(_, uid):
                type = .TextMention(peerId: mentionedPeer(uid))
            case let .url(_, url):
                type = .TextUrl(url: url)
            case let .animated(_, _, fileId, _, _):
                type = .CustomEmoji(stickerPack: nil, fileId: fileId)
            case let .quote(_, collapsed):
                type = .BlockQuote(isCollapsed: collapsed)
            case let .date(_, date, format):
                type = .FormattedDate(format: format, date: date)
            case .analyticsExcluded:
                return nil
            }
            return MessageTextEntity(range: attribute.range, type: type)
        }

        for link in detectedTextLinks(in: inputText, mentions: detectLinks.contains(.Mention), hashtags: detectLinks.contains(.Hashtag), commands: detectLinks.contains(.BotCommand)).sorted(by: { $0.range.location < $1.range.location }) {
            let hashtag = link.text.hasPrefix("#")
            guard hashtag || detectLinks.contains(.Url) else { continue }
            entities.append(MessageTextEntity(range: link.range.lowerBound ..< link.range.upperBound, type: hashtag ? .Hashtag : .Url))
        }

        guard extractDate, UserDefaults.settings.bool(forKey: "AutomaticDateDetectionEnabled1TGGrowingTextView") else { return entities }
        for extracted in extractDates(from: inputText, words: appDateLexicon()) {
            let overlaps = entities.contains { entity in
                switch entity.type {
                case .Bold, .Italic, .Strikethrough, .Underline, .Spoiler:
                    false
                default:
                    entity.range.overlaps(extracted.range)
                }
            }
            guard !overlaps, let timestamp = Int32(exactly: extracted.date.timeIntervalSince1970.rounded(.towardZero)) else { continue }
            let format: MessageTextEntityType.DateTimeFormat = switch extracted.format {
            case .relative:
                .relative
            case let .full(time, date):
                .full(timeFormat: time ? .short : nil, dateFormat: date ? .short : nil, dayOfWeek: false)
            }
            entities.append(MessageTextEntity(range: extracted.range, type: .FormattedDate(format: format, date: timestamp)))
        }
        return entities
    }
}

private func mentionedPeer(_ id: Int64) -> EnginePeer.Id {
    EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
}

package func chatInputStateText(_ inputText: String, attributes: [ChatTextInputAttribute], in sourceRange: NSRange? = nil, reusing live: NSAttributedString? = nil) -> NSAttributedString {
    let text = sourceRange.map { (inputText as NSString).substring(with: $0) } ?? inputText
    let result = NSMutableAttributedString(string: text)
    let reusable = live.flatMap { $0.string.utf8.elementsEqual(inputText.utf8) && sourceRange == nil ? $0 : nil }
    for attribute in attributes {
        var range = NSRange(attribute.range)
        if let sourceRange {
            range = NSIntersectionRange(range, sourceRange)
            guard range.length > 0 else { continue }
            range.location -= sourceRange.location
        }
        func add(_ key: NSAttributedString.Key, _ value: Any = true as NSNumber) {
            result.addAttribute(key, value: value, range: range)
        }
        switch attribute {
        case .bold:
            add(TextInputAttributes.bold)
        case .italic:
            add(TextInputAttributes.italic)
        case .code:
            add(TextInputAttributes.monospace)
        case let .pre(_, language):
            add(TextInputAttributes.code, language ?? "")
        case let .uid(_, id):
            add(TextInputAttributes.textMention, comparableValue(ChatTextInputTextMentionAttribute(peerId: mentionedPeer(id))))
        case let .url(_, url):
            add(TextInputAttributes.textUrl, comparableValue(TextInputTextUrlAttribute(url: url)))
        case let .animated(_, emoji, fileId, file, collectionId):
            add(TextInputAttributes.customEmoji, comparableValue(TextInputTextCustomEmojiAttribute(collectionId: collectionId, fileId: fileId, file: file, emoji: emoji)))
        case .strikethrough:
            add(TextInputAttributes.strikethrough)
        case .underline:
            add(TextInputAttributes.underline)
        case .spoiler:
            add(TextInputAttributes.spoiler)
        case let .quote(_, collapsed):
            let quote = reusable.flatMap { reusableQuote(in: $0, range: range, collapsed: collapsed) } ?? TextInputTextQuoteAttribute(collapsed: collapsed)
            add(TextInputAttributes.quote, comparableValue(quote))
        case let .date(_, date, format):
            add(TextInputAttributes.formattedDate, comparableValue(TextInputTextDateAttribute(date: date, format: format)))
        case .analyticsExcluded:
            add(chatInputAnalyticsExcludedAttribute)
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

import Cocoa
import IdentifiedEquatable
import LoomNative
import TelegramCore
import Postbox
import SwiftSignalKit

public let chatInputAnalyticsExcludedAttribute = NSAttributedString.Key(rawValue: "TelegramLocalInputAnalyticsExcluded")

public func chatInputTextExcludingAnalytics(_ text: NSAttributedString) -> NSAttributedString {
    guard text.length > 0 else { return text }
    let result = NSMutableAttributedString(attributedString: text)
    result.addAttribute(chatInputAnalyticsExcludedAttribute, value: true as NSNumber, range: NSRange(location: 0, length: result.length))
    return result
}

private func concatAttributes(_ attributes: [ChatTextInputAttribute]) -> [ChatTextInputAttribute] {
    guard !attributes.isEmpty else { return [] }

    let sortedAttributes = attributes.sorted { $0.weight < $1.weight }
    var mergedAttributes = [ChatTextInputAttribute]()

    var currentAttribute = sortedAttributes.first!

    for attribute in sortedAttributes.dropFirst() {
        if currentAttribute.isSameAttribute(attribute) && currentAttribute.intersectsOrAdjacent(with: attribute) {
            currentAttribute.merge(with: attribute)
        } else {
            mergedAttributes.append(currentAttribute)
            currentAttribute = attribute
        }
    }
    // Append the last merged or unmerged attribute
    mergedAttributes.append(currentAttribute)

    return mergedAttributes
}

private let codeLanguageCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+#-._"))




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
    case date(Range<Int>, Int32)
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
            self = .date(range, try container.decode(Int32.self, forKey: "date"))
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
        case let .date(_, date):
            try container.encode(Int32(11), forKey: "_rawValue")
            try container.encode(date, forKey: "date")
        case .analyticsExcluded:
            try container.encode(Int32(12), forKey: "_rawValue")
        }
    }

}

public extension ChatTextInputAttribute {


    func isSameAttribute(_ rhs: ChatTextInputAttribute) -> Bool {
        switch self {
        case .bold:
            return self.weight == rhs.weight
        case .strikethrough:
            return self.weight == rhs.weight
        case .spoiler:
            return self.weight == rhs.weight
        case .underline:
            return self.weight == rhs.weight
        case .italic:
            return self.weight == rhs.weight
        case let .pre(_, language):
            if case let .pre(_, otherLanguage) = rhs {
                return language == otherLanguage
            }
            return false
        case .code:
            return self.weight == rhs.weight
        case .quote:
            return false
        case let .uid(_, id):
            switch rhs {
            case .uid(_, id):
                return true
            default:
                return false
            }
        case let .url(_, string):
            switch rhs {
            case .url(_, string):
                return true
            default:
                return false
            }
        case .animated:
            return false
        case .date, .analyticsExcluded:
            return self.weight == rhs.weight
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
        case let .bold(range), let .italic(range), let .pre(range, _), let .code(range), let .strikethrough(range), let .spoiler(range), let .underline(range):
            return range
        case let .uid(range, _):
            return range
        case let .url(range, _):
            return range
        case let .animated(range, _, _, _, _):
            return range
        case let .quote(range, _):
            return range
        case let .date(range, _), let .analyticsExcluded(range):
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
        case let .date(_, date):
            return .date(range, date)
        case .analyticsExcluded:
            return .analyticsExcluded(range)
        }
    }
}


public func chatTextAttributes(from entities:TextEntitiesMessageAttribute, associatedMedia:[MediaId : Media] = [:]) -> [ChatTextInputAttribute] {
    var inputAttributes:[ChatTextInputAttribute] = []
    for entity in entities.entities {
        switch entity.type {
        case .Bold:
            inputAttributes.append(.bold(entity.range))
        case .Italic:
            inputAttributes.append(.italic(entity.range))
        case .Code:
            inputAttributes.append(.code(entity.range))
        case let .Pre(language):
            inputAttributes.append(.pre(entity.range, language))
        case let .TextMention(peerId: peerId):
            inputAttributes.append(.uid(entity.range, peerId.id._internalGetInt64Value()))
        case let .TextUrl(url):
            inputAttributes.append(.url(entity.range, url))
        case .Strikethrough:
            inputAttributes.append(.strikethrough(entity.range))
        case .Spoiler:
            inputAttributes.append(.spoiler(entity.range))
        case .Underline:
            inputAttributes.append(.underline(entity.range))
        case let .CustomEmoji(_, fileId):
            inputAttributes.append(.animated(entity.range, "\(arc4random())", fileId, nil, nil))
        case let .BlockQuote(collapsed):
            inputAttributes.append(.quote(entity.range, collapsed))
        case let .FormattedDate(_, date):
            inputAttributes.append(.date(entity.range, date))
        default:
            break
        }
    }
    return inputAttributes
}

public func chatTextAttributes(from attributedText: NSAttributedString) -> [ChatTextInputAttribute] {

    var parsedAttributes: [ChatTextInputAttribute] = []
    attributedText.enumerateAttributes(in: NSRange(location: 0, length: attributedText.length), options: [], using: { attributes, range, _ in
        for (key, value) in attributes {
            let range = range.location ..< (range.location + range.length)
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
                parsedAttributes.append(.animated(range, value.emoji, value.fileId, value.file, value.collectionId))
            } else if key == TextInputAttributes.embedded, let value = value as? EmbeddedCustomEmojiAttributeValue, let emoji = value.customEmojiAttribute {
                parsedAttributes.append(.animated(range, emoji.emoji, emoji.fileId, emoji.file, nil))
            } else if key == TextInputAttributes.strikethrough {
                parsedAttributes.append(.strikethrough(range))
            } else if key == TextInputAttributes.underline {
                parsedAttributes.append(.underline(range))
            } else if key == TextInputAttributes.spoiler {
                parsedAttributes.append(.spoiler(range))
            } else if key == TextInputAttributes.formattedDate, let value = value as? TextInputTextDateAttribute {
                parsedAttributes.append(.date(range, value.date))
            }
        }
    })
    attributedText.enumerateAttribute(TextInputAttributes.code, in: NSRange(location: 0, length: attributedText.length), options: [], using: { value, range, _ in
        if let language = value as? String {
            parsedAttributes.append(.pre(range.location ..< NSMaxRange(range), language))
        }
    })
    attributedText.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: attributedText.length), options: [], using: { value, range, _ in
        if let value = value as? TextInputTextQuoteAttribute {
            parsedAttributes.append(.quote(range.location ..< (range.location + range.length), value.collapsed))
        }
    })
    return parsedAttributes
}

public final class ChatTextInputState: Codable, ValueEquatable {
    public func isValueEqual(to rhs: ChatTextInputState) -> Bool {
        let lhs = self
        if lhs === rhs {
            return true
        }
        return lhs.selectionRange == rhs.selectionRange && lhs.attributes == rhs.attributes && lhs.inputText == rhs.inputText
    }

    public let inputText: String


    public let attributes:[ChatTextInputAttribute]
    public var hasExcludedAnalytics: Bool {
        return attributes.contains { attribute in
            if case let .analyticsExcluded(range) = attribute { return !range.isEmpty }
            return false
        }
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

    public init(attributedText: NSAttributedString, selectionRange: Range<Int>) {
        self.inputText = attributedText.string
        self.selectionRange = selectionRange
        self.attributes = chatTextAttributes(from: attributedText)
    }



    public var inlineMedia: [MediaId : Media] {
        var media:[MediaId : Media] = [:]
        for attribute in attributes {
            switch attribute {
            case .animated(_, _, let fileId, let file, _):
                if let file = file {
                    media[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] = file
                }
            default:
                break
            }
        }
        return media
    }

    public var upstairCollections: [ItemCollectionId] {
        var media:[ItemCollectionId] = []
        for attribute in attributes {
            switch attribute {
            case let .animated(_, _, _, _, info):
                if let info = info {
                    if !media.contains(info) {
                        media.append(info)
                    }
                }
            default:
                break
            }
        }
        return media
    }

    public var withoutAnimatedEmoji: ChatTextInputState {
        let attrs = self.attributes.filter { attr in
            switch attr {
            case .animated:
                return false
            default:
                return true
            }
        }
        return .init(inputText: self.inputText, selectionRange: self.selectionRange, attributes: attrs)
    }


    public func removeAttribute(_ attribute: ChatTextInputAttribute) -> ChatTextInputState {
        var attrs = self.attributes
        attrs.removeAll(where: {
            $0 == attribute
        })
        return .init(inputText: self.inputText, selectionRange: self.selectionRange, attributes: attrs)
    }

    public func withUpdatedRange(_ range: Range<Int>) -> ChatTextInputState {
        return .init(inputText: self.inputText, selectionRange: range, attributes: attributes)
    }

    public func isFirstAnimatedEmoji(_ string: String) -> Bool {
        for attribute in attributes {
            switch attribute {
            case let .animated(range, _, _, _, _):
                if range == 0 ..< string.length {
                    return true
                }
            default:
                break
            }
        }
        return false
    }
    public func isAnimatedEmoji(at r: NSRange) -> Bool {
        for attribute in attributes {
            switch attribute {
            case let .animated(range, _, _, _, _):
                if range.lowerBound == r.lowerBound && range.upperBound == range.upperBound {
                    return true
                }
            default:
                break
            }
        }
        return false
    }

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
        try container.encode(self.attributes.filter { attribute in
            if case .analyticsExcluded = attribute { return false }
            return true
        }, forKey: "t.a")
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
                return .animated(range, "\(arc4random64())", fileId, file, info)
            default:
                return attr
            }
        }
        return .init(inputText: self.inputText, selectionRange: self.selectionRange, attributes: attributes)
    }

    public func textInputState() -> Updated_ChatTextInputState {
        let result = NSMutableAttributedString(string: self.inputText)
        for attribute in self.attributes {
            let range = NSRange(location: attribute.range.lowerBound, length: attribute.range.count)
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
                result.addAttribute(TextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))), range: range)
            case let .url(_, url):
                result.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: url), range: range)
            case let .animated(_, emoji, fileId, file, collectionId):
                result.addAttribute(TextInputAttributes.customEmoji, value: TextInputTextCustomEmojiAttribute(collectionId: collectionId, fileId: fileId, file: file, emoji: emoji), range: range)
            case .strikethrough:
                result.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
            case .underline:
                result.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
            case .spoiler:
                result.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range)
            case let .quote(_, collapsed):
                result.addAttribute(TextInputAttributes.quote, value: TextInputTextQuoteAttribute(collapsed: collapsed), range: range)
            case let .date(_, date):
                result.addAttribute(TextInputAttributes.formattedDate, value: TextInputTextDateAttribute(date: date), range: range)
            case .analyticsExcluded:
                result.addAttribute(chatInputAnalyticsExcludedAttribute, value: true as NSNumber, range: range)
            }
        }
        return .init(inputText: result, selectionRange: self.selectionRange)

    }

    public func attributedString() -> NSAttributedString {
        return self.textInputState().inputText
    }

    public func makeAttributeString(addPreAsBlock: Bool = false) -> NSAttributedString {
        let string = self.textInputState().inputText.mutableCopy() as! NSMutableAttributedString
        var pres:[(Range<Int>, String)] = []

        for attribute in attributes {
            switch attribute {
            case let .pre(range, language):
                if addPreAsBlock {
                    string.removeAttribute(TextInputAttributes.code, range: NSRange(location: range.lowerBound, length: range.count))
                    pres.append((range, language ?? ""))
                }
            default:
                break
            }
        }
        if addPreAsBlock {
            var offset: Int = 0
            for (pre, language) in pres.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
                let code = string.string.nsstring.substring(with: NSMakeRange(pre.lowerBound + offset, pre.count))
                let longestBacktickRun = code.components(separatedBy: CharacterSet(charactersIn: "`").inverted).map(\.count).max() ?? 0
                let symbols = String(repeating: "`", count: max(3, longestBacktickRun + 1))
                let multiline = code.rangeOfCharacter(from: CharacterSet(charactersIn: "\n\u{2028}")) != nil
                let opening = symbols + language + (language.isEmpty && !multiline && !code.hasPrefix("`") ? "" : "\n")

                var fenceAttributes: [NSAttributedString.Key: Any] = [:]
                var quoteRange = NSRange()
                if !pre.isEmpty, let quote = string.attribute(TextInputAttributes.quote, at: pre.lowerBound + offset, longestEffectiveRange: &quoteRange, in: NSMakeRange(0, string.length)), NSMaxRange(quoteRange) >= pre.upperBound + offset {
                    fenceAttributes[TextInputAttributes.quote] = quote
                }

                string.insert(.initialize(string: opening), at: pre.lowerBound + offset)
                string.addAttributes(fenceAttributes, range: NSMakeRange(pre.lowerBound + offset, opening.length))
                offset += opening.length

                string.insert(.initialize(string: symbols), at: pre.upperBound + offset)
                string.addAttributes(fenceAttributes, range: NSMakeRange(pre.upperBound + offset, symbols.length))
                offset += symbols.length
            }
        }

        return string.copy() as! NSAttributedString
    }


    public static let markdownParsingLimit = 16_384

    public var literalRanges: [NSRange] {
        var ranges: [NSRange] = []
        for attribute in attributes {
            switch attribute {
            case .pre, .code, .uid, .url:
                ranges.append(NSMakeRange(attribute.range.lowerBound, attribute.range.count))
            default:
                break
            }
        }
        guard (inputText as NSString).length <= ChatTextInputState.markdownParsingLimit, inputText.utf8.contains(0x60) else {
            return ranges
        }
        let source: NSString
        if inputText.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{fffc}" }) {
            source = inputText.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{fffc}", with: "\n", options: .literal) as NSString
        } else {
            source = inputText as NSString
        }
        let scanner = ComposerMarkdownScanner(source)
        var cursor = 0
        while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {
            let pre = match.range(at: 3)
            if pre.location != NSNotFound {
                ranges.append(pre)
            }
            let code = match.range(at: 8)
            if code.location != NSNotFound, source.substring(with: match.range(at: 7)) == "`" {
                ranges.append(code)
            }
            cursor = NSMaxRange(match.range)
        }
        return ranges
    }

    public func subInputState(from range: NSRange) -> ChatTextInputState {
//        let subText = convertMarkdownToAttributes(attributedString().attributedSubstring(from: range)).trimmed
//        let attributes = chatTextAttributes(from: subText)



        let subText: NSAttributedString
        let parsedAttributes: [ChatTextInputAttribute]
        if self.attributes.isEmpty {
            subText = NSAttributedString(string: (inputText as NSString).substring(with: range)).trimmed
            parsedAttributes = []
        } else {
            subText = attributedString().attributedSubstring(from: range).trimmed
            parsedAttributes = chatTextAttributes(from: subText)
        }
        let hasExcludedAnalytics = parsedAttributes.contains { attribute in
            if case .analyticsExcluded = attribute { return true }
            return false
        }
        let localAttributes = parsedAttributes.filter { attribute in
            if case .analyticsExcluded = attribute { return false }
            return true
        }


        let source = subText.string as NSString
        var appliedText = subText.string
        var attributes:[ChatTextInputAttribute] = []

        var offsetRanges:[NSRange] = []
        var removals:[(range: NSRange, length: Int)] = []
        var enclosedCodeAttributes: Set<Int> = []
        if source.length <= ChatTextInputState.markdownParsingLimit {
            let scanner = ComposerMarkdownScanner(source)

            var skipIndexes:Set<Int> = Set()
            if !localAttributes.isEmpty {
                var index: Int = 0
                var matches: [ComposerMarkdownMatch] = []
                var matchCursor = 0
                while let match = scanner.firstMatch(anchorStart: matchCursor, from: matchCursor) {
                    matches.append(match)
                    matchCursor = NSMaxRange(match.range)
                }
                for match in matches {
                    var enclosed: Set<Int> = []
                    for (attributeIndex, attr) in localAttributes.enumerated() {
                        let range = match.range
                        let attrRange = NSMakeRange(attr.range.lowerBound, attr.range.upperBound - attr.range.lowerBound)
                        if attrRange.intersection(range) != nil {
                            // Code entities can't carry nested formatting, so inline formatting that
                            // lies entirely inside a code body is dropped in favour of the code entity.
                            let body = match.range(at: 3)
                            let closing = match.range(at: 4)
                            let inlineCode = match.range(at: 8)
                            var isQuote = false
                            var isPre = false
                            switch attr {
                            case .quote:
                                isQuote = true
                            case .pre:
                                isPre = true
                            default:
                                break
                            }
                            if !isQuote, body.location != NSNotFound, attrRange.location >= body.location, NSMaxRange(attrRange) <= NSMaxRange(isPre ? closing : body) {
                                enclosed.insert(attributeIndex)
                            } else if !isQuote, !isPre, inlineCode.location != NSNotFound, source.substring(with: match.range(at: 7)) == "`", attrRange.location >= inlineCode.location, NSMaxRange(attrRange) <= NSMaxRange(inlineCode) {
                                enclosed.insert(attributeIndex)
                            } else if case .quote = attr, body.location != NSNotFound, attrRange.location <= match.range(at: 2).location, NSMaxRange(attrRange) >= NSMaxRange(closing) {
                                continue
                            } else {
                                skipIndexes.insert(index)
                            }
                        }
                    }
                    if !skipIndexes.contains(index) {
                        enclosedCodeAttributes.formUnion(enclosed)
                    }
                    index += 1
                }
            }


            var rawOffset:Int = 0
            var newText:[String] = []
            var index: Int = 0
            var cursor = 0
            while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {

                let relativeLocation = match.range.location - cursor

                let matchIndex = rawOffset + relativeLocation



                newText.append(source.substring(with: NSMakeRange(cursor, relativeLocation)))

                var pre = match.range(at: 3)


                if pre.location != NSNotFound {
                    if !skipIndexes.contains(index) {
                        var text = source.substring(with: pre)

                        var language: String = ""
                        let newLineRange = text.nsstring.range(of: "\n")
                        if newLineRange.location != 0 && newLineRange.location != NSNotFound {
                            let lang = text.nsstring.substring(with: NSMakeRange(0, newLineRange.location))
                            let code = text.nsstring.substring(from: newLineRange.location)
                            if lang.rangeOfCharacter(from: codeLanguageCharacters.inverted) == nil, !code.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty {
                                language = lang
                                offsetRanges.append(NSMakeRange(matchIndex + newLineRange.location, lang.length))
                                text = String(text.nsstring.substring(with: NSMakeRange(newLineRange.location, text.length - newLineRange.location)))
                                rawOffset -= newLineRange.location
                            }
                        }
                        if text.length > 1, text.nsstring.substring(to: 1) == "\n" {
                            text = text.nsstring.substring(from: 1)
                            offsetRanges.append(NSMakeRange(matchIndex + match.range(at: 1).length, 1))
                            rawOffset -= 1
                        }

                        rawOffset -= match.range(at: 2).length + match.range(at: 4).length
                        newText.append(source.substring(with: match.range(at: 1)) + text + source.substring(with: match.range(at: 5)))
                        attributes.append(.pre(matchIndex + match.range(at: 1).length ..< matchIndex + match.range(at: 1).length + text.length, language))
                        let fences = NSMakeRange(match.range(at: 2).location, NSMaxRange(match.range(at: 4)) - match.range(at: 2).location)
                        removals.append((fences, fences.length - text.length))
                        offsetRanges.append(NSMakeRange(matchIndex + match.range(at: 1).length, match.range(at: 2).length))
                        offsetRanges.append(NSMakeRange(matchIndex + match.range(at: 1).length + text.length + match.range(at: 2).length, match.range(at: 4).length))
                    } else {
                        let text = source.substring(with: pre)
                        let entity = source.substring(with: match.range(at: 2))
                        newText.append(source.substring(with: match.range(at: 1)) + entity + text + entity + source.substring(with: match.range(at: 5)))
                    }
                }

                pre = match.range(at: 8)
                if pre.location != NSNotFound {
                    let text = source.substring(with: pre)
                    if !skipIndexes.contains(index) {

                        let left = match.range(at: 6)

                        let entity = source.substring(with: match.range(at: 7))
                        newText.append(source.substring(with: left) + text + source.substring(with: match.range(at: 9)))


                        switch entity {
                        case "`":
                            attributes.append(.code(matchIndex + left.length ..< matchIndex + left.length + text.length))
                        case "**":
                            attributes.append(.bold(matchIndex + left.length ..< matchIndex + left.length + text.length))
                        case "~~":
                            attributes.append(.strikethrough(matchIndex + left.length ..< matchIndex + left.length + text.length))
                        case "__":
                            attributes.append(.italic(matchIndex + left.length ..< matchIndex + left.length + text.length))
                        case "||":
                            attributes.append(.spoiler(matchIndex + left.length ..< matchIndex + left.length + text.length))
                        default:
                            break
                        }

                        offsetRanges.append(NSMakeRange(matchIndex + left.length, entity.length))
                        offsetRanges.append(NSMakeRange(matchIndex + left.length + text.length, entity.length))
                        removals.append((NSMakeRange(match.range(at: 7).location, text.length + entity.length * 2), entity.length * 2))

                        rawOffset -= match.range(at: 7).length * 2
                    } else {
                        let entity = source.substring(with: match.range(at: 7))
                        newText.append(source.substring(with: match.range(at: 6)) + entity + text + entity + source.substring(with: match.range(at: 9)))
                    }
                }
                cursor = NSMaxRange(match.range)
                rawOffset += relativeLocation + match.range(at: 0).length

                index += 1
            }

            newText.append(source.substring(from: cursor))
            appliedText = newText.joined()
        }

        for (attributeIndex, attr) in localAttributes.enumerated() {
            if enclosedCodeAttributes.contains(attributeIndex) {
                continue
            }
            var newRange = NSMakeRange(attr.range.lowerBound, (attr.range.upperBound - attr.range.lowerBound))
            for offsetRange in offsetRanges {
                if offsetRange.location < newRange.location {
                    newRange.location -= offsetRange.length
                }
//                if newRange.intersection(offsetRange) != nil {
//                    newRange.length -= offsetRange.length
//                }
            }


            //if newRange.lowerBound >= range.location && newRange.upperBound <= range.location + range.length {
                switch attr {
                case .bold:
                    attributes.append(.bold(newRange.min ..< newRange.max))
                case .italic:
                    attributes.append(.italic(newRange.min ..< newRange.max))
                case let .pre(_, language):
                    attributes.append(.pre(newRange.min ..< newRange.max, language))
                case .code:
                    attributes.append(.code(newRange.min ..< newRange.max))
                case .strikethrough:
                    attributes.append(.strikethrough(newRange.min ..< newRange.max))
                case .underline:
                    attributes.append(.underline(newRange.min ..< newRange.max))
                case .spoiler:
                    attributes.append(.spoiler(newRange.min ..< newRange.max))
                case let .uid(_, uid):
                    attributes.append(.uid(newRange.min ..< newRange.max, uid))
                case let .url(_, url):
                    attributes.append(.url(newRange.min ..< newRange.max, url))
                case let .quote(_, collapsed):
                    let removed = removals.filter { attr.range.lowerBound <= $0.range.location && NSMaxRange($0.range) <= attr.range.upperBound }.reduce(0) { $0 + $1.length }
                    attributes.append(.quote(newRange.min ..< newRange.max - removed, collapsed))
                case let .animated(_, id, fileId, file, itemId):
                    attributes.append(.animated(newRange.min ..< newRange.max, id, fileId, file, itemId))
                case let .date(_, date):
                    attributes.append(.date(newRange.min ..< newRange.max, date))
                case .analyticsExcluded:
                    break
                }
          //  }
        }

        let charset = CharacterSet.whitespacesAndNewlines

        while !appliedText.isEmpty, let range = appliedText.rangeOfCharacter(from: charset), range.lowerBound == appliedText.startIndex {

            let oldLength = appliedText.length
            appliedText.removeSubrange(range)
            let newLength = appliedText.length

            let symbolLength = oldLength - newLength

            for (i, attr) in attributes.enumerated() {
                let updated: ChatTextInputAttribute
                if attr.range.lowerBound == 0 {
                    updated = attr.updateRange(0 ..< max(attr.range.upperBound - symbolLength, 0))
                } else {
                    updated = attr.updateRange(attr.range.lowerBound - symbolLength ..< max(attr.range.upperBound - symbolLength, attr.range.lowerBound - symbolLength))
                }
                attributes[i] = updated
            }
        }



        while !appliedText.isEmpty, let range = appliedText.rangeOfCharacter(from: charset, options: [], range: appliedText.index(before: appliedText.endIndex) ..< appliedText.endIndex), range.upperBound == appliedText.endIndex {

            let oldLength = appliedText.length
            appliedText.removeSubrange(range)
            let newLength = appliedText.length

            let symbolLength = oldLength - newLength

            for (i, attr) in attributes.enumerated() {
                if attr.range.upperBound == oldLength {
                    let updated: ChatTextInputAttribute
                    updated = attr.updateRange(attr.range.lowerBound ..< max(attr.range.upperBound - symbolLength, attr.range.lowerBound))
                    attributes[i] = updated
                }
            }
        }

        if hasExcludedAnalytics && !appliedText.isEmpty {
            attributes.append(.analyticsExcluded(0 ..< appliedText.utf16.count))
        }
        attributes = concatAttributes(attributes).sorted(by: { $0.range.lowerBound < $1.range.lowerBound })

        return ChatTextInputState(inputText: appliedText, selectionRange: 0 ..< 0, attributes: attributes)

    }


    public func messageTextEntities(_ detectLinks: ParsingType = [.Hashtags], extractDates extractDate: Bool = false) -> [MessageTextEntity] {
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
            case let .date(range, date):
                entities.append(.init(range: range, type: .FormattedDate(format: .full(timeFormat: .short, dateFormat: .short, dayOfWeek: false), date: date)))
            case .analyticsExcluded:
                break
            }
        }

        for link in detectedTextLinks(in: inputText, type: detectLinks).sorted(by: { $0.range.location < $1.range.location }) {
            if link.text.hasPrefix("#") {
                entities.append(MessageTextEntity(range: link.range.lowerBound ..< link.range.upperBound, type: .Hashtag))
            } else if detectLinks.contains(.Links) {
                entities.append(MessageTextEntity(range: link.range.lowerBound ..< link.range.upperBound, type: .Url))
            }
        }

        let dateDetectionKey = "AutomaticDateDetectionEnabled1TGGrowingTextView"
        let dateDetectionEnabled = UserDefaults.standard.bool(forKey: dateDetectionKey)
        if extractDate && dateDetectionEnabled {
            let extractedDates = extractDates(from: inputText)
            for extracted in extractedDates {
                let overlaps = entities.contains { entity in
                    switch entity.type {
                    case .Bold, .Italic, .Strikethrough, .Underline, .Spoiler, .FormattedDate:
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



extension Updated_ChatTextInputState : ValueEquatable {
    public func textInputState() -> ChatTextInputState {
        return .init(attributedText: self.inputText, selectionRange: self.selectionRange)
    }
    public func isValueEqual(to rhs: Updated_ChatTextInputState) -> Bool {
        let lhs = self
        if lhs.inputText.string != rhs.inputText.string {
            return false
        }
        if lhs.textInputState().attributes != rhs.textInputState().attributes {
            return false
        }
        return lhs.selectionRange == rhs.selectionRange
    }
}

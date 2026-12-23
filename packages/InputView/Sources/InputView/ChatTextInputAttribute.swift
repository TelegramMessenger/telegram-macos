import LoomAppKit; import FoundationUtils
import AppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ColorPalette


private let alphanumericCharacters = CharacterSet.alphanumerics


public final class TextInputTextUrlAttribute: NSObject {
    public let url: String
    
    public init(url: String) {
        self.url = url
        
        super.init()
    }
    
    override public var hash: Int { url.hashValue }

    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TextInputTextUrlAttribute else { return false }
        return url.utf8.elementsEqual(other.url.utf8)
    }
}

final class TextInputTextDateAttribute: NSObject {
    let date: Int32
    init(date: Int32) {
        self.date = date
        super.init()
    }
    override func isEqual(_ object: Any?) -> Bool {
        if let other = object as? TextInputTextDateAttribute {
            return self.date == other.date
        }
        return false
    }
}

public final class TextInputTextQuoteAttribute: NSObject {
    public let collapsed: Bool
    public let pasted: Bool
    public init(collapsed: Bool, pasted: Bool = false) {
        self.collapsed = collapsed
        self.pasted = pasted
        super.init()
    }
    
    override public func isEqual(_ object: Any?) -> Bool {
        if let other = object as? TextInputTextQuoteAttribute {
            return self === other
        } else {
            return false
        }
    }
}

public final class TextInputTextCustomEmojiAttribute: NSObject, Codable {
    private enum CodingKeys: String, CodingKey {
        case collectionId
        case fileId
        case file
        case emoji
    }
    
    public let collectionId: ItemCollectionId?
    public let fileId: Int64
    public let file: TelegramMediaFile?
    public let emoji: String
    public let color: PlatformColor?
    
    public init(collectionId: ItemCollectionId? = nil, fileId: Int64, file: TelegramMediaFile?, emoji: String, color: PlatformColor? = nil) {
        self.collectionId = collectionId
        self.fileId = fileId
        self.file = file
        self.emoji = emoji
        self.color = color
        
        super.init()
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.collectionId = try container.decodeIfPresent(ItemCollectionId.self, forKey: .collectionId)
        self.fileId = try container.decode(Int64.self, forKey: .fileId)
        self.file = try container.decodeIfPresent(TelegramMediaFile.self, forKey: .file)
        self.emoji = try container.decode(String.self, forKey: .emoji)
        self.color = nil
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(self.collectionId, forKey: .collectionId)
        try container.encode(self.fileId, forKey: .fileId)
        try container.encodeIfPresent(self.file, forKey: .file)
        try container.encodeIfPresent(self.emoji, forKey: .emoji)

    }
    
    public func hasSameRendering(as other: TextInputTextCustomEmojiAttribute) -> Bool {
        fileId == other.fileId && file == other.file && emoji == other.emoji && color == other.color
    }

    override public func isEqual(_ object: Any?) -> Bool {
        if let other = object as? TextInputTextCustomEmojiAttribute {
            return self === other
        } else {
            return false
        }
    }
    public override func isEqual(to object: Any?) -> Bool {
        if let other = object as? TextInputTextCustomEmojiAttribute {
            return self.fileId == other.fileId && self.file?.fileId == other.file?.fileId
        } else {
            return false
        }
    }
}

public protocol EmbeddedCustomEmojiAttributeValue {
    var customEmojiAttribute: TextInputTextCustomEmojiAttribute? { get }
}

extension Updated_ChatTextInputState {
    public init(storage: NSAttributedString, selectionRange: Range<Int>? = nil) {
        self.init(string: storage.string, attributes: chatTextAttributes(from: storage), selectionRange: selectionRange)
    }

    public func storageText(fontSize: CGFloat, textColor: PlatformColor, accentTextColor: PlatformColor, spoilersRevealed: Bool, reusing live: NSAttributedString? = nil) -> NSAttributedString {
        textAttributedStringForStateText(chatInputStateText(string, attributes: attributes, reusing: live), fontSize: fontSize, textColor: textColor, accentTextColor: accentTextColor, writingDirection: nil, spoilersRevealed: spoilersRevealed, availableEmojis: [])
    }
}

public struct ChatTextFontAttributes: OptionSet {
    public var rawValue: Int32 = 0
    
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    
    public static let bold = ChatTextFontAttributes(rawValue: 1 << 0)
    public static let italic = ChatTextFontAttributes(rawValue: 1 << 1)
    public static let monospace = ChatTextFontAttributes(rawValue: 1 << 2)
}

private func composerFont(_ attributes: ChatTextFontAttributes, size: CGFloat) -> LoomFont {
    switch attributes {
    case [.bold, .italic, .monospace]: return .semiboldItalicMonospace(size)
    case [.bold, .monospace]: return .semiboldMonospace(size)
    case [.italic, .monospace]: return .italicMonospace(size)
    case [.bold, .italic]: return .boldItalic(size)
    case [.bold]: return .semibold(size)
    case [.italic]: return .italic(size)
    case [.monospace]: return .code(size)
    default: return .normal(size)
    }
}

public func textAttributedStringForStateText(_ stateText: NSAttributedString, fontSize: CGFloat, textColor: PlatformColor, accentTextColor: PlatformColor, writingDirection: NSWritingDirection?, spoilersRevealed: Bool, availableEmojis _: Set<String>) -> NSAttributedString {
    let result = NSMutableAttributedString(string: stateText.string)
    let fullRange = NSRange(location: 0, length: result.length)
    
    result.addAttribute(NSAttributedString.Key.font, value: LoomFont.normal(fontSize), range: fullRange)
    result.addAttribute(NSAttributedString.Key.foregroundColor, value: textColor.nsColor, range: fullRange)
    let style = NSMutableParagraphStyle()
    if let writingDirection = writingDirection {
        style.baseWritingDirection = writingDirection
    }
    result.addAttribute(NSAttributedString.Key.paragraphStyle, value: style, range: fullRange)
    
    stateText.enumerateAttributes(in: fullRange, options: [], using: { attributes, range, _ in
        var fontAttributes: ChatTextFontAttributes = []
        var hidesText = false
        
        for (key, value) in attributes {
            if key == chatInputAnalyticsExcludedAttribute {
                result.addAttribute(key, value: true as NSNumber, range: range)
            } else if key == TextInputAttributes.textMention || key == TextInputAttributes.textUrl {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor.nsColor, range: range)
                if accentTextColor == textColor {
                    result.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
            } else if key == TextInputAttributes.bold {
                result.addAttribute(key, value: value, range: range)
                fontAttributes.insert(.bold)
            } else if key == TextInputAttributes.italic {
                result.addAttribute(key, value: value, range: range)
                fontAttributes.insert(.italic)
            } else if key == TextInputAttributes.code {
                result.addAttribute(key, value: value, range: range)
                fontAttributes.insert(.monospace)
            } else if key == TextInputAttributes.monospace {
                result.addAttribute(key, value: value, range: range)
                fontAttributes.insert(.monospace)
            } else if key == TextInputAttributes.strikethrough {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.strikethroughStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
            } else if key == TextInputAttributes.underline {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
            } else if key == TextInputAttributes.spoiler {
                result.addAttribute(key, value: (spoilersRevealed ? 0 : 1) as NSNumber, range: range)
                if spoilersRevealed {
                    result.addAttribute(NSAttributedString.Key.backgroundColor, value: textColor.withAlphaComponent(0.15).nsColor, range: range)
                } else {
                    hidesText = true
                }
            } else if key == TextInputAttributes.customEmoji {
                result.addAttribute(key, value: value, range: range)
                hidesText = true
            } else if key == TextInputAttributes.quote {
                result.addAttribute(key, value: value, range: range)
            } else if key == TextInputAttributes.formattedDate {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor.nsColor, range: range)
                if accentTextColor == textColor {
                    result.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
            }
        }

        if hidesText {
            result.addAttribute(NSAttributedString.Key.foregroundColor, value: NSColor.clear, range: range)
        }
        if !fontAttributes.isEmpty {
            result.addAttribute(.font, value: composerFont(fontAttributes, size: fontSize), range: range)
        }
    })
    
    return result
}

public final class ChatTextInputTextMentionAttribute: NSObject {
    public let peerId: PeerId
    
    public init(peerId: PeerId) {
        self.peerId = peerId
        
        super.init()
    }
    
    override public func isEqual(_ object: Any?) -> Bool {
        if let other = object as? ChatTextInputTextMentionAttribute {
            return self.peerId == other.peerId
        } else {
            return false
        }
    }
}


private func textMentionRangesEqual(_ lhs: [(NSRange, ChatTextInputTextMentionAttribute)], _ rhs: [(NSRange, ChatTextInputTextMentionAttribute)]) -> Bool {
    if lhs.count != rhs.count {
        return false
    }
    for i in 0 ..< lhs.count {
        if lhs[i].0 != rhs[i].0 || lhs[i].1.peerId != rhs[i].1.peerId {
            return false
        }
    }
    return true
}

private func refreshTextMentions(text: NSString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var textMentionRanges: [(NSRange, ChatTextInputTextMentionAttribute)] = []
    attributedText.enumerateAttribute(TextInputAttributes.textMention, in: fullRange, options: [], using: { value, range, _ in
        if let value = value as? ChatTextInputTextMentionAttribute {
            textMentionRanges.append((range, value))
        }
    })
    guard !textMentionRanges.isEmpty else { return }
    let initialTextMentionRanges = textMentionRanges
    
    for i in 0 ..< textMentionRanges.count {
        let range = textMentionRanges[i].0
        
        var validLower = range.lowerBound
        inner1: for i in range.lowerBound ..< range.upperBound {
            if let c = UnicodeScalar(text.character(at: i)) {
                if alphanumericCharacters.contains(c) || c == " " as UnicodeScalar {
                    validLower = i
                    break inner1
                }
            } else {
                break inner1
            }
        }
        var validUpper = range.upperBound
        inner2: for i in (validLower ..< range.upperBound).reversed() {
            if let c = UnicodeScalar(text.character(at: i)) {
                if alphanumericCharacters.contains(c) || c == " " as UnicodeScalar {
                    validUpper = i + 1
                    break inner2
                }
            } else {
                break inner2
            }
        }
        
        let minLower = (i == 0) ? fullRange.lowerBound : textMentionRanges[i - 1].0.upperBound
        inner3: for i in (minLower ..< validLower).reversed() {
            if let c = UnicodeScalar(text.character(at: i)) {
                if alphanumericCharacters.contains(c) {
                    validLower = i
                } else {
                    break inner3
                }
            } else {
                break inner3
            }
        }
        
        let maxUpper = (i == textMentionRanges.count - 1) ? fullRange.upperBound : textMentionRanges[i + 1].0.lowerBound
        inner3: for i in validUpper ..< maxUpper {
            if let c = UnicodeScalar(text.character(at: i)) {
                if alphanumericCharacters.contains(c) {
                    validUpper = i + 1
                } else {
                    break inner3
                }
            } else {
                break inner3
            }
        }
        
        textMentionRanges[i] = (NSRange(location: validLower, length: validUpper - validLower), textMentionRanges[i].1)
    }
    
    textMentionRanges = textMentionRanges.filter({ $0.0.length > 0 })
    
    while textMentionRanges.count > 1 {
        var hadReductions = false
        outer: for i in 0 ..< textMentionRanges.count - 1 {
            if textMentionRanges[i].1 === textMentionRanges[i + 1].1 {
                var combine = true
                inner: for j in textMentionRanges[i].0.upperBound ..< textMentionRanges[i + 1].0.lowerBound {
                    if let c = UnicodeScalar(text.character(at: j)) {
                        if alphanumericCharacters.contains(c) || c == " " as UnicodeScalar {
                        } else {
                            combine = false
                            break inner
                        }
                    } else {
                        combine = false
                        break inner
                    }
                }
                if combine {
                    hadReductions = true
                    textMentionRanges[i] = (NSRange(location: textMentionRanges[i].0.lowerBound, length: textMentionRanges[i + 1].0.upperBound - textMentionRanges[i].0.lowerBound), textMentionRanges[i].1)
                    textMentionRanges.remove(at: i + 1)
                    break outer
                }
            }
        }
        if !hadReductions {
            break
        }
    }
    
    if textMentionRanges.count > 1 {
        outer: for i in (1 ..< textMentionRanges.count).reversed() {
            for j in 0 ..< i {
                if textMentionRanges[j].1 === textMentionRanges[i].1 {
                    textMentionRanges.remove(at: i)
                    continue outer
                }
            }
        }
    }
    
    if !textMentionRangesEqual(textMentionRanges, initialTextMentionRanges) {
        attributedText.removeAttribute(TextInputAttributes.textMention, range: fullRange)
        for (range, attribute) in textMentionRanges {
            attributedText.addAttribute(TextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: attribute.peerId), range: range)
        }
    }
}

func mergeQuoteRanges(_ quoteRanges: [(NSRange, TextInputTextQuoteAttribute)]) -> [(NSRange, TextInputTextQuoteAttribute)] {
    guard !quoteRanges.isEmpty else { return [] }
    
    let sortedRanges = quoteRanges.sorted { $0.0.location < $1.0.location }
    var mergedRanges: [(NSRange, TextInputTextQuoteAttribute)] = []
    
    var currentRange = sortedRanges[0]
    
    for i in 1..<sortedRanges.count {
        let nextRange = sortedRanges[i]
        
        if currentRange.0.intersection(nextRange.0) != nil || currentRange.0.upperBound == nextRange.0.location {
            // Merge ranges
            let newLocation = min(currentRange.0.location, nextRange.0.location)
            let newLength = max(currentRange.0.upperBound, nextRange.0.upperBound) - newLocation
            currentRange.0 = NSRange(location: newLocation, length: newLength)
        } else {
            mergedRanges.append(currentRange)
            currentRange = nextRange
        }
    }
    mergedRanges.append(currentRange)
    
    return mergedRanges
}

private func refreshBlockQuotes(text: NSString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var quoteRanges: [(NSRange, TextInputTextQuoteAttribute)] = []
    attributedText.enumerateAttribute(TextInputAttributes.quote, in: fullRange, options: [], using: { value, range, _ in
        if let value = value as? TextInputTextQuoteAttribute {
            quoteRanges.append((range, value))
        } else if value != nil {
            attributedText.removeAttribute(TextInputAttributes.quote, range: range)
        }
    })
    guard !quoteRanges.isEmpty else { return }
    let original = quoteRanges
    
    var i = 0
    while i < quoteRanges.count - 1 {
        if quoteRanges[i].1 === quoteRanges[i + 1].1 {
            quoteRanges[i].0.length = quoteRanges[i + 1].0.max - quoteRanges[i].0.min
            quoteRanges.remove(at: i + 1)
        } else {
            i += 1
        }
    }
    
    for i in 0 ..< quoteRanges.count {
        var range = quoteRanges[i].0
        while range.length > 0 && text.character(at: range.lowerBound) == 0x0a {
            range.location += 1
            range.length -= 1
        }
        while range.length > 0 && text.character(at: range.upperBound - 1) == 0x0a {
            range.length -= 1
        }
        if range.length == 0 {
            quoteRanges[i].0 = range
            continue
        }
        
        var lineLower = range.lowerBound
        while lineLower > fullRange.lowerBound && text.character(at: lineLower - 1) != 0x0a {
            lineLower -= 1
        }
        var lineUpper = range.upperBound
        while lineUpper < fullRange.upperBound && text.character(at: lineUpper) != 0x0a {
            lineUpper += 1
        }
        
        quoteRanges[i] = (NSRange(location: lineLower, length: lineUpper - lineLower), quoteRanges[i].1)
    }
    
    let merged = mergeQuoteRanges(quoteRanges.filter { $0.0.length > 0 })
    guard !merged.elementsEqual(original, by: { $0.0 == $1.0 && $0.1 === $1.1 }) else { return }
    attributedText.removeAttribute(TextInputAttributes.quote, range: fullRange)
    for (range, attribute) in merged {
        attributedText.addAttribute(TextInputAttributes.quote, value: attribute, range: range)
    }
    
}

struct ComposerAttributeStyle: Equatable {
    let primary: PlatformColor
    let accent: PlatformColor
    let fontSize: CGFloat
    let family: ThemeFontFamily
    let spoilersRevealed: Bool
}

public func refreshTextInputAttributes(_ textView: any ComposerEditor, theme: InputViewTheme, spoilersRevealed: Bool, availableEmojis: Set<String>) {
    refreshTextInputAttributes(textView: textView, primaryTextColor: theme.textColor, accentTextColor: theme.accentColor, baseFontSize: theme.fontSize, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
}

func refreshTextInputAttributes(textView: any ComposerEditor, primaryTextColor: PlatformColor, accentTextColor: PlatformColor, baseFontSize: CGFloat, spoilersRevealed: Bool, availableEmojis _: Set<String>) {
    
    let normalFont = LoomFont.normal(baseFontSize)
    guard let textStorage = textView.textStorage, textStorage.length > 0 else {
        textView.font = normalFont
        var typing = textView.typingAttributes
        for key in [TextInputAttributes.quote, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.code] { typing.removeValue(forKey: key) }
        typing[.font] = normalFont; textView.typingAttributes = typing; return
    }

    let text = textStorage.string as NSString
    let fullRange = NSRange(location: 0, length: textStorage.length)

    var normalFontSubstitutions = [NSString: NSFont]()
    func matchesSubstitution(_ current: Any?, for expected: NSFont, in range: NSRange) -> Bool {
        guard let current = current as? NSFont, current.pointSize == expected.pointSize else { return false }
        let string = text.substring(with: range)
        let cacheable = expected == normalFont as NSFont && range.length <= 32
        if cacheable, let cached = normalFontSubstitutions[string as NSString] {
            return current == cached
        }
        let fragment = NSMutableAttributedString(string: string, attributes: [.font: expected])
        guard fragment.length == range.length, fragment.length > 0 else { return false }
        let full = NSRange(location: 0, length: fragment.length)
        fragment.fixFontAttribute(in: full)
        var effective = NSRange()
        guard let resolved = fragment.attribute(.font, at: 0, effectiveRange: &effective) as? NSFont, effective == full else { return false }
        if cacheable && normalFontSubstitutions.count < 32 {
            normalFontSubstitutions[string as NSString] = resolved
        }
        return current == resolved
    }

    let singleLine = NSUnderlineStyle.single.rawValue as NSNumber
    let underlineLinks = accentTextColor == primaryTextColor
    textStorage.beginEditing()
    refreshTextMentions(text: text, attributedText: textStorage, fullRange: fullRange)
    refreshBlockQuotes(text: text, attributedText: textStorage, fullRange: fullRange)

    let styleRange: NSRange
    if let input = ChatInputTextView.owner(of: textView) {
        let style = ComposerAttributeStyle(primary: primaryTextColor, accent: accentTextColor, fontSize: baseFontSize, family: ThemeFontFamily(rawValue: LoomFontFamily.current.id) ?? .system, spoilersRevealed: spoilersRevealed)
        styleRange = input.rangeForStyleRefresh(style, storage: textStorage)
    } else {
        styleRange = fullRange
    }
    textStorage.enumerateAttributes(in: styleRange, options: .longestEffectiveRangeNotRequired) { attributes, range, _ in
        func update(_ key: NSAttributedString.Key, _ old: Any?, _ value: NSObject?) {
            if let value {
                if !value.isEqual(old) {
                    textStorage.addAttribute(key, value: value, range: range)
                }
            } else if old != nil {
                textStorage.removeAttribute(key, range: range)
            }
        }

        var font: ChatTextFontAttributes = []
        var link = false
        var underline = false
        var strikethrough = false
        var emoji: Any?
        var spoiler: Any?
        var excluded: Any?
        var currentFont: Any?
        var foreground: Any?
        var background: Any?
        var currentUnderline: Any?
        var currentStrike: Any?
        for (key, value) in attributes {
            switch key {
            case .font: currentFont = value
            case .foregroundColor: foreground = value
            case .paragraphStyle: break
            case TextInputAttributes.bold: font.insert(.bold)
            case TextInputAttributes.italic: font.insert(.italic)
            case TextInputAttributes.code, TextInputAttributes.monospace: font.insert(.monospace)
            case TextInputAttributes.textMention, TextInputAttributes.textUrl, TextInputAttributes.formattedDate: link = true
            case TextInputAttributes.underline: underline = true
            case TextInputAttributes.strikethrough: strikethrough = true
            case TextInputAttributes.spoiler: spoiler = value
            case TextInputAttributes.customEmoji: emoji = value
            case chatInputAnalyticsExcludedAttribute: excluded = value
            case .backgroundColor: background = value
            case .underlineStyle: currentUnderline = value
            case .strikethroughStyle: currentStrike = value
            default: break
            }
        }

        let hasEmoji = emoji is TextInputTextCustomEmojiAttribute
        let hidden = (spoiler != nil && !spoilersRevealed) || hasEmoji
        let expectedFont = (font.isEmpty ? normalFont : composerFont(font, size: baseFontSize)) as NSFont
        if !expectedFont.isEqual(currentFont), !matchesSubstitution(currentFont, for: expectedFont, in: range) {
            textStorage.addAttribute(.font, value: expectedFont, range: range)
        }
        update(.foregroundColor, foreground, hidden ? NSColor.clear : (link ? accentTextColor : primaryTextColor).nsColor)
        update(.backgroundColor, background, spoiler != nil && spoilersRevealed ? primaryTextColor.withAlphaComponent(0.15).nsColor : nil)
        update(.underlineStyle, currentUnderline, underline || (link && underlineLinks) ? singleLine : nil)
        update(.strikethroughStyle, currentStrike, strikethrough ? singleLine : nil)
        if let spoiler {
            update(TextInputAttributes.spoiler, spoiler, (spoilersRevealed ? 0 : 1) as NSNumber)
        }
        if emoji != nil && !hasEmoji {
            textStorage.removeAttribute(TextInputAttributes.customEmoji, range: range)
        }
        if let excluded {
            update(chatInputAnalyticsExcludedAttribute, excluded, true as NSNumber)
        }
    }
    textStorage.endEditing()
    
    let selectedRange = textView.selectedRange()
    if selectedRange.length == 0 {
        var typingAttributes = textView.typingAttributes
        let at = selectedRange.location > 0 && selectedRange.location <= textStorage.length ? textStorage.attributes(at: selectedRange.location - 1, effectiveRange: nil) : [:]
        for key in [TextInputAttributes.quote, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.code] { typingAttributes[key] = at[key] }
        let active: ChatTextFontAttributes = [at[TextInputAttributes.bold] != nil ? .bold : [], at[TextInputAttributes.italic] != nil ? .italic : [], at[TextInputAttributes.code] != nil || at[TextInputAttributes.monospace] != nil ? .monospace : []]
        typingAttributes[.font] = active.isEmpty ? normalFont : composerFont(active, size: baseFontSize)
        textView.typingAttributes = typingAttributes
    }
}

private let numberedListRegex = try? NSRegularExpression(pattern: "^(\\d+)\\. ", options: [])

private func isInsideTypedCode(_ prefix: String) -> Bool {
    guard prefix.utf8.contains(0x60) else {
        return false
    }
    let text = prefix.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{fffc}", with: "\n", options: .literal)
    let index = (text as NSString).length - 1
    for closing in ["`", "\n```"] {
        let scanner = ComposerMarkdownScanner((text + closing) as NSString)
        var cursor = 0
        while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {
            if NSLocationInRange(index, match.range(at: 3)) {
                return true
            }
            if match.range(at: 7).length == 1, NSLocationInRange(index, match.range(at: 8)) {
                return true
            }
            cursor = NSMaxRange(match.range)
        }
    }
    return false
}

func isInsideCode(_ text: NSAttributedString, range: NSRange) -> Bool {
    var hasCodeAttribute = false
    text.enumerateAttributes(in: range, options: []) { attributes, _, stop in
        if attributes[TextInputAttributes.code] != nil || attributes[TextInputAttributes.monospace] != nil {
            hasCodeAttribute = true
            stop.pointee = true
        }
    }
    return hasCodeAttribute || isInsideTypedCode((text.string as NSString).substring(to: NSMaxRange(range)))
}

private func listContinuationAttributes(_ text: NSAttributedString, at index: Int) -> [NSAttributedString.Key: Any] {
    var attributes = text.attributes(at: index, effectiveRange: nil)
    for key in [TextInputAttributes.textUrl, TextInputAttributes.textMention, TextInputAttributes.customEmoji, TextInputAttributes.spoiler, TextInputAttributes.formattedDate, TextInputAttributes.monospace, TextInputAttributes.code] {
        attributes[key] = nil
    }
    return attributes
}

func continueBulletListIfNeeded(text: NSAttributedString, insertionPoint: Int, bulletEnabled: Bool = true, numberedEnabled: Bool = true) -> (NSAttributedString, Int)? {
    let string = text.string as NSString

    guard insertionPoint > 0 && insertionPoint <= string.length else {
        return nil
    }

    if let previous = Unicode.Scalar(string.character(at: insertionPoint - 1)), CharacterSet.newlines.contains(previous) {
        return nil
    }

    let lineRange = string.lineRange(for: NSMakeRange(insertionPoint - 1, 0))
    let caret = insertionPoint - lineRange.location
    guard caret >= 2 else { return nil }
    let first = string.character(at: lineRange.location)
    let numbered = numberedEnabled && (0x30 ... 0x39).contains(first)
    guard numbered || (bulletEnabled && (first == 0x2022 || first == 0x2d)) else { return nil }
    let lineContent = string.substring(with: lineRange)

    let insideCode = {
        isInsideCode(text, range: NSMakeRange(lineRange.location, 1)) || isInsideTypedCode(string.substring(to: insertionPoint) + "\n•")
    }

    func endList() -> (NSAttributedString, Int) {
        let result = NSMutableAttributedString(attributedString: text)
        let marker = lineContent.trimmingCharacters(in: .newlines)
        result.deleteCharacters(in: NSRange(location: lineRange.location, length: marker.utf16.count))
        return (result, lineRange.location)
    }

    if bulletEnabled, lineContent.hasPrefix("• "), !insideCode() {
        let trimmed = lineContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "•" {
            return endList()
        } else {
            let result = NSMutableAttributedString(attributedString: text)
            let attrs = listContinuationAttributes(result, at: max(0, insertionPoint - 1))
            result.insert(NSAttributedString(string: "\n• ", attributes: attrs), at: insertionPoint)
            return (result, insertionPoint + 3)
        }
    }

    if bulletEnabled, lineContent.hasPrefix("- "), !insideCode() {
        let trimmed = lineContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "-" {
            return endList()
        } else {
            let result = NSMutableAttributedString(attributedString: text)
            let attrs = listContinuationAttributes(result, at: max(0, insertionPoint - 1))
            result.insert(NSAttributedString(string: "\n- ", attributes: attrs), at: insertionPoint)
            return (result, insertionPoint + 3)
        }
    }

    if numbered, let regex = numberedListRegex,
       let match = regex.firstMatch(in: lineContent, options: [], range: NSMakeRange(0, caret)), !insideCode() {
        let numberRange = match.range(at: 1)
        let numberStr = (lineContent as NSString).substring(with: numberRange)
        if let currentNumber = Int(numberStr) {
            let trimmed = lineContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "\(numberStr)." {
                return endList()
            } else {
                guard currentNumber < Int.max else { return nil }
                let nextNumber = currentNumber + 1
                let nextPrefix = "\n\(nextNumber). "
                let result = NSMutableAttributedString(attributedString: text)
                let attrs = listContinuationAttributes(result, at: max(0, insertionPoint - 1))
                result.insert(NSAttributedString(string: nextPrefix, attributes: attrs), at: insertionPoint)
                return (result, insertionPoint + nextPrefix.count)
            }
        }
    }

    return nil
}


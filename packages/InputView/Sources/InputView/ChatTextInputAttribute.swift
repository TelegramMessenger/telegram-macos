import Foundation
import PlatformServices
import TelegramCore
import Postbox
import ColorPalette

private let alphanumericCharacters = CharacterSet.alphanumerics

public final class TextInputTextUrlAttribute: NSObject {
    public let url: String
    
    public init(url: String) {
        self.url = url
        
        super.init()
    }
    
    override public func isEqual(_ object: Any?) -> Bool {
        if let other = object as? TextInputTextUrlAttribute {
            return self.url == other.url
        } else {
            return false
        }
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

struct ComposerRunStyle {
    var font: ChatTextFontAttributes = []
    var link = false
    var underline = false
    var strikethrough = false
    var emoji: Any?
    var spoiler: Any?
    var excluded: Any?

    @discardableResult
    mutating func include(_ key: NSAttributedString.Key, value: Any) -> Bool {
        switch key {
        case TextInputAttributes.bold: font.insert(.bold)
        case TextInputAttributes.italic: font.insert(.italic)
        case TextInputAttributes.code, TextInputAttributes.monospace: font.insert(.monospace)
        case TextInputAttributes.textMention, TextInputAttributes.textUrl, TextInputAttributes.formattedDate: link = true
        case TextInputAttributes.underline: underline = true
        case TextInputAttributes.strikethrough: strikethrough = true
        case TextInputAttributes.spoiler: spoiler = value
        case TextInputAttributes.customEmoji: emoji = value
        case chatInputAnalyticsExcludedAttribute: excluded = value
        case TextInputAttributes.quote: break
        default: return false
        }
        return true
    }

    mutating func copyAttributes(_ attributes: [NSAttributedString.Key: Any], to result: NSMutableAttributedString, range: NSRange, spoilersRevealed: Bool) {
        for (key, value) in attributes where include(key, value: value) {
            if key == chatInputAnalyticsExcludedAttribute {
                result.addAttribute(key, value: true as NSNumber, range: range)
            } else if key == TextInputAttributes.spoiler {
                result.addAttribute(key, value: (spoilersRevealed ? 0 : 1) as NSNumber, range: range)
            } else {
                result.addAttribute(key, value: value, range: range)
            }
        }
    }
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

func refreshTextMentions(text: NSString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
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

func refreshBlockQuotes(text: NSString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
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
            quoteRanges[i].0.length = quoteRanges[i + 1].0.upperBound - quoteRanges[i].0.lowerBound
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


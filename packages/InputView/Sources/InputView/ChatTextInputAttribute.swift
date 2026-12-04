import Foundation
import LoomNative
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
    
    override public func isEqual(_ object: Any?) -> Bool {
        if let other = object as? TextInputTextUrlAttribute {
            return self.url == other.url
        } else {
            return false
        }
    }
}

public final class TextInputTextDateAttribute: NSObject {
    public let date: Int32
    public init(date: Int32) {
        self.date = date
        super.init()
    }
    override public func isEqual(_ object: Any?) -> Bool {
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
    public let color: NSColor?
    
    public init(collectionId: ItemCollectionId? = nil, fileId: Int64, file: TelegramMediaFile?, emoji: String, color: NSColor? = nil) {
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

public func stateAttributedStringForText(_ text: NSAttributedString) -> NSAttributedString {
    let sourceString = NSMutableAttributedString(attributedString: text)
  
    
    let result = NSMutableAttributedString(string: sourceString.string)
    let fullRange = NSRange(location: 0, length: result.length)
    
    sourceString.enumerateAttributes(in: fullRange, options: [], using: { attributes, range, _ in
        for (key, value) in attributes {
            if TextInputAttributes.allAttributes.contains(key) || key == NSAttributedString.Key.attachment || key == chatInputAnalyticsExcludedAttribute {
                result.addAttribute(key, value: value, range: range)
            }
        }
    })
    return result
}

public struct ChatTextFontAttributes: OptionSet {
    public var rawValue: Int32 = 0
    
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    
    public static let bold = ChatTextFontAttributes(rawValue: 1 << 0)
    public static let italic = ChatTextFontAttributes(rawValue: 1 << 1)
    public static let monospace = ChatTextFontAttributes(rawValue: 1 << 2)
    public static let blockQuote = ChatTextFontAttributes(rawValue: 1 << 3)
}

public func textAttributedStringForStateText(_ stateText: NSAttributedString, fontSize: CGFloat, textColor: NSColor, accentTextColor: NSColor, writingDirection: NSWritingDirection?, spoilersRevealed: Bool, availableEmojis: Set<String>) -> NSAttributedString {
    let result = NSMutableAttributedString(string: stateText.string)
    let fullRange = NSRange(location: 0, length: result.length)
    
    result.addAttribute(NSAttributedString.Key.font, value: NSFont.normal(fontSize), range: fullRange)
    result.addAttribute(NSAttributedString.Key.foregroundColor, value: textColor, range: fullRange)
    let style = NSMutableParagraphStyle()
    if let writingDirection = writingDirection {
        style.baseWritingDirection = writingDirection
    }
    result.addAttribute(NSAttributedString.Key.paragraphStyle, value: style, range: fullRange)
    
    stateText.enumerateAttributes(in: fullRange, options: [], using: { attributes, range, _ in
        var fontAttributes: ChatTextFontAttributes = []
        
        for (key, value) in attributes {
            if key == chatInputAnalyticsExcludedAttribute {
                result.addAttribute(key, value: true as NSNumber, range: range)
            } else if key == TextInputAttributes.textMention || key == TextInputAttributes.textUrl {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor, range: range)
                if accentTextColor.isEqual(textColor) {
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
                    result.addAttribute(NSAttributedString.Key.backgroundColor, value: textColor.withAlphaComponent(0.15), range: range)
                } else {
                    result.addAttribute(NSAttributedString.Key.foregroundColor, value: NSColor.clear, range: range)
                }
            } else if key == TextInputAttributes.customEmoji {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: NSColor.clear, range: range)
            } else if key == TextInputAttributes.quote {
                result.addAttribute(key, value: value, range: range)
            } else if key == TextInputAttributes.formattedDate {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor, range: range)
                if accentTextColor.isEqual(textColor) {
                    result.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
            }
        }
            
        if !fontAttributes.isEmpty {
            var font: NSFont?
            if fontAttributes == [.bold, .italic, .monospace] {
                font = NSFont.semiboldItalicMonospace(fontSize)
            } else if fontAttributes == [.bold, .monospace] {
                font = NSFont.semiboldMonospace(fontSize)
            } else if fontAttributes == [.italic, .monospace] {
                font = NSFont.italicMonospace(fontSize)
            } else if fontAttributes == [.bold, .italic] {
                font = NSFont.boldItalic(fontSize)
            } else if fontAttributes == [.bold] {
                font = NSFont.semibold(fontSize)
            } else if fontAttributes == [.italic] {
                font = NSFont.italic(fontSize)
            } else if fontAttributes == [.monospace] {
                font = NSFont.code(fontSize)
            } else {
                font = NSFont.normal(fontSize)
            }
            
            if let font = font {
                result.addAttribute(NSAttributedString.Key.font, value: font, range: range)
            }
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

private func refreshTextMentions(text: NSString, initialAttributedText: NSAttributedString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var textMentionRanges: [(NSRange, ChatTextInputTextMentionAttribute)] = []
    initialAttributedText.enumerateAttribute(TextInputAttributes.textMention, in: fullRange, options: [], using: { value, range, _ in
        if let value = value as? ChatTextInputTextMentionAttribute {
            textMentionRanges.append((range, value))
        }
    })
    textMentionRanges.sort(by: { $0.0.location < $1.0.location })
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

private func refreshTextUrls(text: NSString, initialAttributedText: NSAttributedString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var textUrlRanges: [(NSRange, TextInputTextUrlAttribute)] = []
    initialAttributedText.enumerateAttribute(TextInputAttributes.textUrl, in: fullRange, options: [], using: { value, range, _ in
        if let value = value as? TextInputTextUrlAttribute {
            textUrlRanges.append((range, value))
        }
    })
    textUrlRanges.sort(by: { $0.0.location < $1.0.location })
//    let initialTextUrlRanges = textUrlRanges
//    
//    for i in 0 ..< textUrlRanges.count {
//        let range = textUrlRanges[i].0
//        
//        if text.substring(with: range).trimmingCharacters(in: .whitespaces).isEmpty {
//            continue
//        }
//        
//        var validLower = range.lowerBound
//        inner1: for i in range.lowerBound ..< range.upperBound {
//            if let c = UnicodeScalar(text.character(at: i)) {
//                if textUrlCharacters.contains(c) {
//                    validLower = i
//                    break inner1
//                }
//            } else {
//                break inner1
//            }
//        }
//        var validUpper = range.upperBound
//        inner2: for i in (validLower ..< range.upperBound).reversed() {
//            if let c = UnicodeScalar(text.character(at: i)) {
//                if textUrlCharacters.contains(c) {
//                    validUpper = i + 1
//                    break inner2
//                }
//            } else {
//                break inner2
//            }
//        }
//        
//        let minLower = (i == 0) ? fullRange.lowerBound : textUrlRanges[i - 1].0.upperBound
//        inner3: for i in (minLower ..< validLower).reversed() {
//            if let c = UnicodeScalar(text.character(at: i)) {
//                if textUrlEdgeCharacters.contains(c) {
//                    validLower = i
//                } else {
//                    break inner3
//                }
//            } else {
//                break inner3
//            }
//        }
//        
//        let maxUpper = (i == textUrlRanges.count - 1) ? fullRange.upperBound : textUrlRanges[i + 1].0.lowerBound
//        inner3: for i in validUpper ..< maxUpper {
//            if let c = UnicodeScalar(text.character(at: i)) {
//                if textUrlEdgeCharacters.contains(c) {
//                    validUpper = i + 1
//                } else {
//                    break inner3
//                }
//            } else {
//                break inner3
//            }
//        }
//        
//        textUrlRanges[i] = (NSRange(location: validLower, length: validUpper - validLower), textUrlRanges[i].1)
//    }
//    
//    textUrlRanges = textUrlRanges.filter({ $0.0.length > 0 })
//    
//    while textUrlRanges.count > 1 {
//        var hadReductions = false
//        outer: for i in 0 ..< textUrlRanges.count - 1 {
//            if textUrlRanges[i].1 === textUrlRanges[i + 1].1 {
//                var combine = true
//                inner: for j in textUrlRanges[i].0.upperBound ..< textUrlRanges[i + 1].0.lowerBound {
//                    if let c = UnicodeScalar(text.character(at: j)) {
//                        if textUrlCharacters.contains(c) {
//                        } else {
//                            combine = false
//                            break inner
//                        }
//                    } else {
//                        combine = false
//                        break inner
//                    }
//                }
//                if combine {
//                    hadReductions = true
//                    textUrlRanges[i] = (NSRange(location: textUrlRanges[i].0.lowerBound, length: textUrlRanges[i + 1].0.upperBound - textUrlRanges[i].0.lowerBound), textUrlRanges[i].1)
//                    textUrlRanges.remove(at: i + 1)
//                    break outer
//                }
//            }
//        }
//        if !hadReductions {
//            break
//        }
//    }
//    
//    if textUrlRanges.count > 1 {
//        outer: for i in (1 ..< textUrlRanges.count).reversed() {
//            for j in 0 ..< i {
//                if textUrlRanges[j].1 === textUrlRanges[i].1 {
//                    textUrlRanges.remove(at: i)
//                    continue outer
//                }
//            }
//        }
//    }
//    
//    if !textUrlRangesEqual(textUrlRanges, initialTextUrlRanges) {
//        attributedText.removeAttribute(TextInputAttributes.textUrl, range: fullRange)
//        for (range, attribute) in textUrlRanges {
//            attributedText.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: attribute.url), range: range)
//        }
//    }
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

private func refreshBlockQuotes(text: NSString, initialAttributedText: NSAttributedString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var quoteRanges: [(NSRange, TextInputTextQuoteAttribute)] = []
    initialAttributedText.enumerateAttribute(TextInputAttributes.quote, in: fullRange, options: [], using: { value, range, _ in
        if let value = value as? TextInputTextQuoteAttribute {
            quoteRanges.append((range, value))
        }
    })
    quoteRanges.sort(by: { $0.0.location < $1.0.location })
    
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
    
    quoteRanges = quoteRanges.filter({ $0.0.length > 0 })
    
    attributedText.removeAttribute(TextInputAttributes.quote, range: fullRange)
        
    for (range, attribute) in mergeQuoteRanges(quoteRanges) {
        attributedText.addAttribute(TextInputAttributes.quote, value: attribute, range: range)
    }
    
}

public func refreshTextInputAttributes(_ textView: NSTextView, theme: InputViewTheme, spoilersRevealed: Bool, availableEmojis: Set<String>) {
    refreshTextInputAttributes(textView: textView, primaryTextColor: theme.textColor, accentTextColor: theme.accentColor, baseFontSize: theme.fontSize, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
}

public func refreshTextInputAttributes(textView: NSTextView, primaryTextColor: NSColor, accentTextColor: NSColor, baseFontSize: CGFloat, spoilersRevealed: Bool, availableEmojis: Set<String>) {
    
    let initialAttributedText = textView.attributedString()
    
    guard initialAttributedText.length != 0, let textStorage = textView.textStorage else {
        textView.typingAttributes.removeValue(forKey: TextInputAttributes.quote)
        return
    }
    
    textStorage.beginEditing()
    
    var writingDirection: NSWritingDirection?
    if let style = initialAttributedText.attribute(NSAttributedString.Key.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
        writingDirection = style.baseWritingDirection
    }
    
    var text: NSString = initialAttributedText.string as NSString
    var fullRange = NSRange(location: 0, length: initialAttributedText.length)
    var attributedText = NSMutableAttributedString(attributedString: stateAttributedStringForText(initialAttributedText))
    refreshTextMentions(text: text, initialAttributedText: initialAttributedText, attributedText: attributedText, fullRange: fullRange)
    
    var resultAttributedText = textAttributedStringForStateText(attributedText, fontSize: baseFontSize, textColor: primaryTextColor, accentTextColor: accentTextColor, writingDirection: writingDirection, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
    
    text = resultAttributedText.string as NSString
    fullRange = NSRange(location: 0, length: text.length)
    attributedText = NSMutableAttributedString(attributedString: stateAttributedStringForText(resultAttributedText))
    refreshTextUrls(text: text, initialAttributedText: resultAttributedText, attributedText: attributedText, fullRange: fullRange)
    
    resultAttributedText = textAttributedStringForStateText(attributedText, fontSize: baseFontSize, textColor: primaryTextColor, accentTextColor: accentTextColor, writingDirection: writingDirection, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
    
    text = resultAttributedText.string as NSString
    fullRange = NSRange(location: 0, length: text.length)
    attributedText = NSMutableAttributedString(attributedString: stateAttributedStringForText(resultAttributedText))
    refreshBlockQuotes(text: text, initialAttributedText: resultAttributedText, attributedText: attributedText, fullRange: fullRange)
    
    resultAttributedText = textAttributedStringForStateText(attributedText, fontSize: baseFontSize, textColor: primaryTextColor, accentTextColor: accentTextColor, writingDirection: writingDirection, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
    
    if !resultAttributedText.isEqual(to: initialAttributedText) {
        fullRange = NSRange(location: 0, length: textStorage.length)
        
        textStorage.removeAttribute(NSAttributedString.Key.font, range: fullRange)
        textStorage.removeAttribute(NSAttributedString.Key.foregroundColor, range: fullRange)
        textStorage.removeAttribute(NSAttributedString.Key.backgroundColor, range: fullRange)
        textStorage.removeAttribute(NSAttributedString.Key.underlineStyle, range: fullRange)
        textStorage.removeAttribute(NSAttributedString.Key.strikethroughStyle, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.textMention, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.textUrl, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.spoiler, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.customEmoji, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.quote, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.code, range: fullRange)
        textStorage.removeAttribute(TextInputAttributes.formattedDate, range: fullRange)
        textStorage.removeAttribute(chatInputAnalyticsExcludedAttribute, range: fullRange)
        
        textStorage.addAttribute(NSAttributedString.Key.font, value: NSFont.normal(baseFontSize), range: fullRange)
        textStorage.addAttribute(NSAttributedString.Key.foregroundColor, value: primaryTextColor, range: fullRange)
        
        attributedText.enumerateAttributes(in: fullRange, options: [], using: { attributes, range, _ in
            var fontAttributes: ChatTextFontAttributes = []
            
            for (key, value) in attributes {
                if key == chatInputAnalyticsExcludedAttribute {
                    textStorage.addAttribute(key, value: true as NSNumber, range: range)
                } else if key == TextInputAttributes.textMention || key == TextInputAttributes.textUrl {
                    textStorage.addAttribute(key, value: value, range: range)
                    textStorage.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor, range: range)
                    
                    if accentTextColor.isEqual(primaryTextColor) {
                        textStorage.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                    }
                } else if key == TextInputAttributes.bold {
                    textStorage.addAttribute(key, value: value, range: range)
                    fontAttributes.insert(.bold)
                } else if key == TextInputAttributes.italic {
                    textStorage.addAttribute(key, value: value, range: range)
                    fontAttributes.insert(.italic)
                } else if key == TextInputAttributes.code {
                    textStorage.addAttribute(key, value: value, range: range)
                    fontAttributes.insert(.monospace)
                } else if key == TextInputAttributes.monospace {
                    textStorage.addAttribute(key, value: value, range: range)
                    fontAttributes.insert(.monospace)
                } else if key == TextInputAttributes.strikethrough {
                    textStorage.addAttribute(key, value: value, range: range)
                    textStorage.addAttribute(NSAttributedString.Key.strikethroughStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                } else if key == TextInputAttributes.underline {
                    textStorage.addAttribute(key, value: value, range: range)
                    textStorage.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                } else if key == TextInputAttributes.spoiler {
                    textStorage.addAttribute(key, value: (spoilersRevealed ? 0 : 1) as NSNumber, range: range)
                    if spoilersRevealed {
                        textStorage.addAttribute(NSAttributedString.Key.backgroundColor, value: primaryTextColor.withAlphaComponent(0.15), range: range)
                    } else {
                        textStorage.addAttribute(NSAttributedString.Key.foregroundColor, value: NSColor.clear, range: range)
                    }
                } else if key == TextInputAttributes.customEmoji, let value = value as? TextInputTextCustomEmojiAttribute {
                    textStorage.addAttribute(key, value: value, range: range)
                    textStorage.addAttribute(NSAttributedString.Key.foregroundColor, value: NSColor.clear, range: range)
                } else if key == TextInputAttributes.quote {
                    textStorage.addAttribute(key, value: value, range: range)
                } else if key == TextInputAttributes.formattedDate {
                    textStorage.addAttribute(key, value: value, range: range)
                    textStorage.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor, range: range)
                    if accentTextColor.isEqual(primaryTextColor) {
                        textStorage.addAttribute(NSAttributedString.Key.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                    }
                }
            }

            if !fontAttributes.isEmpty {
                var font: NSFont?
                let baseFontSize = baseFontSize
                if fontAttributes == [.bold, .italic, .monospace] {
                    font = NSFont.semiboldItalicMonospace(baseFontSize)
                } else if fontAttributes == [.bold, .italic] {
                    font = NSFont.boldItalic(baseFontSize)
                } else if fontAttributes == [.bold, .monospace] {
                    font = NSFont.semiboldMonospace(baseFontSize)
                } else if fontAttributes == [.italic, .monospace] {
                    font = NSFont.italicMonospace(baseFontSize)
                } else if fontAttributes == [.bold] {
                    font = NSFont.semibold(baseFontSize)
                } else if fontAttributes == [.italic] {
                    font = NSFont.italic(baseFontSize)
                } else if fontAttributes == [.monospace] {
                    font = NSFont.code(baseFontSize)
                } else {
                    font = NSFont.normal(baseFontSize)
                }
                
                if let font = font {
                    textStorage.addAttribute(NSAttributedString.Key.font, value: font, range: range)
                }
            }
        })
    }
    
    textStorage.endEditing()
    
    let selectedRange = textView.selectedRange()
    if selectedRange.length == 0 {
        var typingAttributes = textView.typingAttributes
        if selectedRange.location > 0 && selectedRange.location <= textStorage.length, let quote = textStorage.attribute(TextInputAttributes.quote, at: selectedRange.location - 1, effectiveRange: nil) {
            typingAttributes[TextInputAttributes.quote] = quote
        } else {
            typingAttributes.removeValue(forKey: TextInputAttributes.quote)
        }
        textView.typingAttributes = typingAttributes
    }
}

private let markdownRegexFormat = "(^|\\s|\\n)(````?)([\\s\\S]+?)(````?)([\\s\\n\\.,:?!;]|$)|(^|\\s)(`|\\*\\*|__|~~|\\|\\|)([^\\n]+?)\\7([\\s\\.,:?!;]|$)"
private let markdownRegex = try? NSRegularExpression(pattern: markdownRegexFormat, options: [.caseInsensitive, .anchorsMatchLines])

private let numberedListRegex = try? NSRegularExpression(pattern: "^(\\d+)\\. ", options: [])

private func isInsideTypedCode(_ prefix: String) -> Bool {
    guard let regex = markdownRegex else {
        return false
    }
    let text = prefix.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{fffc}", with: "\n", options: .literal)
    let index = (text as NSString).length - 1
    for closing in ["`", "\n```"] {
        var raw = (text + closing) as NSString
        var offset = 0
        while let match = regex.firstMatch(in: raw as String, range: NSMakeRange(0, raw.length)) {
            var code = match.range(at: 3)
            if code.location == NSNotFound, match.range(at: 8).location != NSNotFound, raw.substring(with: match.range(at: 7)) == "`" {
                code = match.range(at: 8)
            }
            if code.location != NSNotFound, offset + code.location <= index, index < offset + NSMaxRange(code) {
                return true
            }
            offset += NSMaxRange(match.range)
            raw = raw.substring(from: NSMaxRange(match.range)) as NSString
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

public func continueBulletListIfNeeded(text: NSAttributedString, insertionPoint: Int, bulletEnabled: Bool = true, numberedEnabled: Bool = true) -> (NSAttributedString, Int)? {
    let string = text.string as NSString

    guard insertionPoint > 0 && insertionPoint <= string.length else {
        return nil
    }

    if string.character(at: insertionPoint - 1) == 0x0A {
        return nil
    }

    let lineRange = string.lineRange(for: NSMakeRange(insertionPoint - 1, 0))
    let lineContent = string.substring(with: lineRange)

    let insideCode = {
        isInsideCode(text, range: NSMakeRange(lineRange.location, 1)) || isInsideTypedCode(string.substring(to: insertionPoint) + "\n•")
    }

    if bulletEnabled, lineContent.hasPrefix("• "), !insideCode() {
        let trimmed = lineContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "•" {
            let result = NSMutableAttributedString(attributedString: text)
            let removeRange = NSMakeRange(lineRange.location, lineRange.length)
            result.replaceCharacters(in: removeRange, with: "")
            return (result, lineRange.location)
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
            let result = NSMutableAttributedString(attributedString: text)
            let removeRange = NSMakeRange(lineRange.location, lineRange.length)
            result.replaceCharacters(in: removeRange, with: "")
            return (result, lineRange.location)
        } else {
            let result = NSMutableAttributedString(attributedString: text)
            let attrs = listContinuationAttributes(result, at: max(0, insertionPoint - 1))
            result.insert(NSAttributedString(string: "\n- ", attributes: attrs), at: insertionPoint)
            return (result, insertionPoint + 3)
        }
    }

    if numberedEnabled, let regex = numberedListRegex,
       let match = regex.firstMatch(in: lineContent, options: [], range: NSMakeRange(0, lineContent.count)), !insideCode() {
        let numberRange = match.range(at: 1)
        let numberStr = (lineContent as NSString).substring(with: numberRange)
        if let currentNumber = Int(numberStr) {
            _ = "\(currentNumber). "
            let trimmed = lineContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "\(currentNumber)." {
                let result = NSMutableAttributedString(attributedString: text)
                let removeRange = NSMakeRange(lineRange.location, lineRange.length)
                result.replaceCharacters(in: removeRange, with: "")
                return (result, lineRange.location)
            } else {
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


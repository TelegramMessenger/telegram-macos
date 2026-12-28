import FoundationUtils; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import ColorPalette


extension Updated_ChatTextInputState {
    public init(storage: NSAttributedString, selectionRange: Range<Int>? = nil) {
        self.init(string: storage.string, attributes: chatTextAttributes(from: storage), selectionRange: selectionRange)
    }

    public func storageText(fontSize: CGFloat, textColor: PlatformColor, accentTextColor: PlatformColor, spoilersRevealed: Bool, reusing live: NSAttributedString? = nil) -> NSAttributedString {
        textAttributedStringForStateText(chatInputStateText(string, attributes: attributes, reusing: live), fontSize: fontSize, textColor: textColor, accentTextColor: accentTextColor, spoilersRevealed: spoilersRevealed)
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

public func textAttributedStringForStateText(_ stateText: NSAttributedString, fontSize: CGFloat, textColor: PlatformColor, accentTextColor: PlatformColor, spoilersRevealed: Bool) -> NSAttributedString {
    let result = NSMutableAttributedString(string: stateText.string)
    let fullRange = NSRange(location: 0, length: result.length)
    
    result.addAttribute(NSAttributedString.Key.font, value: LoomFont.normal(fontSize), range: fullRange)
    result.addAttribute(NSAttributedString.Key.foregroundColor, value: textColor.ink, range: fullRange)
    result.addAttribute(NSAttributedString.Key.paragraphStyle, value: PlatformParagraph().attribute, range: fullRange)
    
    stateText.enumerateAttributes(in: fullRange, options: [], using: { attributes, range, _ in
        var fontAttributes: ChatTextFontAttributes = []
        var hidesText = false
        
        for (key, value) in attributes {
            if key == chatInputAnalyticsExcludedAttribute {
                result.addAttribute(key, value: true as NSNumber, range: range)
            } else if key == TextInputAttributes.textMention || key == TextInputAttributes.textUrl {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor.ink, range: range)
                if accentTextColor == textColor {
                    result.addAttribute(NSAttributedString.Key.underlineStyle, value: PlatformText.singleLine, range: range)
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
                result.addAttribute(NSAttributedString.Key.strikethroughStyle, value: PlatformText.singleLine, range: range)
            } else if key == TextInputAttributes.underline {
                result.addAttribute(key, value: value, range: range)
                result.addAttribute(NSAttributedString.Key.underlineStyle, value: PlatformText.singleLine, range: range)
            } else if key == TextInputAttributes.spoiler {
                result.addAttribute(key, value: (spoilersRevealed ? 0 : 1) as NSNumber, range: range)
                if spoilersRevealed {
                    result.addAttribute(NSAttributedString.Key.backgroundColor, value: textColor.withAlphaComponent(0.15).ink, range: range)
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
                result.addAttribute(NSAttributedString.Key.foregroundColor, value: accentTextColor.ink, range: range)
                if accentTextColor == textColor {
                    result.addAttribute(NSAttributedString.Key.underlineStyle, value: PlatformText.singleLine, range: range)
                }
            }
        }

        if hidesText {
            result.addAttribute(NSAttributedString.Key.foregroundColor, value: PlatformColor.clear.ink, range: range)
        }
        if !fontAttributes.isEmpty {
            result.addAttribute(.font, value: composerFont(fontAttributes, size: fontSize), range: range)
        }
    })
    
    return result
}

private func refreshQuotesAndMentions(text: NSString, attributedText: NSMutableAttributedString, fullRange: NSRange) {
    var quoteObjects: [TextInputTextQuoteAttribute] = [], quoteIds: [ObjectIdentifier: Int] = [:], initialQuotes: [(NSRange, Int)] = []
    attributedText.enumerateAttribute(TextInputAttributes.quote, in: fullRange, options: []) { value, range, _ in
        if let value = originalValue(value) as? TextInputTextQuoteAttribute {
            let key = ObjectIdentifier(value)
            let id = quoteIds[key] ?? { let i = quoteObjects.count; quoteObjects.append(value); quoteIds[key] = i; return i }()
            initialQuotes.append((range, id))
        } else if value != nil {
            attributedText.removeAttribute(TextInputAttributes.quote, range: range)
        }
    }
    var mentionObjects: [ChatTextInputTextMentionAttribute] = [], mentionIds: [ObjectIdentifier: Int] = [:], peers: [Int64] = [], initialMentions: [(NSRange, Int)] = []
    attributedText.enumerateAttribute(TextInputAttributes.textMention, in: fullRange, options: []) { value, range, _ in
        guard let value = originalValue(value) as? ChatTextInputTextMentionAttribute else { return }
        let key = ObjectIdentifier(value)
        let id = mentionIds[key] ?? { let i = mentionObjects.count; mentionObjects.append(value); peers.append(value.peerId.toInt64()); mentionIds[key] = i; return i }()
        initialMentions.append((range, id))
    }
    guard !initialQuotes.isEmpty || !initialMentions.isEmpty,
          let refreshed = draftRefreshQuotesAndMentions(text: text, quotes: initialQuotes, mentions: initialMentions, peers: peers) else { return }
    if !refreshed.mentions.elementsEqual(initialMentions, by: { $0.0 == $1.0 && peers[$0.1] == peers[$1.1] }) {
        attributedText.removeAttribute(TextInputAttributes.textMention, range: fullRange)
        for (range, id) in refreshed.mentions {
            attributedText.addAttribute(TextInputAttributes.textMention, value: comparableValue(ChatTextInputTextMentionAttribute(peerId: mentionObjects[id].peerId)), range: range)
        }
    }
    if !refreshed.quotes.elementsEqual(initialQuotes, by: { $0.0 == $1.0 && $0.1 == $1.1 }) {
        attributedText.removeAttribute(TextInputAttributes.quote, range: fullRange)
        for (range, id) in refreshed.quotes {
            attributedText.addAttribute(TextInputAttributes.quote, value: comparableValue(quoteObjects[id]), range: range)
        }
    }
}

struct ComposerAttributeStyle: Equatable {
    let primary: PlatformColor
    let accent: PlatformColor
    let fontSize: CGFloat
    let family: ThemeFontFamily
    let spoilersRevealed: Bool
}

public func refreshTextInputAttributes(_ textView: PlatformTextEditor, theme: InputViewTheme, spoilersRevealed: Bool) {
    refreshTextInputAttributes(textView: textView, primaryTextColor: theme.textColor, accentTextColor: theme.accentColor, baseFontSize: theme.fontSize, spoilersRevealed: spoilersRevealed)
}

func refreshTextInputAttributes(textView: PlatformTextEditor, primaryTextColor: PlatformColor, accentTextColor: PlatformColor, baseFontSize: CGFloat, spoilersRevealed: Bool) {
    
    let normalFont = LoomFont.normal(baseFontSize)
    let textStorage = textView.textStorage
    guard textStorage.length > 0 else {
        textView.font = normalFont
        var typing = textView.typingAttributes
        for key in [TextInputAttributes.quote, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.code, TextInputAttributes.underline, TextInputAttributes.strikethrough, TextInputAttributes.spoiler, .underlineStyle, .strikethroughStyle] { typing.removeValue(forKey: key) }
        typing[.font] = normalFont; textView.typingAttributes = typing; return
    }

    let text = textStorage.string as NSString
    let fullRange = NSRange(location: 0, length: textStorage.length)

    var normalFontSubstitutions = [NSString: LoomFont]()
    func matchesSubstitution(_ current: Any?, for expected: LoomFont, in range: NSRange) -> Bool {
        guard let current = LoomFont.attribute(current), current.pointSize == expected.pointSize else { return false }
        #if canImport(AppKit) && !LOOM_PORTABLE
        let string = text.substring(with: range)
        let cacheable = expected == normalFont && range.length <= 32
        if cacheable, let cached = normalFontSubstitutions[string as NSString] {
            return current == cached
        }
        let fragment = NSMutableAttributedString(string: string, attributes: [.font: expected])
        guard fragment.length == range.length, fragment.length > 0 else { return false }
        let full = NSRange(location: 0, length: fragment.length)
        fragment.fixFontAttribute(in: full)
        var effective = NSRange()
        guard let resolved = LoomFont.attribute(fragment.attribute(.font, at: 0, effectiveRange: &effective)), effective == full else { return false }
        if cacheable && normalFontSubstitutions.count < 32 {
            normalFontSubstitutions[string as NSString] = resolved
        }
        return current == resolved
        #else
        return current == expected
        #endif
    }

    let singleLine = PlatformText.singleLine
    let underlineLinks = accentTextColor == primaryTextColor
    textStorage.beginEditing()
    refreshQuotesAndMentions(text: text, attributedText: textStorage, fullRange: fullRange)

    let styleRange: NSRange
    if let input = ChatInputTextView.owner(of: textView) {
        let style = ComposerAttributeStyle(primary: primaryTextColor, accent: accentTextColor, fontSize: baseFontSize, family: ThemeFontFamily(rawValue: LoomFontFamily.current.id) ?? .system, spoilersRevealed: spoilersRevealed)
        styleRange = input.rangeForStyleRefresh(style, storage: textStorage)
    } else {
        styleRange = fullRange
    }
    textStorage.enumerateAttributes(in: styleRange, options: .longestEffectiveRangeNotRequired) { attributes, range, _ in
        func update(_ key: NSAttributedString.Key, _ old: Any?, _ value: AnyObject?) {
            if let value {
                #if canImport(AppKit) && !LOOM_PORTABLE
                let same = value.isEqual(old)
                #else
                let same = (value as? AnyHashable) == (old as? AnyHashable)
                #endif
                if !same {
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

        let hasEmoji = originalValue(emoji) is TextInputTextCustomEmojiAttribute
        let hidden = (spoiler != nil && !spoilersRevealed) || hasEmoji
        let expectedFont = font.isEmpty ? normalFont : composerFont(font, size: baseFontSize)
        if LoomFont.attribute(currentFont) != expectedFont, !matchesSubstitution(currentFont, for: expectedFont, in: range) {
            textStorage.addAttribute(.font, value: expectedFont, range: range)
        }
        update(.foregroundColor, foreground, hidden ? PlatformColor.clear.ink : (link ? accentTextColor : primaryTextColor).ink)
        update(.backgroundColor, background, spoiler != nil && spoilersRevealed ? primaryTextColor.withAlphaComponent(0.15).ink : nil)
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

private func hasCodeAttribute(_ text: NSAttributedString, in range: NSRange) -> Bool {
    var found = false
    text.enumerateAttributes(in: range, options: []) { attributes, _, stop in
        if attributes[TextInputAttributes.code] != nil || attributes[TextInputAttributes.monospace] != nil {
            found = true
            stop.pointee = true
        }
    }
    return found
}

func isInsideCode(_ text: NSAttributedString, range: NSRange) -> Bool {
    hasCodeAttribute(text, in: range) || draftTypingInCode(text.string as NSString, length: NSMaxRange(range))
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
        hasCodeAttribute(text, in: NSMakeRange(lineRange.location, 1))
            || draftTypingInCode(string, length: insertionPoint, listStart: lineRange.location)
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

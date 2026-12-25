#if canImport(AppKit)
import AppKit
#endif
import Foundation
import ChatCompactRows
import LoomUI
@testable import ChatDrawnRows
@testable import ChatUI
@testable import ChatModeTypes
@testable import InlineStickerLayer
@testable import InlineText
import InputView
import InputTextView
import LoomCore
import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import TelegramTheme

extension PlatformColor {
    var textValue: Any {
        #if canImport(AppKit)
        return nsColor
        #else
        return cgColor
        #endif
    }
}

extension NSMutableAttributedString {
    func add(link: Any, for range: NSRange, color: PlatformColor = theme.colors.link) {
        addAttribute(.link, value: link, range: range)
        addAttribute(.foregroundColor, value: color.textValue, range: range)
    }
}

extension NSAttributedString {
    var range: NSRange { NSMakeRange(0, length) }

    func isDrawn(in color: PlatformColor, font: LoomFont? = nil) -> Bool {
        var colored = NSRange(), typeset = NSRange()
        let ink = attribute(.foregroundColor, at: 0, longestEffectiveRange: &colored, in: range)
        let face = attribute(.font, at: 0, longestEffectiveRange: &typeset, in: range)
        #if canImport(AppKit)
        let matches = (ink as? NSColor)?.cgColor == color.cgColor && (font == nil || (face as? NSFont) == font.map { $0 as NSFont })
        #else
        let matches = (ink as? LoomColor) == color.cgColor && (font == nil || (face as? LoomFont) == font)
        #endif
        return matches && colored == range && (font == nil || typeset == range)
    }

    func ink(at location: Int) -> LoomColor? {
        let value = attribute(.foregroundColor, at: location, effectiveRange: nil)
        #if canImport(AppKit)
        return (value as? NSColor)?.cgColor
        #else
        return value as? LoomColor
        #endif
    }

    static func initialize(string:String?, color:PlatformColor? = nil, font:LoomFont? = .normal(.text)) -> NSAttributedString {
        guard let string, !string.isEmpty else {
            return NSAttributedString(string: "")
        }
        if color == nil, font == nil {
            return NSAttributedString(string: string)
        }
        let attr = NSMutableAttributedString(string: string)
        let range = NSRange(location: 0, length: attr.length)
        if let color {
            attr.addAttribute(.foregroundColor, value: color.textValue, range: range)
        }
        if let font {
            attr.addAttribute(.font, value: font, range: range)
        }
        return attr.copy() as! NSAttributedString
    }
}

extension ChatLoomFoldedText {
    init(string: NSAttributedString, revealed: Set<Int>, interactions: TextViewInteractions, strokeLinks: Bool,
         spoilerColor: PlatformColor?, mayItems: Bool, selectText: PlatformColor, width: CGFloat,
         identifiesBlocks: Bool = true, thinking: Bool = false) {
        let ranges = string.quoteSplitRanges
        let paragraphs = ranges.enumerated().map { index, range in
            Paragraph(reference: string.attributedSubstring(from: range), index: index, width: width, revealed: revealed.contains(index))
        }
        self.init(paragraphs: paragraphs, ranges: ranges, interactions: interactions, strokeLinks: strokeLinks, spoilerColor: spoilerColor,
                  mayItems: mayItems, selectText: selectText, identifiesBlocks: identifiesBlocks, thinking: thinking)
    }
}

extension ChatLoomFoldedText.Paragraph {
    init(reference string: NSAttributedString, index: Int, width: CGFloat, revealed: Bool) {
        var lastQuote: TextViewBlockQuoteData?
        var measurementWidth = width
        string.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: string.length)) { value, _, _ in
            if let quote = value as? TextViewBlockQuoteData {
                lastQuote = quote
                measurementWidth = max(measurementWidth, quote.space * 2 + 21)
            }
        }
        let layout = TelegramTextLayout(string, width: measurementWidth, value: ChatAttributedTextValue(string))
        self.init(layout, marks: .init(reference: string), index: index, lastQuote: lastQuote.map { ($0.collapsable, $0.space * 2 + 20) }, revealed: revealed)
    }
}

extension ChatLoomDrawnHostText.BlockMarks {
    init(reference string: NSAttributedString) {
        let whole = NSRange(location: 0, length: string.length)
        var hasSpoiler = false
        string.enumerateAttribute(TextInputAttributes.spoiler, in: whole) { value, _, _ in
            if value != nil { hasSpoiler = true }
        }
        var emojis: [InlineStickerItem] = []
        string.enumerateAttribute(TextInputAttributes.customEmoji, in: whole) { value, range, _ in
            guard let emoji = value as? TextInputTextCustomEmojiAttribute else { return }
            string.enumerateAttribute(TextInputAttributes.embedded, in: range) { sticker, _, _ in
                if let sticker = sticker as? InlineStickerItem, case let .attribute(source) = sticker.source, source.fileId == emoji.fileId {
                    emojis.append(sticker)
                } else {
                    emojis.append(InlineStickerItem(source: .attribute(.init(fileId: emoji.fileId, file: nil, emoji: emoji.emoji))))
                }
            }
        }
        var quotes: [(range: NSRange, isCode: Bool)] = []
        string.enumerateAttribute(TextInputAttributes.quote, in: whole) { value, range, _ in
            if let quote = value as? TextViewBlockQuoteData { quotes.append((range, quote.isCode)) }
        }
        self.init(hasSpoiler: hasSpoiler, emojis: emojis, quotes: quotes)
    }
}

extension ChatCompactCaption.Text {
    var attributed: NSAttributedString { spans.selectionText ?? NSAttributedString(string: "") }
}

extension ChatCompactTextItem {
    var text: NSAttributedString { textSpans.selectionText ?? NSAttributedString(string: "") }
}

extension ChatCompactRowHelpers {
    static func plain(_ text: NSAttributedString) -> Bool {
        var plain = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if !attributes.keys.allSatisfy({ ChatLoomTextBubble.AttributeKeys.base.contains($0.rawValue) }) {
                plain = false
                stop.pointee = true
            }
        }
        return plain
    }
}

extension SelectableChatText {
    var attributedString: NSAttributedString {
        if let label = self as? TelegramTextLayout { return label.string }
        if let spans = value as? ChatTextSpans { return spans.selectionText ?? NSAttributedString(string: spans.string) }
        if let attributed = value as? ChatAttributedTextValue { return attributed.attributed }
        return NSAttributedString(string: value.string)
    }
}

extension TelegramTextLayout {
    var string: NSAttributedString {
        if let spans = value as? ChatTextSpans, let quoted = spans.quotedParagraph() { return spans.selection(quoted.label.bridged, quotes: quoted) }
        if let spans = value as? ChatTextSpans { return spans.selection(label.bridged) }
        if let attributed = value as? ChatAttributedTextValue { return attributed.attributed }
        return label.bridged
    }

    convenience init(_ string: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude, lineLimit: Int = 0, alignment: LoomTextAlignment = .leading,
                     cutouts: Cutouts = .init(), lineSpacing: CGFloat? = nil,
                     truncationColor: PlatformColor? = nil, isBigEmoji: Bool = false, centersOnlyFirstLine: Bool = false, value: ChatTextValue? = nil) {
        let label = LoomCoreTextBackend.Label(input: string)
        let marks = ReferenceMarks(string)
        let blocks: [TextSystem.AttributedParagraphBlock] = marks.quotes.map { range, quote in
            let header = quote.header.map { CGSize(width: $0.size.width, height: TelegramTextLayout.quoteHeaderHeight) } ?? .zero
            return .init(range: range, padding: quote.space, trailingInset: 20, headerSize: header, id: quote.id)
        }
        let paragraph = TextSystem.AttributedParagraph(label, blocks: blocks, embeddedRanges: marks.embedded.map(\.range),
                                                       underlineRanges: marks.underline, undecoratedRanges: marks.undecorated)
        self.init(label, paragraph: paragraph, embedded: marks.embedded.map(\.value), width: width, lineLimit: lineLimit, alignment: alignment,
                  cutouts: cutouts, lineSpacing: lineSpacing, truncationColor: truncationColor,
                  isBigEmoji: isBigEmoji, centersOnlyFirstLine: centersOnlyFirstLine, value: value ?? ChatAttributedTextValue(string)) { block in
            let data = marks.quotes[block.index].data
            return Quote(frame: block.frame, range: block.firstLine, colors: data.colors, isCode: data.isCode, header: data.header)
        }
    }
}

extension ChatTextSpans {
    var selectionText: NSAttributedString? {
        guard hasBlocks else { return layout(width: .greatestFiniteMagnitude).flatMap(selection) }
        return quotedParagraph().map { selection($0.label.bridged, quotes: $0) }
    }

    func selection(_ layout: LoomCoreTextLayout) -> NSAttributedString? {
        layout.selectionText.map { selection($0) }
    }

    func selection(_ text: NSAttributedString, quotes: LoomCoreTextBackend.QuotedParagraph? = nil) -> NSAttributedString {
        guard !marks.isEmpty || !links.isEmpty || !emojis.isEmpty else { return text }
        let marked = NSMutableAttributedString(attributedString: text)
        func add(_ key: NSAttributedString.Key, _ range: NSRange, _ value: Any = true as NSNumber) { if NSMaxRange(range) <= marked.length { marked.addAttribute(key, value: value, range: range) } }
        links.forEach { add(.link, $0.range, $0.value) }
        for (range, mark) in marks {
            switch mark {
            case let .textUrl(url): add(TextInputAttributes.textUrl, range, TextInputTextUrlAttribute(url: url))
            case let .textMention(peerId): add(TextInputAttributes.textMention, range, ChatTextInputTextMentionAttribute(peerId: peerId))
            case .monospace, .pre: add(TextInputAttributes.monospace, range)
            case .bold: add(TextInputAttributes.bold, range)
            case .italic: add(TextInputAttributes.italic, range)
            case .strikethrough: add(.strikethroughStyle, range, true); add(TextInputAttributes.strikethrough, range)
            case .underline: add(TextInputAttributes.underline, range)
            case .spoiler: add(TextInputAttributes.spoiler, range)
            case .quote: break
            case let .formattedDate(data): add(TextInputAttributes.formattedDate, range, data)
            }
        }
        for block in blockQuoteData(quotes) { add(TextInputAttributes.quote, block.range, block.data); block.language.map { add(TextInputAttributes.code, block.range, $0) } }
        for emoji in emojis {
            add(TextInputAttributes.customEmoji, emoji.range, TextInputTextCustomEmojiAttribute(fileId: emoji.fileId, file: nil, emoji: emoji.text))
            add(TextInputAttributes.embedded, emoji.range, emoji.sticker)
            emoji.spoken.map { add(SpokenText.spokenTextAttribute, emoji.range, $0) }
        }
        return marked
    }

    func blockQuoteData(_ quotes: LoomCoreTextBackend.QuotedParagraph?) -> [(range: NSRange, data: TextViewBlockQuoteData, language: String?)] {
        guard let blockStyle else { return [] }
        return blocks.enumerated().map { index, block in
            switch block.mark {
            case let .pre(language):
                let header = quotes?.quotes.first { $0.range == block.range }?.header
                    ?? LoomCoreTextBackend.LabelLayout(LoomCoreTextBackend.Label(blockStyle.header(language), font: Blocks.headerFont, color: blockStyle.code.cgColor))
                return (block.range, TextViewBlockQuoteData(id: index, colors: .init(main: blockStyle.codeColors.main.cgColor, secondary: blockStyle.codeColors.secondary?.cgColor, tertiary: blockStyle.codeColors.tertiary?.cgColor), isCode: true, space: 4, header: header), language ?? "")
            case let .quote(collapsable): return (block.range, TextViewBlockQuoteData(id: index, colors: .init(main: blockStyle.quote.main.cgColor, secondary: blockStyle.quote.secondary?.cgColor, tertiary: blockStyle.quote.tertiary?.cgColor), space: 4, collapsable: collapsable), nil)
            default: return (block.range, TextViewBlockQuoteData(id: index, colors: .init(main: blockStyle.quote.main.cgColor, secondary: blockStyle.quote.secondary?.cgColor, tertiary: blockStyle.quote.tertiary?.cgColor)), nil)
            }
        }
    }
}

private struct ReferenceMarks {
    var quotes: [(range: NSRange, data: TextViewBlockQuoteData)] = []
    var embedded: [(range: NSRange, value: Any)] = []
    var underline: [NSRange] = []
    var undecorated: [NSRange] = []

    init(_ string: NSAttributedString) {
        let all = NSRange(location: 0, length: string.length)
        string.enumerateAttribute(TextInputAttributes.quote, in: all) { value, range, _ in (value as? TextViewBlockQuoteData).map { quotes.append((range, $0)) } }
        string.enumerateAttribute(TextInputAttributes.embedded, in: all) { value, range, _ in value.map { embedded.append((range, $0)) } }
        string.enumerateAttribute(TextInputAttributes.underline, in: all) { value, range, _ in if value != nil { underline.append(range) } }
        string.enumerateAttribute(TextInputAttributes.customEmoji, in: all) { value, range, _ in if value != nil { undecorated.append(range) } }
    }
}

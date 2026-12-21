import LoomCore
import Cocoa
import InlineStickerLayer
import InputTextView
import LoomUI
import Postbox
import LoomAppKit; import Colors; import ColorEquality; import TelegramTheme
import InputView
import ChatModeTypes

public final class ChatResizableSpans {
    public let spans: ChatTextSpans
    private let lines: Int
    private let alignment: LoomTextAlignment
    private let mayItems: Bool
    private let alwaysStaticItems: Bool
    private var measured: (width: CGFloat, text: ChatHostSelectableText?)?

    public init(_ spans: ChatTextSpans, lines: Int = 0, alignment: LoomTextAlignment = .natural, mayItems: Bool = true, alwaysStaticItems: Bool = false) {
        self.spans = spans
        self.lines = lines
        self.alignment = alignment
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
    }

    public var label: ChatHostSelectableText? { measured?.text }
    public var size: NSSize { label?.layoutSize ?? .zero }

    public func measure(width: CGFloat) {
        guard width > 0, measured?.width != width else { return }
        guard let layout = spans.layout(width: width, lines: lines, alignment: alignment, mode: .textView) else {
            measured = (width, nil)
            return
        }
        measured = (width, ChatHostSelectableText(host: spans.decorated(layout.host), value: spans, interactions: TextViewInteractions(),
                                                  mayItems: mayItems, alwaysStaticItems: alwaysStaticItems))
    }
}

public final class ChatHostSelectableText: ChatLaidOutText {
    public let host: LoomHostTextLayout
    var richDrawingEntry: ChatLoomDrawnRichTextHost.Entry?
    public let value: ChatTextValue
    public var spans: ChatTextSpans? { value as? ChatTextSpans }
    public let interactions: TextViewInteractions
    public let mayItems: Bool
    public let alwaysStaticItems: Bool
    fileprivate var relink: Relink?
    public let selectText: NSColor
    public var selectedRange = (range: NSRange(location: NSNotFound, length: 0), anchor: 0)
    private var glyphInk: LoomHostGlyphInk?
    var preparedText: PreparedText?

    struct PreparedText {
        let size: CGSize
        let quotes: [TelegramTextLayout.Quote]
        let foldIndex: Int?
        let families: ChatLoomBubbleFamilies
    }

    public var layoutSize: NSSize { preparedText?.size ?? host.size }
    public var drawnLines: [CTLine] { host.lines }
    public var drawnOrigins: [CGPoint] { host.origins }
    public var drawnLineHeight: CGFloat { host.lineHeight }

    public convenience init?(_ source: ChatTextSpans, width: CGFloat, lines: Int = 0, alignment: LoomTextAlignment = .natural,
                             mode: LoomTextLineMode = .compact, truncation: LoomTextTruncation = .end,
                             interactions: TextViewInteractions = TextViewInteractions(), mayItems: Bool = false,
                             alwaysStaticItems: Bool = false, selectText: NSColor? = nil, strokeLinks: Bool = false, spoilerColor: NSColor? = nil,
                             highlight: (range: NSRange, color: CGColor)? = nil) {
        guard let layout = source.layout(width: width, lines: lines, alignment: alignment, mode: mode, truncation: truncation) else { return nil }
        let decorated = source.decorated(layout.host, strokesLink: strokeLinks ? { interactions.isDomainLink($0, $1) } : nil,
                                         highlight: highlight)
        guard source.emojis.isEmpty || ChatLoomHostTextFeatures.configured.contains(.emoji) else { return nil }
        let spoilers = spoilerColor == nil ? [] : Self.spoilerRects(source.spoilerRanges, paragraph: layout.paragraph)
        let host = decorated.withSpoilers(spoilers, color: spoilerColor?.withAlphaComponent(1).cgColor)
            .withEmojis(Self.emojis(source, slots: decorated.emojis))
        self.init(host: host, value: source, interactions: interactions, mayItems: mayItems,
                  alwaysStaticItems: alwaysStaticItems, selectText: selectText)
        if !source.spoilerRanges.isEmpty || !source.emojis.isEmpty {
            markPrepared(.init(size: host.size, quotes: [], foldIndex: nil, families: ChatLoomTextBubble.richTextFamilies(value)))
        }
    }

    private static func emojis(_ source: ChatTextSpans, slots: [(range: NSRange, id: String, rect: CGRect)]) -> [(range: NSRange, id: String, rect: CGRect)] {
        guard !slots.isEmpty else { return [] }
        let textColor = source.ink(at: max(0, (source.string as NSString).length - 1))
        return slots.compactMap { slot in
            guard slot.rect.width > 10, let index = Int(slot.id), source.emojis.indices.contains(index), ChatLoomDrawnHostText.valid(slot.rect),
                  let id = ChatLoomDrawnInlineEmoji.register(source.emojis[index].sticker, textColor: textColor) else { return nil }
            return (slot.range, id, slot.rect)
        }
    }

    private static func spoilerRects(_ ranges: [NSRange], paragraph: TextSystem.AttributedParagraphShape?) -> [(range: NSRange, rect: CGRect)] {
        guard let paragraph else { return [] }
        var result: [(range: NSRange, rect: CGRect)] = []
        for range in ranges {
            for (_, frame) in paragraph.coverRects(for: range) where ChatLoomDrawnHostText.valid(frame) && !frame.isEmpty {
                result.append((range, frame))
            }
        }
        return result.sorted { $0.rect.minY < $1.rect.minY || ($0.rect.minY == $1.rect.minY && $0.range.location < $1.range.location) }
    }

    public func blockMask(color: NSColor) -> CGImage? {
        let lines = zip(host.lines, host.origins).compactMap { line, origin -> (CGRect, CGFloat)? in
            let range = CTLineGetStringRange(line)
            if range.length == 1 && host.string.character(at: range.location) == 10 { return nil }
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let isRightToLeft = runs.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
            return (CGRect(x: 0, y: origin.y, width: ceil(width), height: host.lineHeight), isRightToLeft ? 1 : 0)
        }
        let rects = LoomSelectionShape.lineRects(lines, width: layoutSize.width, join: 10, padding: (5, 3, 2))
        return LoomSelectionShape.blockImage(rects, color: color.cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: rects.count == 1 ? rects[0].height / 2 : 10, innerRadius: .cornerRadius, flipped: false)?.image
    }

    public static func menuText(_ value: ChatTextValue, interactions: TextViewInteractions, mayItems: Bool,
                                selectText: NSColor) -> ChatHostSelectableText? {
        guard let host = LoomHostTextLayout(lines: [], origins: [], size: .zero, lineHeight: 0, string: value.string,
                                            paletteIdentity: 0, supported: false) else { return nil }
        return ChatHostSelectableText(host: host, value: value, interactions: interactions, mayItems: mayItems,
                                      selectText: selectText)
    }

    public convenience init(host: LoomHostTextLayout, label: LoomCoreTextBackend.Label, interactions: TextViewInteractions, mayItems: Bool = true,
                            alwaysStaticItems: Bool = false, selectText: NSColor? = nil) {
        self.init(host: host, value: ChatPlainTextValue(label.string, foreground: label.foreground), interactions: interactions, mayItems: mayItems,
                  alwaysStaticItems: alwaysStaticItems, selectText: selectText)
    }

    public init(host: LoomHostTextLayout, value: ChatTextValue, interactions: TextViewInteractions, mayItems: Bool = true, alwaysStaticItems: Bool = false,
                selectText: NSColor? = nil) {
        self.selectText = selectText ?? presentation.colors.selectText
        self.host = host
        self.value = value
        self.interactions = interactions
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
    }
}

extension ChatHostSelectableText {
    public enum Relink {
        case copies
        case rebuilds
        case unsupported
    }

    public func prepareLinks() {
        guard relink == nil else { return }
        if host.lineFills.isEmpty, host.spoilerMaskBounds == nil, host.inlineMediaTint == nil, host.string.isEqual(to: value.string) {
            relink = linkedLayout(paletteIdentity: host.paletteIdentity, links: []) == nil ? .unsupported : .copies
        } else {
            relink = .rebuilds
        }
    }

    func markPrepared(_ text: PreparedText) {
        preparedText = text
        relink = .copies
    }

    private var inked: LoomHostTextLayout {
        let ink = glyphInk ?? host.measuredGlyphInk()
        glyphInk = ink
        return host.withGlyphInk(ink)
    }

    public func hostLayout(paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        let host = inked
        guard !links.isEmpty || host.paletteIdentity != paletteIdentity else { return host }
        guard !links.isEmpty else { return host.withPaletteIdentity(paletteIdentity) }
        prepareLinks()
        switch relink {
        case .copies: return host.withLinks(links, paletteIdentity: paletteIdentity)
        case .unsupported: return nil
        default: return linkedLayout(paletteIdentity: paletteIdentity, links: links)?.withGlyphInk(host.measuredGlyphInk())
        }
    }

    private func linkedLayout(paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        LoomHostTextLayout(lines: host.lines, origins: host.origins, size: host.size, lineHeight: host.lineHeight, string: value.string,
                           paletteIdentity: paletteIdentity, supported: host.supported, links: links, fills: host.fills,
                           backgroundFills: host.backgroundFills, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities, .richText]), spoilers: host.spoilers, spoilerColor: host.spoilerColor,
                           emojis: host.emojis, decoration: host.decoration)
    }
}

extension ChatLoomTextBubble {
    public static func hostLayout(_ text: ChatDrawnSelectableText, drawingSize: CGSize, paletteIdentity: Int,
                           links: [(range: NSRange, target: String)] = [], fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextLayout? {
        switch ChatDrawnTextKind(text) {
        case let .label(label):
            return ChatLoomPreparedText(label).hostLayout(drawingSize: drawingSize)?.withLinks(links, paletteIdentity: paletteIdentity)
        case let .hosted(hosted):
            guard hosted.layoutSize == drawingSize, hosted.preparedText?.foldIndex == fold?.index else { return nil }
            return hosted.hostLayout(paletteIdentity: paletteIdentity, links: links)
        }
    }
}

extension ChatLoomDrawnHostText {
    public static func runs(part: String, layout: ChatDrawnSelectableText, origin: CGPoint, fold: ChatLoomDrawnTextFold?, messageId: MessageId? = nil) -> [ChatLoomDrawnTextRun] {
        switch ChatDrawnTextKind(layout) {
        case let .label(label):
            return runs(part: part, layout: label, origin: origin, fold: fold, messageId: messageId,
                        spoilers: ChatLoomPreparedText(label).spoilerRects().map { ($0.range, $0.rect) }, quotes: label.quotes)
        case let .hosted(hosted):
            guard let prepared = hosted.preparedText else { return [] }
            return runs(part: part, layout: hosted, origin: origin, fold: fold, messageId: messageId,
                        spoilers: hosted.host.spoilers.map { ($0.range, $0.rect) }, quotes: prepared.quotes)
        }
    }
}

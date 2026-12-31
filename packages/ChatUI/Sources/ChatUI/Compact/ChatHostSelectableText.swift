import Foundation; import PlatformServices
import LoomApp; import LoomCore
import InlineText
import InputTextView
import LoomUI
import TelegramCore
import Colors; import TelegramTheme
import InputView
import ChatModeTypes

final class ChatResizableSpans {
    let spans: ChatTextSpans
    private let lines: Int
    private let alignment: LoomTextAlignment
    private let mayItems: Bool
    private let alwaysStaticItems: Bool
    private var measured: (width: CGFloat, text: ChatHostSelectableText?)?

    init(_ spans: ChatTextSpans, lines: Int = 0, alignment: LoomTextAlignment = .natural, mayItems: Bool = true, alwaysStaticItems: Bool = false) {
        self.spans = spans
        self.lines = lines
        self.alignment = alignment
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
    }

    var label: ChatHostSelectableText? { measured?.text }
    var size: NSSize { label?.layoutSize ?? .zero }

    func measure(width: CGFloat) {
        guard width > 0, measured?.width != width else { return }
        guard let layout = spans.layout(width: width, lines: lines, alignment: alignment, mode: .textView) else {
            measured = (width, nil)
            return
        }
        measured = (width, ChatHostSelectableText(host: spans.decorated(layout.host), value: spans,
                                                  mayItems: mayItems, alwaysStaticItems: alwaysStaticItems))
    }
}

final class ChatHostSelectableText: ChatLaidOutText {
    let host: LoomHostTextLayout
    var richDrawingEntry: ChatLoomDrawnRichTextHost.Entry?
    let value: ChatTextValue
    var spans: ChatTextSpans? { value as? ChatTextSpans }
    private(set) var storedInteractions: TextViewInteractions?
    var interactions: TextViewInteractions {
        if let storedInteractions { return storedInteractions }
        let value = TextViewInteractions()
        storedInteractions = value
        return value
    }
    let mayItems: Bool
    let alwaysStaticItems: Bool
    fileprivate var relink: Relink?
    let selectText: PlatformColor
    var selectedRange = (range: NSRange(location: NSNotFound, length: 0), anchor: 0)
    private var glyphInk: LoomHostGlyphInk?
    var preparedText: PreparedText?

    struct PreparedText {
        let size: CGSize
        let quotes: [TelegramTextLayout.Quote]
        let foldIndex: Int?
        let families: ChatLoomBubbleFamilies
    }

    var layoutSize: NSSize { preparedText?.size ?? host.size }
    var drawnLines: [some PlatformTextLine] { host.lines }
    var drawnOrigins: [CGPoint] { host.origins }
    var drawnLineHeight: CGFloat { host.lineHeight }

    convenience init?(_ source: ChatTextSpans, width: CGFloat, lines: Int = 0, alignment: LoomTextAlignment = .natural,
                             mode: LoomTextLineMode = .compact, truncation: LoomTextTruncation = .end,
                             interactions: TextViewInteractions = TextViewInteractions(), mayItems: Bool = false,
                             alwaysStaticItems: Bool = false, selectText: PlatformColor? = nil, strokeLinks: Bool = false, spoilerColor: PlatformColor? = nil,
                             highlight: (range: NSRange, color: PlatformColor)? = nil) {
        guard let layout = source.layout(width: width, lines: lines, alignment: alignment, mode: mode, truncation: truncation) else { return nil }
        let decorated = source.decorated(layout.host, strokesLink: strokeLinks ? { interactions.isDomainLink($0, $1) } : nil,
                                         highlight: highlight)
        guard source.emojis.isEmpty || ChatLoomHostTextFeatures.configured.contains(.emoji) else { return nil }
        let spoilers = spoilerColor == nil ? [] : layout.paragraph.map { BubblePreparedText.spoilerRects(source.spoilerRanges, in: $0) } ?? []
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
        return BubbleTextEmoji.placed(slots.map { BubbleTextEmoji(range: $0.range, rect: $0.rect, kind: .custom) }, minWidth: 10) { position in
            guard let index = Int(slots[position].id), source.emojis.indices.contains(index) else { return nil }
            return ChatLoomDrawnInlineEmoji.register(source.emojis[index].sticker, textColor: textColor)
        }
    }

    func blockMask(color: PlatformColor) -> LoomPixelImage? {
        let lines = zip(host.lines, host.origins).compactMap { line, origin -> (CGRect, CGFloat)? in
            let range = line.stringRange
            if range.length == 1 && host.string.character(at: range.location) == 10 { return nil }
            let width = CGFloat(line.width - line.trailingWhitespace)
            return (CGRect(x: 0, y: origin.y, width: ceil(width), height: host.lineHeight), line.isRightToLeft ? 1 : 0)
        }
        let rects = LoomSelectionShape.lineRects(lines, width: layoutSize.width, join: 10, padding: (5, 3, 2))
        return LoomSelectionShape.blockImage(rects, color: color.cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: rects.count == 1 ? rects[0].height / 2 : 10, innerRadius: .cornerRadius, flipped: false)?.image
    }

    static func menuText(_ value: ChatTextValue, interactions: TextViewInteractions, mayItems: Bool,
                                selectText: PlatformColor) -> ChatHostSelectableText? {
        guard let host = LoomHostTextLayout(lines: [], origins: [], size: .zero, lineHeight: 0, string: value.string,
                                            paletteIdentity: 0, supported: false) else { return nil }
        return ChatHostSelectableText(host: host, value: value, interactions: interactions, mayItems: mayItems,
                                      selectText: selectText)
    }

    convenience init(host: LoomHostTextLayout, label: LoomCoreTextBackend.Label, interactions: TextViewInteractions, mayItems: Bool = true,
                            alwaysStaticItems: Bool = false, selectText: PlatformColor? = nil) {
        self.init(host: host, value: ChatPlainTextValue(label.string, foreground: { label.foreground(at: $0).map { PlatformColor($0) } }), interactions: interactions, mayItems: mayItems,
                  alwaysStaticItems: alwaysStaticItems, selectText: selectText)
    }

    init(host: LoomHostTextLayout, value: ChatTextValue, interactions: TextViewInteractions? = nil, mayItems: Bool = true, alwaysStaticItems: Bool = false,
                selectText: PlatformColor? = nil) {
        self.selectText = selectText ?? presentation.colors.selectText
        self.host = host
        self.value = value
        storedInteractions = interactions
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
    }
}

extension ChatHostSelectableText {
    enum Relink {
        case copies
        case rebuilds
        case unsupported
    }

    func prepareLinks() {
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

    func hostLayout(paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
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
    static func hostLayout(_ text: ChatDrawnSelectableText, drawingSize: CGSize, paletteIdentity: Int,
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
    static func runs(part: String, layout: ChatDrawnSelectableText, origin: CGPoint, fold: ChatLoomDrawnTextFold?, messageId: EngineMessage.Id? = nil) -> [ChatLoomDrawnTextRun] {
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

import Cocoa
import AvatarUI
import CoreText
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public struct ChatLoomHostTextFeatures: OptionSet, Hashable {
    public let rawValue: Int

    public static let spoilers = ChatLoomHostTextFeatures(rawValue: 1 << 0)
    public static let quotes = ChatLoomHostTextFeatures(rawValue: 1 << 1)
    public static let code = ChatLoomHostTextFeatures(rawValue: 1 << 2)
    public static let folding = ChatLoomHostTextFeatures(rawValue: 1 << 3)
    public static let emoji = ChatLoomHostTextFeatures(rawValue: 1 << 4)
    public static let hex = ChatLoomHostTextFeatures(rawValue: 1 << 5)
    public static let blocks = ChatLoomHostTextFeatures(rawValue: 1 << 6)
    public static let layout = ChatLoomHostTextFeatures(rawValue: 1 << 7)
    public static let highlight = ChatLoomHostTextFeatures(rawValue: 1 << 8)
    public static let shimmer = ChatLoomHostTextFeatures(rawValue: 1 << 9)
    public static let all: ChatLoomHostTextFeatures = [.spoilers, .quotes, .code, .folding, .emoji, .hex, .blocks, .layout, .highlight, .shimmer]
    public static let defaults: ChatLoomHostTextFeatures = all

    static let names: [(String, ChatLoomHostTextFeatures)] = [
        ("spoilers", .spoilers), ("quotes", .quotes), ("code", .code), ("folding", .folding), ("emoji", .emoji),
        ("hex", .hex), ("blocks", .blocks), ("layout", .layout), ("highlight", .highlight), ("shimmer", .shimmer), ("all", .all)
    ]

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(list: String) {
        var value: ChatLoomHostTextFeatures = []
        for token in list.split(separator: ",") {
            let name = token.trimmingCharacters(in: .whitespaces)
            if let match = Self.names.first(where: { $0.0 == name }) { value.formUnion(match.1) }
        }
        self = value
    }

    public var list: String {
        Self.names.filter { $0.1 != .all && contains($0.1) }.map(\.0).joined(separator: ",")
    }

    static let configured: ChatLoomHostTextFeatures = ProcessInfo.processInfo.environment["TG_LOOM_CHAT_HOST_TEXT"]
        .map(ChatLoomHostTextFeatures.init(list:)) ?? .defaults
}

struct ChatLoomDrawnTextFold {
    let index: Int
    let size: CGSize
    let isRevealed: Bool
    let canReveal: Bool
    let wrapped: Bool
    let mask: CGImage?
    let arrow: CGImage?
    let layered: Bool
    var blockID: String?
    var reveal: ChatLoomDrawnTextReveal?
    var thinking = false

    init(_ block: FoldingTextLayout.ViewLayout, index: Int, layered: Bool) {
        self.index = index
        self.layered = layered
        size = block.size
        isRevealed = block.isRevealed
        canReveal = block.canReveal
        wrapped = block.text.hasBlockQuotes
        mask = block.isRevealed ? nil : block.mask
        arrow = block.canReveal ? (block.isRevealed ? block.arrowUp : block.arrowDown) : nil
    }

    init(index: Int, size: CGSize, isRevealed: Bool, canReveal: Bool, wrapped: Bool, mask: CGImage?, arrow: CGImage?, layered: Bool = false) {
        self.index = index
        self.layered = layered
        self.size = size
        self.isRevealed = isRevealed
        self.canReveal = canReveal
        self.wrapped = wrapped
        self.mask = mask
        self.arrow = arrow
    }

    static let maskInset: CGFloat = 5
    static let arrowSize = CGSize(width: 10, height: 7)

    var collapsed: Bool { !isRevealed }

    var hidesGlyphs: Bool { canReveal && collapsed && mask == nil }

    var record: Value {
        guard blockID != nil || canReveal || reveal != nil || thinking else { return .null }
        let radius = canReveal ? min(4, size.width / 2, size.height / 2) : 0
        let height: Value = canReveal ? ChatLoomDrawnRecord.number(size.height) : .null
        return .record(LoomRecord(shape: Self.shape, values: [
            blockID.map(Value.string) ?? .null, height, .string("q\(index)"), ChatLoomDrawnRecord.number(radius),
            reveal.map { Value.double($0.duration) } ?? .null, reveal.map { Value.int($0.from) } ?? .null,
            reveal.map { Value.int($0.restart) } ?? .null, reveal.map { Value.int($0.to) } ?? .null,
            thinking ? .bool(true) : .null, ChatLoomDrawnRecord.number(size.width)
        ]))
    }

    private static let shape = LoomShape.of(sorted: ["block", "h", "k", "r", "rd", "rf", "rs", "rt", "th", "w"])

    var arrowFrame: CGRect {
        CGRect(x: size.width - Self.arrowSize.width - 5, y: size.height - Self.arrowSize.height - 6,
               width: Self.arrowSize.width, height: Self.arrowSize.height)
    }

    var fadeFrame: CGRect {
        CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - Self.maskInset))
    }

    var clip: CGPath? {
        guard wrapped || canReveal else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        if canReveal {
            return CGPath(roundedRect: bounds, cornerWidth: min(size.width / 2, 4), cornerHeight: min(size.height / 2, 4), transform: nil)
        }
        return CGPath(rect: bounds, transform: nil)
    }
}

struct ChatLoomDrawnTextReveal: Equatable {
    let from: Int
    let to: Int
    let duration: Double
    let restart: Int

    static func glyphs(_ layout: TextViewLayout) -> Int {
        layout.lines.reduce(0) { $0 + CTLineGetGlyphCount($1.line) }
    }

    static func offset(_ layout: TextViewLayout, glyphs: Int) -> Int {
        guard glyphs > 0 else { return 0 }
        var remaining = glyphs
        for line in layout.lines {
            for run in line.line.chatGlyphRuns {
                let count = CTRunGetGlyphCount(run)
                if remaining < count {
                    var index: CFIndex = 0
                    CTRunGetStringIndices(run, CFRange(location: remaining, length: 1), &index)
                    return index
                }
                remaining -= count
            }
        }
        return layout.attributedString.length
    }

    static func duration(gap: Double) -> Double {
        gap > 0 ? max(0.05, gap / max(120, gap / 1.5)) : 0
    }

    static func end(_ layout: FoldingTextLayout) -> CFTimeInterval {
        layout.updateStreamingStateIfNeeded()
        let window = layout.streamingState.revealWindow
        return window.start + duration(gap: Double(window.to - window.from))
    }

    static func blocks(_ layout: FoldingTextLayout, now: CFTimeInterval = CACurrentMediaTime()) -> [ChatLoomDrawnTextReveal] {
        layout.updateStreamingStateIfNeeded()
        let window = layout.streamingState.revealWindow
        let gap = Double(window.to - window.from)
        let duration = Self.duration(gap: gap)
        let fraction = duration > 0 ? min(1, max(0, (now - window.start) / duration)) : 1
        let current = Int(Double(window.from) + fraction * gap)
        let remaining = duration * (1 - fraction)
        let restart = Int(truncatingIfNeeded: Int64(window.start * 1000) & 0x7fff_ffff)
        var before = 0
        return layout.blocks.map { block in
            let total = glyphs(block.text)
            let from = max(0, min(total, current - before))
            let to = max(0, min(total, window.to - before))
            before += total
            return ChatLoomDrawnTextReveal(from: offset(block.text, glyphs: from), to: offset(block.text, glyphs: to),
                                           duration: remaining, restart: restart)
        }
    }
}

final class ChatLoomDrawnTextRun {
    enum Kind: Equatable {
        case spoiler
        case quoteExpand(block: Int)
        case codeCopy(quote: Int)
    }

    let kind: Kind
    let part: String
    let range: NSRange
    let frame: CGRect
    let layout: TextViewLayout
    let messageId: MessageId?

    init(kind: Kind, part: String, range: NSRange, frame: CGRect, layout: TextViewLayout, messageId: MessageId? = nil) {
        self.kind = kind
        self.part = part
        self.range = range
        self.frame = frame
        self.layout = layout
        self.messageId = messageId
    }

    var region: ChatLoomTextBubble.Region {
        switch kind {
        case .spoiler: return .spoiler
        case .quoteExpand: return .quoteExpand
        case .codeCopy: return .codeCopy
        }
    }

    @discardableResult
    func perform(item: ChatHistoryMessageRow, window: Window?) -> Bool {
        switch kind {
        case .spoiler:
            guard let messageId = messageId ?? item.message?.id else { return false }
            item.chatInteraction.update({ $0.updatedInterfaceState({ $0.withRevealedSpoiler(messageId) }) })
            return true
        case let .quoteExpand(block):
            guard let messageId = messageId ?? item.message?.id else { return false }
            item.chatInteraction.toggleQuote(QuoteMessageIndex(messageId: messageId, index: block))
            return true
        case let .codeCopy(quote):
            guard layout.blockQuotes.indices.contains(quote) else { return false }
            if !layout.mayItems {
                _ = layout.interactions.copy?()
            } else if let string = layout.blockQuoteText(startingWith: layout.blockQuotes[quote].range) {
                _ = layout.interactions.copyToClipboard?(string)
                if let window { showModalText(for: window, text: localizedString("Share.Link.Copied")) }
            }
            return true
        }
    }
}

enum ChatLoomDrawnHostText {
    static let keys: Set<String> = [
        TextInputAttributes.spoiler.rawValue, TextInputAttributes.quote.rawValue, TextInputAttributes.code.rawValue,
        TextInputAttributes.customEmoji.rawValue, TextInputAttributes.embedded.rawValue,
        NSAttributedString.Key.hexColorMark.rawValue, NSAttributedString.Key.hexColorMarkDimensions.rawValue
    ]

    static let rtlQuoteInset: CGFloat = 20 + 4 * 2
    static let bigEmojiLift: CGFloat = 4

    static func admissible(_ layout: TextViewLayout, features: ChatLoomHostTextFeatures = .configured) -> Bool {
        guard !layout.lines.isEmpty, layout.maxGlyphDrawCount == nil || engineReveal else { return false }
        if layout.maskBlockImage.1 != nil, !features.contains(.shimmer) { return false }
        if !layout.additionalSelections.isEmpty, !features.contains(.highlight) { return false }
        if layout.hasSpoilerRanges, !features.contains(.spoilers) { return false }
        if layout.hasHexColorMarks, !features.contains(.hex) { return false }
        if layout.hasBlock, !features.contains(.blocks) { return false }
        if layout.cutout != nil || layout.isBigEmoji, !features.contains(.layout) { return false }
        for quote in layout.blockQuotes {
            guard features.contains(quote.isCode ? .code : .quotes), valid(quote.frame) else { return false }
        }
        if !layout.embeddedItems.isEmpty {
            guard features.contains(.emoji) else { return false }
            for item in layout.embeddedItems {
                guard item.rect.minX.isFinite, item.rect.minY.isFinite, item.rect.width.isFinite, item.rect.height.isFinite else { return false }
            }
        }
        return true
    }

    static func structural(_ layout: TextViewLayout) -> Bool {
        layout.hasBlock || !layout.blockQuotes.isEmpty || layout.hasBlockQuotes || !layout.embeddedItems.isEmpty || layout.isBigEmoji
            || layout.cutout != nil || layout.hasHexColorMarks || layout.hasSpoilerRanges || !layout.additionalSelections.isEmpty
            || layout.maskBlockImage.1 != nil || layout.maxGlyphDrawCount != nil
    }

    static let engineReveal = true

    struct Legacy {
        var blurBackground = false
        var emojiPolicy: LottiePlayPolicy?
        var emojiOffset = CGPoint.zero
        var emojiMinWidth: CGFloat = 10
        var emojiInset: CGFloat = 0
        var emojiTextColor: NSColor?
        var emojiTag: String?
    }

    private static let legacyTable = NSMapTable<TextViewLayout, LegacyBox>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private final class LegacyBox {
        let value: Legacy
        init(_ value: Legacy) { self.value = value }
    }

    static func setLegacy(_ value: Legacy?, for layout: TextViewLayout) {
        if let value { legacyTable.setObject(LegacyBox(value), forKey: layout) } else { legacyTable.removeObject(forKey: layout) }
    }

    static func legacy(for layout: TextViewLayout) -> Legacy {
        legacyTable.object(forKey: layout)?.value ?? Legacy()
    }

    static func shimmerMask(_ layout: TextViewLayout) -> (image: CGImage, frame: CGRect)? {
        guard let image = layout.maskBlockImage.1 else { return nil }
        return (image, CGRect(origin: CGPoint(x: -5, y: -1), size: image.backingSize))
    }

    static func blurMask(_ layout: TextViewLayout) -> (image: CGImage, frame: CGRect)? {
        guard legacy(for: layout).blurBackground, let image = layout.autoBlockImage.image else { return nil }
        return (image, CGRect(origin: .zero, size: image.backingSize))
    }

    static func highlights(_ layout: TextViewLayout, drawingSize: CGSize) -> [(rect: CGRect, color: CGColor)] {
        var result: [(rect: CGRect, color: CGColor)] = []
        for selection in layout.additionalSelections where selection.range.location != NSNotFound && !layout.lines.isEmpty {
            var rest = selection.range
            for line in layout.lines {
                guard line.range.intersection(rest) != nil else { continue }
                let pen = CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(drawingSize.width)))
                let begin = rest.location
                let selectLength = min(line.range.length + line.range.location - begin, rest.length)
                rest.length -= selectLength
                rest.location += selectLength
                let end = min(begin + selectLength, line.range.location + line.range.length)
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line.line, &ascent, &descent, &leading)
                let startOffset = CTLineGetOffsetForStringIndex(line.line, begin, nil)
                var endOffset = CTLineGetOffsetForStringIndex(line.line, end, nil)
                if begin < end {
                    var index = end - 1
                    while endOffset == 0 && index > 0 {
                        endOffset = CTLineGetOffsetForStringIndex(line.line, index, nil)
                        index -= 1
                    }
                }
                var rect = line.frame
                rect.size.width = endOffset - startOffset
                rect.origin.x = pen + startOffset
                rect.origin.y = rect.minY - rect.height + rect.height * 0.12
                if layout.blockQuotes.contains(where: { $0.frame.contains(rect.origin) }) {
                    rect.origin.x += 4 * 2
                    if line.isRTL { rect.origin.x -= rtlQuoteInset }
                }
                rect.size.height += ceil(descent - leading)
                result.append((rect: rect, color: selection.color.cgColor))
            }
        }
        return result
    }

    static func bodyBlocks(_ layout: FoldingTextLayout, features: ChatLoomHostTextFeatures = .configured, thinking: Bool = false,
                           streaming: Bool = false) -> [(text: TextViewLayout, fold: ChatLoomDrawnTextFold, y: CGFloat)]? {
        guard !layout.blocks.isEmpty, !layout.appendingAnimation || engineReveal else { return nil }
        let reveals = layout.appendingAnimation ? ChatLoomDrawnTextReveal.blocks(layout) : nil
        let layered = ChatLayerMessageTextPresentation.isSimpleText(layout)
        let identifiesBlocks = !streaming && !thinking && !layout.appendingAnimation && layout.hasBlockQuotes
        return placeBodyBlocks(count: layout.blocks.count, features: features, identifiesBlocks: identifiesBlocks) { index in
            let block = layout.blocks[index]
            var fold = ChatLoomDrawnTextFold(block, index: index, layered: layered)
            fold.reveal = reveals?[index]
            fold.thinking = thinking
            return (block.text, fold)
        }
    }

    static func placeBodyBlocks(count: Int, features: ChatLoomHostTextFeatures, identifiesBlocks: Bool = false,
                                blockAt: (Int) -> (text: TextViewLayout, fold: ChatLoomDrawnTextFold))
        -> [(text: TextViewLayout, fold: ChatLoomDrawnTextFold, y: CGFloat)]? {
        var y: CGFloat = 0
        var blocks: [(text: TextViewLayout, fold: ChatLoomDrawnTextFold, y: CGFloat)] = []
        var occurrences: [Int: Int] = [:]
        blocks.reserveCapacity(count)
        for index in 0 ..< count {
            let block = blockAt(index)
            let text = block.text
            var fold = block.fold
            let size = fold.size
            guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0 else { return nil }
            if count > 1 || fold.wrapped || fold.canReveal || fold.collapsed {
                guard features.contains(.quotes) || features.contains(.code) else { return nil }
            }
            if fold.canReveal || fold.collapsed {
                guard features.contains(.folding), fold.canReveal, fold.arrow != nil else { return nil }
                if fold.collapsed {
                    guard text.lines.count > 1 else { return nil }
                }
            }
            guard text.maskBlockImage.1 == nil else { return nil }
            if size.width == 0 || size.height == 0 {
                guard !fold.wrapped, !fold.canReveal, !fold.collapsed else { return nil }
                guard text.attributedString.string.unicodeScalars.allSatisfy({
                    CharacterSet.whitespacesAndNewlines.contains($0) || $0.properties.isDefaultIgnorableCodePoint
                }) else { return nil }
            } else {
                if identifiesBlocks {
                    let string = text.attributedString
                    var hasher = Hasher()
                    hasher.combine(string.string)
                    hasher.combine(fold.wrapped)
                    if fold.wrapped {
                        string.enumerateAttribute(TextInputAttributes.quote, in: string.range) { value, range, _ in
                            guard let quote = value as? TextViewBlockQuoteData else { return }
                            hasher.combine(range)
                            hasher.combine(quote.isCode)
                        }
                    }
                    let hash = hasher.finalize()
                    let occurrence = occurrences[hash, default: 0]
                    occurrences[hash] = occurrence + 1
                    fold.blockID = "block\(hash):\(occurrence)"
                }
                blocks.append((text, fold, y))
            }
            y += size.height
        }
        return blocks
    }

    static func bodyFamilies(_ blocks: [(text: TextViewLayout, fold: ChatLoomDrawnTextFold, y: CGFloat)],
                             _ families: (TextViewLayout) -> ChatLoomBubbleFamilies?) -> ChatLoomBubbleFamilies? {
        var used: ChatLoomBubbleFamilies = []
        for block in blocks {
            guard let found = families(block.text) else { return nil }
            used.formUnion(found)
            if block.fold.wrapped || block.fold.canReveal || block.fold.collapsed { used.insert(.richText) }
        }
        if blocks.count > 1 { used.insert(.richText) }
        return used
    }

    static func origins(_ layout: TextViewLayout, drawingSize: CGSize) -> [CGPoint] {
        let start = CGRect(origin: .zero, size: drawingSize).focus(layout.layoutSize).origin
        let lift: CGFloat = layout.isBigEmoji ? -bigEmojiLift : 0
        let quotes = layout.blockQuotes
        return layout.lines.map { line in
            var pen = CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(drawingSize.width)))
            if layout.penFlush == 0.5, line.penFlush != 0.5 { pen = start.x }
            if line.penFlush == 1.0, let cutout = layout.cutout?.topRight, line.frame.maxY <= cutout.height { pen -= cutout.width }
            if line.isRTL, quotes.contains(where: { $0.frame.contains(line.frame.origin) }) { pen -= rtlQuoteInset }
            return CGPoint(x: pen + line.frame.minX, y: start.y + line.frame.minY + lift)
        }
    }

    struct Extras {
        var spoilers: [(range: NSRange, rect: CGRect)] = []
        var spoilerColor: CGColor?
        var emojis: [(range: NSRange, id: String, rect: CGRect)] = []
        var backgroundFills: [(rect: CGRect, color: CGColor)] = []
        var decoration: LoomHostTextDecoration?
    }

    static func spoilers(_ layout: TextViewLayout, fold: ChatLoomDrawnTextFold?) -> [(range: NSRange, frame: CGRect)] {
        let hidden = layout.hiddenSpoilerFrames.filter { valid($0.frame) }
        guard let fold, fold.clip != nil else { return hidden }
        let bounds = CGRect(origin: .zero, size: fold.size)
        return hidden.compactMap { spoiler -> (range: NSRange, frame: CGRect)? in
            let visible = spoiler.frame.intersection(bounds)
            guard !visible.isNull, !visible.isEmpty else { return nil }
            return (range: spoiler.range, frame: visible)
        }
    }

    static func extras(_ layout: TextViewLayout, fold: ChatLoomDrawnTextFold?, drawingSize: CGSize? = nil) -> Extras {
        var extras = Extras()
        let hidden = spoilers(layout, fold: fold)
        if !hidden.isEmpty {
            extras.spoilers = hidden.map { (range: $0.range, rect: $0.frame) }
            extras.spoilerColor = layout.spoilerTint?.cgColor
        }
        extras.backgroundFills = layout.hexColorFills.map { (rect: $0.frame, color: $0.color.cgColor) }
        extras.emojis = fold?.hidesGlyphs == true ? [] : emojis(layout, fold: fold)
        extras.decoration = ChatLoomDrawnTextPainter.make(layout, fold: fold, drawingSize: drawingSize)?.decoration
        return extras
    }

    static func emojis(_ layout: TextViewLayout, fold: ChatLoomDrawnTextFold?) -> [(range: NSRange, id: String, rect: CGRect)] {
        guard !layout.embeddedItems.isEmpty else { return [] }
        let string = layout.attributedString
        let textColor: NSColor
        if string.length > 0 {
            textColor = string.attribute(.foregroundColor, at: max(0, string.length - 1), effectiveRange: nil) as? NSColor ?? theme.colors.text
        } else {
            textColor = theme.colors.text
        }
        let visible = fold.flatMap { $0.collapsed ? $0.fadeFrame : nil }
        let options = legacy(for: layout)
        var result: [(range: NSRange, id: String, rect: CGRect)] = []
        for item in layout.embeddedItems where item.rect.width > options.emojiMinWidth {
            guard let sticker = item.value as? InlineStickerItem else { continue }
            let rect: CGRect
            switch sticker.source {
            case .attribute:
                rect = item.rect.insetBy(dx: options.emojiInset, dy: options.emojiInset).offsetBy(dx: options.emojiOffset.x, dy: options.emojiOffset.y)
            case .avatar:
                rect = NSMakeRect(item.rect.minX, item.rect.minY + 3, item.rect.width - 3, item.rect.width - 3)
            case .reference, .rendered:
                continue
            }
            if let visible, !visible.contains(CGPoint(x: rect.midX, y: rect.midY)) { continue }
            guard valid(rect), let id = ChatLoomDrawnInlineEmoji.register(sticker, textColor: options.emojiTextColor ?? textColor, policy: options.emojiPolicy, tag: options.emojiTag) else { continue }
            result.append((range: item.range, id: id, rect: rect))
        }
        return result
    }

    static func runs(part: String, layout: TextViewLayout, origin: CGPoint, fold: ChatLoomDrawnTextFold?, messageId: MessageId?) -> [ChatLoomDrawnTextRun] {
        var runs: [ChatLoomDrawnTextRun] = []
        for spoiler in spoilers(layout, fold: fold) {
            runs.append(ChatLoomDrawnTextRun(kind: .spoiler, part: part, range: spoiler.range,
                                             frame: spoiler.frame.offsetBy(dx: origin.x, dy: origin.y), layout: layout, messageId: messageId))
        }
        if let fold, fold.canReveal {
            runs.append(ChatLoomDrawnTextRun(kind: .quoteExpand(block: fold.index), part: part,
                                             range: NSRange(location: 0, length: layout.attributedString.length),
                                             frame: CGRect(origin: origin, size: fold.size), layout: layout, messageId: messageId))
        }
        if fold?.canReveal != true || fold?.layered == true {
            for (index, quote) in layout.blockQuotes.enumerated() where quote.header != nil {
                let header = CGRect(x: quote.frame.minX, y: quote.frame.minY, width: quote.frame.width, height: quote.headerInset + 2)
                runs.append(ChatLoomDrawnTextRun(kind: .codeCopy(quote: index), part: part, range: quote.range,
                                                 frame: header.offsetBy(dx: origin.x, dy: origin.y), layout: layout))
            }
        }
        return runs
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validNonNegativeRect(rect)
    }
}

final class ChatLoomDrawnTextPainter {
    struct Quote {
        let frame: CGRect
        let isCode: Bool
        let main: NSColor
        let secondary: NSColor?
        let tertiary: NSColor?
        let header: (TextNodeLayout, TextNode)?
        let icon: CGImage?
        let copy: CGImage?
    }

    let quotes: [Quote]
    let folding: Bool
    let quotesOverGlyphs: Bool
    let hidesGlyphs: Bool
    let highlights: [(rect: CGRect, color: CGColor)]
    let clip: CGPath?
    let fade: (image: CGImage, rect: CGRect)?
    let arrow: (image: CGImage, rect: CGRect)?
    let fill: (image: CGImage, rect: CGRect)?
    let bounds: CGRect

    private init(quotes: [Quote], folding: Bool, quotesOverGlyphs: Bool, hidesGlyphs: Bool, highlights: [(rect: CGRect, color: CGColor)],
                 clip: CGPath?, fade: (image: CGImage, rect: CGRect)?,
                 arrow: (image: CGImage, rect: CGRect)?, fill: (image: CGImage, rect: CGRect)?) {
        self.quotes = quotes
        self.folding = folding
        self.quotesOverGlyphs = quotesOverGlyphs
        self.hidesGlyphs = hidesGlyphs
        self.highlights = highlights
        self.clip = clip
        self.fade = fade
        self.arrow = arrow
        self.fill = fill
        var bounds = CGRect.null
        for quote in quotes { bounds = bounds.union(quote.frame) }
        if let arrow { bounds = bounds.union(arrow.rect) }
        if let fill { bounds = bounds.union(fill.rect) }
        for highlight in highlights { bounds = bounds.union(highlight.rect) }
        if let clip, !bounds.isNull { bounds = bounds.intersection(clip.boundingBox) }
        self.bounds = bounds.isNull ? .zero : bounds
    }

    static func make(_ layout: TextViewLayout, fold: ChatLoomDrawnTextFold?, drawingSize: CGSize? = nil) -> ChatLoomDrawnTextPainter? {
        let folding = fold?.canReveal == true
        let scale = System.backingScale
        let quotes = layout.blockQuotes.map { quote -> Quote in
            let colors = quote.colors
            let icon = quote.isCode ? nil : (folding ? ChatLoomDrawnTextIcons.foldingQuote : ChatLoomDrawnTextIcons.textQuote)
            let copy = quote.header == nil ? nil : (folding ? ChatLoomDrawnTextIcons.foldingCopy(colors.main, scale: scale) : ChatLoomDrawnTextIcons.textCopy(colors.main))
            return Quote(frame: quote.frame, isCode: quote.isCode, main: colors.main, secondary: colors.secondary, tertiary: colors.tertiary,
                         header: quote.header, icon: icon, copy: copy)
        }
        let blurred = ChatLoomDrawnHostText.legacy(for: layout).blurBackground
        let fill = (blurred ? nil : layout.autoBlockImage.image).map { image -> (image: CGImage, rect: CGRect) in
            (image, NSMakeRect(layout.autoBlockImage.origin.x, layout.autoBlockImage.origin.y, image.backingSize.width, image.backingSize.height))
        }
        let clip = fold?.clip
        let fade: (image: CGImage, rect: CGRect)? = fold.flatMap { fold -> (image: CGImage, rect: CGRect)? in
            guard fold.canReveal, fold.collapsed, let mask = fold.mask else { return nil }
            return (mask, fold.fadeFrame)
        }
        let arrow: (image: CGImage, rect: CGRect)? = fold.flatMap { fold -> (image: CGImage, rect: CGRect)? in
            guard fold.canReveal, let image = fold.arrow else { return nil }
            return (image, fold.arrowFrame)
        }
        let highlights = ChatLoomDrawnHostText.highlights(layout, drawingSize: drawingSize ?? layout.layoutSize)
        let hidesGlyphs = fold?.hidesGlyphs == true
        guard !quotes.isEmpty || clip != nil || fade != nil || arrow != nil || fill != nil || !highlights.isEmpty || hidesGlyphs else { return nil }
        return ChatLoomDrawnTextPainter(quotes: quotes, folding: folding, quotesOverGlyphs: folding && fold?.layered != true,
                                        hidesGlyphs: hidesGlyphs, highlights: highlights, clip: clip, fade: fade, arrow: arrow, fill: fill)
    }

    var decoration: LoomHostTextDecoration {
        let cost = 512 + quotes.count * 256
        return LoomHostTextDecoration(bounds: bounds, cost: cost) { [self] ctx, pass, glyphs in
            self.draw(ctx, pass: pass, glyphs: glyphs)
        }
    }

    func draw(_ ctx: CGContext, pass: LoomHostTextDecoration.Pass, glyphs: () -> Void) {
        let full = pass == .full
        ctx.saveGState()
        if let clip {
            ctx.addPath(clip)
            ctx.clip()
        }
        if full, let fill {
            ctx.draw(fill.image, in: fill.rect)
        }
        if full {
            for highlight in highlights {
                ctx.setFillColor(highlight.color)
                ctx.fill(highlight.rect)
            }
        }
        if full, !folding {
            for quote in quotes { drawTextViewQuote(quote, in: ctx) }
        }
        if full, folding, !quotesOverGlyphs {
            for quote in quotes { drawFoldingQuote(quote, in: ctx) }
        }
        if let fade, !hidesGlyphs {
            ctx.saveGState()
            ctx.clip(to: fade.rect)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            glyphs()
            ctx.setBlendMode(.destinationIn)
            Self.drawUpright(fade.image, in: fade.rect, ctx: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else if !hidesGlyphs {
            glyphs()
        }
        if full, quotesOverGlyphs {
            for quote in quotes { drawFoldingQuote(quote, in: ctx) }
        }
        if full, let arrow {
            Self.drawUpright(arrow.image, in: arrow.rect, ctx: ctx)
        }
        ctx.restoreGState()
    }

    private static let radius: CGFloat = 3
    private static let lineWidth: CGFloat = 3

    private func drawTextViewQuote(_ quote: Quote, in ctx: CGContext) {
        let blockColor = quote.isCode ? quote.tertiary ?? quote.main : quote.main
        ctx.setFillColor(blockColor.withAlphaComponent(quote.isCode ? 0.25 : 0.1).cgColor)
        ctx.addPath(CGPath(roundedRect: quote.frame, cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil))
        ctx.fillPath()
        drawChrome(quote, in: ctx)
    }

    private func drawFoldingQuote(_ quote: Quote, in ctx: CGContext) {
        let blockColor = quote.isCode ? quote.tertiary ?? quote.main : quote.main
        let background = quote.isCode ? blockColor.darker(amount: 0.5).withAlphaComponent(0.5) : blockColor.withAlphaComponent(0.1)
        ctx.setFillColor(background.cgColor)
        ctx.addPath(CGPath(roundedRect: quote.frame, cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil))
        ctx.fillPath()
        drawChrome(quote, in: ctx)
    }

    private func drawChrome(_ quote: Quote, in ctx: CGContext) {
        let frame = quote.frame
        ctx.setFillColor(quote.main.cgColor)
        if let icon = quote.icon {
            let size = icon.backingSize
            let rect = CGRect(origin: CGPoint(x: frame.maxX - 4.0 - size.width, y: frame.minY + 4.0), size: size)
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: 1.0, y: -1.0)
            ctx.translateBy(x: -rect.midX, y: -rect.midY)
            ctx.clip(to: rect, mask: icon)
            ctx.fill(rect)
            ctx.restoreGState()
        }
        ctx.saveGState()
        drawBlockQuoteLine(ctx: ctx, blockFrame: frame, radius: Self.radius, lineWidth: Self.lineWidth, tintColor: quote.main,
                           secondaryTintColor: quote.secondary, tertiaryTintColor: quote.tertiary)
        ctx.restoreGState()
        guard let header = quote.header else { return }
        let headerHeight: CGFloat = 20 + 2
        ctx.setFillColor(quote.main.withAlphaComponent(0.2).cgColor)
        ctx.drawRoundedRect(rect: NSMakeRect(frame.minX, frame.minY, frame.width, headerHeight), topLeftRadius: Self.radius, topRightRadius: Self.radius)
        ctx.saveGState()
        header.1.draw(CGRect(x: frame.minX + 8, y: frame.minY + (headerHeight - header.0.size.height) / 2 - 1,
                             width: header.0.size.width, height: header.0.size.height),
                      in: ctx, backingScaleFactor: max(1, abs(ctx.ctm.a)), backgroundColor: .clear)
        ctx.restoreGState()
        if let copy = quote.copy {
            let size = copy.backingSize
            ctx.draw(copy, in: CGRect(origin: NSMakePoint(frame.width - size.width - 3, frame.minY + (headerHeight - size.height) / 2), size: size))
        }
    }

    static func drawUpright(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }
}

enum ChatLoomDrawnTextIcons {
    static let textQuote: CGImage? = NSImage(named: "Icon_Quote")?.precomposed(flipVertical: false)
    static let foldingQuote: CGImage? = TelegramThemeHooks.shared.image(.iconQuote).precomposed(flipVertical: false)

    private static var textCopies: [NSColor: CGImage] = [:]
    private static var textCopiesScale: CGFloat = 0
    private static var foldingCopies: [String: CGImage] = [:]
    private static let limit = 16
    private static let cacheLock = NSLock()

    static func textCopy(_ color: NSColor) -> CGImage? {
        guard color.type == .componentBased else {
            return NSImage(named: "Icon_CopyCode")?.precomposed(color, flipVertical: true)
        }
        let scale = System.backingScale
        cacheLock.lock()
        if textCopiesScale != scale {
            textCopies.removeAll()
            textCopiesScale = scale
        }
        let cached = textCopies[color]
        cacheLock.unlock()
        if let cached { return cached }
        guard let image = NSImage(named: "Icon_CopyCode")?.precomposed(color, flipVertical: true) else { return nil }
        cacheLock.lock()
        if textCopies.count >= limit { textCopies.removeAll() }
        textCopies[color] = image
        cacheLock.unlock()
        return image
    }

    static func foldingCopy(_ color: NSColor, scale: CGFloat) -> CGImage? {
        let source = TelegramThemeHooks.shared.image(.iconCopyCode)
        guard color.type == .componentBased else {
            return source.precomposed(color, flipVertical: true, scale: scale)
        }
        var rect = CGRect(origin: .zero, size: source.size)
        guard let bitmap = source.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            return source.precomposed(color, flipVertical: true, scale: scale)
        }
        let key = "\(ObjectIdentifier(source).hashValue)|\(color.argb)|\(color.alphaComponent)|\(source.size.width)x\(source.size.height)@\(scale)"
        cacheLock.lock()
        let cached = foldingCopies[key]
        cacheLock.unlock()
        if let cached { return cached }
        let drawing = DrawingContext(size: source.size, scale: scale, clear: true)
        drawing.withFlippedContext(vertical: true) { context in
            let bounds = CGRect(origin: .zero, size: drawing.size)
            context.interpolationQuality = .high
            context.clear(bounds)
            context.clip(to: bounds, mask: bitmap)
            context.setFillColor(color.cgColor)
            context.fill(bounds)
        }
        guard let image = drawing.generateImage() else { return nil }
        cacheLock.lock()
        if foldingCopies.count >= limit { foldingCopies.removeAll() }
        foldingCopies[key] = image
        cacheLock.unlock()
        return image
    }
}

final class ChatLoomDrawnInlineEmoji: LoomImageSource {
    private enum Source {
        case emoji(TextInputTextCustomEmojiAttribute, textColor: NSColor, policy: LottiePlayPolicy, checkStatus: Bool)
        case avatar(EnginePeer)
        case bundleImage(LocalBundleResource)
        case topic(ForumTopicIconResource)
        case sticker(TelegramMediaFile, textColor: NSColor, tint: NSColor?)
    }

    static let prefix = "chathost:"
    static let reactionPrefix = "chat-reaction-emoji:"
    private static let imagePrefix = prefix + "image:"
    private static let qualifiedImagePrefix = "emoji:" + imagePrefix
    static let limit = 2048

    private static var sources: [String: Source] = [:]
    private static var order: [String] = []
    private static let lock = NSLock()

    private weak var context: (any AccountContextProtocol)?
    private var fallback: LoomImageSource?
    private lazy var pipeline: LoomImagePipeline = {
        let pipeline = LoomImagePipeline()
        pipeline.register(Self.qualifiedImagePrefix) { [weak self] name, size, scale, deliver in
            self?.loadStatic(name, size: size, scale: scale, deliver: deliver)
        }
        return pipeline
    }()

    func attach(context: any AccountContextProtocol, fallback: LoomImageSource?) -> LoomImageSource {
        self.context = context
        if fallback !== self { self.fallback = fallback }
        return self
    }

    static func register(_ item: InlineStickerItem, textColor: NSColor, policy override: LottiePlayPolicy? = nil,
                         tag: String? = nil, checkStatus: Bool = false) -> String? {
        let id: String
        let source: Source
        switch item.source {
        case let .attribute(emoji):
            if let file = emoji.file, file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource {
                id = "\(imagePrefix)bundle:\(resource.name):\(resource.color.map(key) ?? "-"):\(resource.resize)"
                source = .bundleImage(resource)
            } else if let resource = emoji.file?.resource as? ForumTopicIconResource {
                id = "\(imagePrefix)topic:\(resource.id.stringRepresentation)"
                source = .topic(resource)
            } else if let file = emoji.file, file.mimeType == "image/webp" {
                id = "\(imagePrefix)sticker:\(file.resource.id.stringRepresentation):\(key(textColor)):\(emoji.color.map(key) ?? "-")"
                source = .sticker(file, textColor: textColor, tint: emoji.color)
            } else {
                let policy = override ?? item.playPolicy ?? .loop
                id = "\(prefix)e:\(emoji.fileId):\(key(textColor)):\(emoji.color.map(key) ?? "-"):\(String(describing: policy))" + (tag.map { ":\($0)" } ?? "") + (checkStatus ? ":status" : "")
                source = .emoji(emoji, textColor: textColor, policy: policy, checkStatus: checkStatus)
            }
        case let .avatar(peer):
            let value = peer._asPeer()
            let photo = value.smallProfileImage?.resource.id.stringRepresentation ?? ""
            id = "\(imagePrefix)avatar:\(peer.id.toInt64()):\(photo):\(String(describing: value.namePeerColor)):\(peer.displayLetters)"
            source = .avatar(peer)
        case .reference, .rendered:
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        if sources.updateValue(source, forKey: id) == nil {
            order.append(id)
            if order.count > limit {
                let drop = order.prefix(order.count - limit / 2)
                for old in drop { sources.removeValue(forKey: old) }
                order.removeFirst(drop.count)
            }
        }
        return id
    }

    private static func key(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return color.description }
        return String(format: "%.4f,%.4f,%.4f,%.4f", rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent)
    }

    static func isRegistered(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sources[id] != nil
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.qualifiedImagePrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.qualifiedImagePrefix) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.qualifiedImagePrefix) {
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.qualifiedImagePrefix) {
            return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    private func loadStatic(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        Self.lock.lock()
        let source = Self.sources[String(name.dropFirst("emoji:".count))]
        Self.lock.unlock()
        let signal: Signal<CGImage?, NoError>
        switch source {
        case let .bundleImage(resource):
            guard let icon = NSImage(named: resource.name) else {
                deliver(nil, true)
                return nil
            }
            let tinted = icon.precomposed(resource.color, scale: scale)
            let sizeInPoints = resource.resize ? icon.size.aspectFitted(size) : icon.size
            let rect = CGRect(x: (size.width - sizeInPoints.width) / 2, y: (size.height - sizeInPoints.height) / 2,
                              width: sizeInPoints.width, height: sizeInPoints.height)
            let image = generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.draw(tinted, in: rect)
            }, scale: scale)
            deliver(image, true)
            return nil
        case let .avatar(peer):
            guard let context else { return nil }
            let value = peer._asPeer()
            let photo: PeerPhoto = .peer(value, value.smallProfileImage, value.namePeerColor, peer.displayLetters, nil, nil)
            signal = peerAvatarImage(account: context.account, photo: photo, displayDimensions: size, scale: scale,
                                     font: .avatar(size.height / 3 + 3), genCap: true, synchronousLoad: false) |> map { $0.0 }
        case let .topic(resource):
            let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            signal = makeTopicIcon(resource.title, bgColors: resource.bgColors, strokeColors: resource.strokeColors)
                |> map { $0.execute(arguments, $0.data)?.generateImage() }
        case let .sticker(file, textColor, tint):
            guard let context else { return nil }
            signal = ChatLoomDrawnWebpageMedia.emojiImage(file, account: context.account, size: size, scale: scale, textColor: textColor, tint: tint)
        default:
            deliver(nil, true)
            return nil
        }
        var latest: CGImage?
        let disposable = (signal |> deliverOnMainQueue).start(next: { image in
            guard let image else { return }
            latest = image
            deliver(image, false)
        }, completed: { deliver(latest, true) })
        return { disposable.dispose() }
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.prefix) else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        return emojiMedia(id, size: size, fitContents: false)
    }

    func reactionLayer(_ source: String, size: CGSize) -> LoomHostedLayer? {
        return emojiMedia(String(source.dropFirst(Self.reactionPrefix.count)), size: size, fitContents: true)
    }

    private func emojiMedia(_ id: String, size: CGSize, fitContents: Bool) -> ChatLoomDrawnEmojiMedia? {
        Self.lock.lock()
        let registered = Self.sources[id]
        Self.lock.unlock()
        guard let source = registered, let context else { return nil }
        guard case let .emoji(emoji, textColor, policy, checkStatus) = source else { return nil }
        return ChatLoomDrawnEmojiMedia(emoji: emoji, size: size, textColor: textColor, policy: policy, checkStatus: checkStatus, fitContents: fitContents, context: context)
    }
}

private final class ChatLoomDrawnEmojiMedia: LoomInlineMedia, LoomHostedLayer {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?

    var layer: CALayer { sticker }

    init(emoji: TextInputTextCustomEmojiAttribute, size: CGSize, textColor: NSColor, policy: LottiePlayPolicy, checkStatus: Bool, fitContents: Bool, context: any AccountContextProtocol) {
        self.context = context
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size, playPolicy: policy, checkStatus: checkStatus, textColor: textColor, fitContents: fitContents)
        sticker.isPlayable = false
    }

    var playsMedia: Bool { true }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) == false
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

enum ChatLoomDrawnTypingDots {
    static let size = CGSize(width: 18, height: 18)
    private static let shape = LoomShape.of(sorted: ["color", "h", "start", "w", "x", "y"])

    static func value(frame: CGRect, color: NSColor, start: CFTimeInterval = 0) -> Value {
        .record(LoomRecord(shape: shape, values: [
            ChatLoomDrawnRecord.color(color), ChatLoomDrawnRecord.number(frame.height), .double(start),
            ChatLoomDrawnRecord.number(frame.width), ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
        ]))
    }

    static func placement(_ layout: FoldingTextLayout, origin: CGPoint) -> Value? {
        guard layout.appendingAnimation, let last = layout.blocks.last?.text.lines.last else { return nil }
        let bounds = layout.size
        let x = last.frame.maxX + size.width > bounds.width ? -3 : last.frame.maxX
        let frame = CGRect(x: origin.x + x, y: origin.y + bounds.height - size.height + 1, width: size.width, height: size.height)
        guard ChatLoomDrawnHostText.valid(frame) else { return nil }
        let color = layout.blocks.first?.text.attributedString.firstForegroundColor ?? theme.colors.text
        return value(frame: frame, color: color, start: ChatLoomDrawnTextReveal.end(layout))
    }
}

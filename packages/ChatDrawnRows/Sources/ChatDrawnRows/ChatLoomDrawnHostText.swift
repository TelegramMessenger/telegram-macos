import InputDataUI
import Cocoa
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors; import FoundationUtils

protocol ChatLoomNamedOptions: OptionSet where Element == Self {
    static var names: [(String, Self)] { get }
    static var all: Self { get }
}

extension ChatLoomNamedOptions {
    public init(list: String) {
        var value: Self = []
        for token in list.split(separator: ",") {
            let name = token.trimmingCharacters(in: .whitespaces)
            if let match = Self.names.first(where: { $0.0 == name }) { value.formUnion(match.1) }
        }
        self = value
    }

    public var list: String {
        Self.names.filter { $0.1 != .all && contains($0.1) }.map(\.0).joined(separator: ",")
    }
}

public struct ChatLoomHostTextFeatures: ChatLoomNamedOptions, Hashable {
    public let rawValue: Int

    public static let spoilers = ChatLoomHostTextFeatures(rawValue: 1 << 0)
    public static let quotes = ChatLoomHostTextFeatures(rawValue: 1 << 1)
    public static let code = ChatLoomHostTextFeatures(rawValue: 1 << 2)
    public static let folding = ChatLoomHostTextFeatures(rawValue: 1 << 3)
    public static let emoji = ChatLoomHostTextFeatures(rawValue: 1 << 4)
    public static let layout = ChatLoomHostTextFeatures(rawValue: 1 << 7)
    public static let all: ChatLoomHostTextFeatures = [.spoilers, .quotes, .code, .folding, .emoji, .layout]

    public static let names: [(String, ChatLoomHostTextFeatures)] = [
        ("spoilers", .spoilers), ("quotes", .quotes), ("code", .code), ("folding", .folding), ("emoji", .emoji),
        ("layout", .layout), ("all", .all)
    ]

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let configured: ChatLoomHostTextFeatures = ProcessInfo.processInfo.environment["TG_LOOM_CHAT_HOST_TEXT"]
        .map(ChatLoomHostTextFeatures.init(list:)) ?? .all
}

public struct ChatLoomDrawnTextFold {
    public let index: Int
    public let size: CGSize
    public let isRevealed: Bool
    public let canReveal: Bool
    public let wrapped: Bool
    public let fadeOrigin: CGFloat?
    public let layered: Bool
    public var blockID: String?
    public var reveal: ChatLoomDrawnTextReveal?
    public var thinking = false

    public init(index: Int, size: CGSize, isRevealed: Bool, canReveal: Bool, wrapped: Bool, fadeOrigin: CGFloat?, layered: Bool = false) {
        self.index = index
        self.layered = layered
        self.size = size
        self.isRevealed = isRevealed
        self.canReveal = canReveal
        self.wrapped = wrapped
        self.fadeOrigin = fadeOrigin
    }

    public static let maskInset: CGFloat = 5
    public static let arrowSize = CGSize(width: 10, height: 7)

    public var collapsed: Bool { !isRevealed }

    public var hidesGlyphs: Bool { canReveal && collapsed && fadeOrigin == nil }

    public var record: Value {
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

    public var arrowFrame: CGRect {
        CGRect(x: size.width - Self.arrowSize.width - 5, y: size.height - Self.arrowSize.height - 6,
               width: Self.arrowSize.width, height: Self.arrowSize.height)
    }

    public var fadeFrame: CGRect {
        CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - Self.maskInset))
    }

    public var clip: CGPath? {
        guard wrapped || canReveal else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        if canReveal {
            return CGPath(roundedRect: bounds, cornerWidth: min(size.width / 2, 4), cornerHeight: min(size.height / 2, 4), transform: nil)
        }
        return CGPath(rect: bounds, transform: nil)
    }
}

public struct ChatLoomDrawnTextReveal: Equatable {
    public let from: Int
    public let to: Int
    public let duration: Double
    public let restart: Int

    public init(
        from: Int,
        to: Int,
        duration: Double,
        restart: Int
    ) {
        self.from = from
        self.to = to
        self.duration = duration
        self.restart = restart
    }
}

public final class ChatLoomDrawnTextRun {
    public enum Kind: Equatable {
        case spoiler
        case quoteExpand(block: Int)
        case codeCopy(quote: Int)
    }

    public let kind: Kind
    public let part: String
    public let range: NSRange
    public let frame: CGRect
    public let layout: ChatDrawnSelectableText
    public let messageId: MessageId?

    public var lineCount: Int {
        layout.lineCount
    }

    public init(kind: Kind, part: String, range: NSRange, frame: CGRect, layout: ChatDrawnSelectableText, messageId: MessageId? = nil) {
        self.kind = kind
        self.part = part
        self.range = range
        self.frame = frame
        self.layout = layout
        self.messageId = messageId
    }

    public var region: ChatLoomTextBubble.Region {
        switch kind {
        case .spoiler: return .spoiler
        case .quoteExpand: return .quoteExpand
        case .codeCopy: return .codeCopy
        }
    }

    @discardableResult
    public func perform(item: ChatHistoryMessageRow, window: Window?) -> Bool {
        switch kind {
        case .spoiler:
            guard let messageId = messageId ?? item.message?.id else { return false }
            item.chatInteraction.update({ $0.updatedInterfaceState({ $0.withRevealedSpoiler(messageId) }) })
            return true
        case let .quoteExpand(block):
            guard let messageId = messageId ?? item.message?.id else { return false }
            item.chatInteraction.toggleQuote(QuoteMessageIndex(messageId: messageId, index: block))
            return true
        case .codeCopy:
            return copyCode(window: window)
        }
    }

    @discardableResult
    public func copyCode(window: Window?) -> Bool {
        guard case .codeCopy = kind else { return false }
        if !layout.mayItems {
            _ = layout.interactions.copy?()
        } else if let string = codeText {
            _ = layout.interactions.copyToClipboard?(string)
            if let window { LoomAppUI.toast(localizedString("Share.Link.Copied"), for: window) }
        }
        return true
    }

    private var codeText: String? {
        let text = layout.value
        guard range.location >= 0, range.location <= text.length, range.length >= 0,
              range.length <= text.length - range.location else { return nil }
        var end = NSMaxRange(range)
        while end < text.length, let run = text.quoteRange(at: end), NSMaxRange(run) > end {
            end = NSMaxRange(run)
        }
        return text.substring(NSRange(location: range.location, length: end - range.location))
    }
}

public enum ChatLoomDrawnHostText {
    public static let keys: Set<String> = [
        TextInputAttributes.spoiler.rawValue, TextInputAttributes.quote.rawValue, TextInputAttributes.code.rawValue,
        TextInputAttributes.customEmoji.rawValue, TextInputAttributes.embedded.rawValue
    ]

    private static func supportsInlineEmoji(_ items: [TelegramTextLayout.EmbeddedItem]) -> Bool {
        for item in items {
            guard let sticker = item.value as? InlineStickerItem,
                  case .attribute = sticker.source,
                  (sticker.playPolicy ?? .loop) == .loop,
                  item.rect.origin.x.isFinite, item.rect.origin.y.isFinite,
                  item.rect.width.isFinite, item.rect.height.isFinite,
                  item.rect.width >= 0, item.rect.height > 0 else { return false }
        }
        return true
    }

    static func hasUnplacedEmoji(_ text: ChatDrawnSelectableText) -> Bool {
        switch ChatDrawnTextKind(text) {
        case let .label(label): return !label.embeddedItems.isEmpty
        case .hosted: return false
        }
    }

    struct BlockMarks {
        let hasSpoiler: Bool
        let emojis: [InlineStickerItem]
        let quotes: [(range: NSRange, isCode: Bool)]

        init(hasSpoiler: Bool, emojis: [InlineStickerItem], quotes: [(range: NSRange, isCode: Bool)]) {
            self.hasSpoiler = hasSpoiler
            self.emojis = emojis
            self.quotes = quotes
        }
        init(_ spans: ChatTextSpans) {
            let length = (spans.string as NSString).length
            let present = { (range: NSRange) in range.length > 0 && NSMaxRange(range) <= length }
            hasSpoiler = spans.spoilerRanges.contains(where: present)
            emojis = spans.emojis.filter { present($0.range) }.map(\.sticker)
            quotes = spans.blockStyle == nil ? [] : spans.blocks.filter { present($0.range) }.map { block in
                if case .pre = block.mark { return (block.range, true) } else { return (block.range, false) }
            }
        }
    }

    static func supportsLayeredBlocks(_ blocks: [(marks: BlockMarks, items: [TelegramTextLayout.EmbeddedItem],
                                                 revealed: Bool, canReveal: Bool, paintsBackground: Bool)]) -> Bool {
        var requiresRevealAction = false
        var hasInlineEmoji = false
        for block in blocks {
            let canReveal = block.canReveal
            let inlineEmoji = !block.items.isEmpty && supportsInlineEmoji(block.items)
            hasInlineEmoji = hasInlineEmoji || inlineEmoji
            guard (block.revealed || canReveal), (block.items.isEmpty || inlineEmoji), !block.paintsBackground else { return false }
            let marks = block.marks
            guard !marks.hasSpoiler else { return false }
            if !marks.emojis.isEmpty {
                guard inlineEmoji else { return false }
                let measured = Set(block.items.compactMap { ($0.value as? InlineStickerItem).map(ObjectIdentifier.init) })
                guard marks.emojis.allSatisfy({ measured.contains(ObjectIdentifier($0)) }) else { return false }
            }
            if inlineEmoji && (!block.revealed || canReveal || !marks.quotes.isEmpty) { return false }
            requiresRevealAction = requiresRevealAction || canReveal
        }
        if hasInlineEmoji && requiresRevealAction { return false }
        return true
    }

    static func blockIdentifier(_ string: String, marks: BlockMarks, wrapped: Bool, occurrences: inout [Int: Int]) -> String {
        var hasher = Hasher()
        hasher.combine(string)
        hasher.combine(wrapped)
        if wrapped {
            for quote in marks.quotes {
                hasher.combine(quote.range)
                hasher.combine(quote.isCode)
            }
        }
        let hash = hasher.finalize()
        let occurrence = occurrences[hash, default: 0]
        occurrences[hash] = occurrence + 1
        return "block\(hash):\(occurrence)"
    }

    static func emojis(_ items: [TelegramTextLayout.EmbeddedItem], in layout: TelegramTextLayout, fold: ChatLoomDrawnTextFold?,
                       minWidth: CGFloat, policy: LottiePlayPolicy?) -> [(range: NSRange, id: String, rect: CGRect)] {
        guard !items.isEmpty, fold?.hidesGlyphs != true else { return [] }
        let textColor = layout.ink(at: layout.label.length - 1) ?? theme.colors.text
        let visible = fold.flatMap { $0.collapsed ? $0.fadeFrame : nil }
        var result: [(range: NSRange, id: String, rect: CGRect)] = []
        for item in items where item.rect.width > minWidth {
            guard let sticker = item.value as? InlineStickerItem else { continue }
            let rect: CGRect
            switch sticker.source {
            case .attribute:
                rect = item.rect
            case .avatar:
                rect = NSMakeRect(item.rect.minX, item.rect.minY + 3, item.rect.width - 3, item.rect.width - 3)
            case .reference, .rendered:
                continue
            }
            if let visible, !visible.contains(CGPoint(x: rect.midX, y: rect.midY)) { continue }
            guard valid(rect), let id = ChatLoomDrawnInlineEmoji.register(sticker, textColor: textColor, policy: policy) else { continue }
            result.append((range: item.range, id: id, rect: rect))
        }
        return result
    }

    fileprivate static func codeHeaderFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: TelegramTextLayout.quoteHeaderHeight + 2)
    }

    static func runs(part: String, layout: ChatDrawnSelectableText, origin: CGPoint, fold: ChatLoomDrawnTextFold?, messageId: MessageId?,
                     spoilers: [(range: NSRange, frame: CGRect)], quotes: [TelegramTextLayout.Quote]) -> [ChatLoomDrawnTextRun] {
        var runs: [ChatLoomDrawnTextRun] = []
        for spoiler in spoilers {
            runs.append(ChatLoomDrawnTextRun(kind: .spoiler, part: part, range: spoiler.range,
                                             frame: spoiler.frame.offsetBy(dx: origin.x, dy: origin.y), layout: layout, messageId: messageId))
        }
        if let fold, fold.canReveal {
            runs.append(ChatLoomDrawnTextRun(kind: .quoteExpand(block: fold.index), part: part,
                                             range: NSRange(location: 0, length: layout.value.length),
                                             frame: CGRect(origin: origin, size: fold.size), layout: layout, messageId: messageId))
        }
        if fold?.canReveal != true || fold?.layered == true {
            for (index, quote) in quotes.enumerated() where quote.header != nil {
                let header = codeHeaderFrame(quote.frame)
                runs.append(ChatLoomDrawnTextRun(kind: .codeCopy(quote: index), part: part, range: quote.range,
                                                 frame: header.offsetBy(dx: origin.x, dy: origin.y), layout: layout))
            }
        }
        return runs
    }

    @inline(__always)
    public static func valid(_ rect: CGRect) -> Bool {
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
        let header: LoomCoreTextBackend.LabelLayout?
        let icon: CGImage?
        let copy: CGImage?
    }

    let quotes: [Quote]
    let folding: Bool
    let quotesOverGlyphs: Bool
    let hidesGlyphs: Bool
    let clip: CGPath?
    let fade: QuoteFadeInk?
    private let arrow: (rect: CGRect, expanded: Bool)?
    let bounds: CGRect

    private init(quotes: [Quote], folding: Bool, quotesOverGlyphs: Bool, hidesGlyphs: Bool,
                 clip: CGPath?, fade: QuoteFadeInk?, fold: ChatLoomDrawnTextFold?) {
        self.quotes = quotes
        self.folding = folding
        self.quotesOverGlyphs = quotesOverGlyphs
        self.hidesGlyphs = hidesGlyphs
        self.clip = clip
        self.fade = fade
        arrow = fold.flatMap { $0.canReveal ? ($0.arrowFrame, $0.isRevealed) : nil }
        var bounds = CGRect.null
        for quote in quotes { bounds = bounds.union(quote.frame) }
        if let arrow { bounds = bounds.union(arrow.rect) }
        if let clip, !bounds.isNull { bounds = bounds.intersection(clip.boundingBox) }
        self.bounds = bounds.isNull ? .zero : bounds
    }

    static func make(quotes blockQuotes: [TelegramTextLayout.Quote], fold: ChatLoomDrawnTextFold?) -> ChatLoomDrawnTextPainter? {
        let folding = fold?.canReveal == true
        let scale = System.backingScale
        let quotes = blockQuotes.map { quote -> Quote in
            let colors = quote.colors
            let icon = quote.isCode ? nil : (folding ? ChatLoomDrawnTextIcons.foldingQuote : ChatLoomDrawnTextIcons.textQuote)
            let copy = quote.header == nil ? nil : (folding ? ChatLoomDrawnTextIcons.foldingCopy(colors.main, scale: scale) : ChatLoomDrawnTextIcons.textCopy(colors.main))
            return Quote(frame: quote.frame, isCode: quote.isCode, main: colors.main, secondary: colors.secondary, tertiary: colors.tertiary,
                         header: quote.header, icon: icon, copy: copy)
        }
        let clip = fold?.clip
        let fade = fold.flatMap { fold -> QuoteFadeInk? in
            guard fold.canReveal, fold.collapsed, let origin = fold.fadeOrigin else { return nil }
            return QuoteFadeInk(size: fold.fadeFrame.size, origin: origin)
        }
        let hidesGlyphs = fold?.hidesGlyphs == true
        guard !quotes.isEmpty || clip != nil else { return nil }
        return ChatLoomDrawnTextPainter(quotes: quotes, folding: folding, quotesOverGlyphs: folding && fold?.layered != true,
                                        hidesGlyphs: hidesGlyphs, clip: clip, fade: fade, fold: fold)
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
        if full, !quotesOverGlyphs {
            for quote in quotes { drawQuote(quote, in: ctx) }
        }
        if let fade {
            ctx.saveGState()
            ctx.clip(to: fade.rect)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            glyphs()
            ctx.setBlendMode(.destinationIn)
            fade.ink.draw(in: ctx, dirtyRect: ctx.boundingBoxOfClipPath, flipped: true)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else if !hidesGlyphs {
            glyphs()
        }
        if full, quotesOverGlyphs {
            for quote in quotes { drawQuote(quote, in: ctx) }
        }
        if full, let arrow, let quote = quotes.first {
            let rect = arrow.rect
            ctx.translateBy(x: rect.minX, y: arrow.expanded ? rect.maxY : rect.minY)
            if arrow.expanded { ctx.scaleBy(x: 1, y: -1) }
            Self.drawArrow(color: quote.main, size: rect.size, in: ctx)
        }
        ctx.restoreGState()
    }

    private static func drawArrow(color: NSColor, size: CGSize, in ctx: CGContext) {
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: .zero)
        ctx.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2))
        ctx.addLine(to: CGPoint(x: size.width - 1, y: 1))
        ctx.strokePath()
    }

    private static let radius: CGFloat = 3
    private static let lineWidth: CGFloat = 3

    private func drawQuote(_ quote: Quote, in ctx: CGContext) {
        let blockColor = quote.isCode ? quote.tertiary ?? quote.main : quote.main
        let background: NSColor
        if quote.isCode {
            background = folding ? blockColor.darker(amount: 0.5).withAlphaComponent(0.5) : blockColor.withAlphaComponent(0.25)
        } else {
            background = blockColor.withAlphaComponent(0.1)
        }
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
        LoomHostTextLayout.drawQuoteBar(ctx, frame: frame, radius: Self.radius, lineWidth: Self.lineWidth, tint: quote.main.cgColor,
                                        secondary: quote.secondary?.cgColor, tertiary: quote.tertiary?.cgColor)
        ctx.restoreGState()
        guard let header = quote.header else { return }
        ctx.saveGState()
        let headerFrame = ChatLoomDrawnHostText.codeHeaderFrame(frame)
        ctx.setFillColor(quote.main.withAlphaComponent(0.2).cgColor)
        ctx.beginPath()
        ctx.addPath(LoomImageOptions(topLeft: Self.radius, topRight: Self.radius, bottomLeft: 0, bottomRight: 0).cornerPath(in: headerFrame))
        ctx.fillPath()
        let filter = presentation.contentFilter
        header.drawFirstLine(in: ctx, at: CGPoint(x: frame.minX + 8, y: frame.minY + (headerFrame.height - header.size.height) / 2 - 1),
                             filter: filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA))
        ctx.restoreGState()
        if let copy = quote.copy {
            let size = copy.backingSize
            ctx.draw(copy, in: CGRect(origin: NSMakePoint(frame.width - size.width - 3, frame.minY + (headerFrame.height - size.height) / 2), size: size))
        }
    }
}

enum ChatLoomDrawnTextIcons {
    static let textQuote: CGImage? = TelegramVectorIcons.named("Icon_Quote")?.precomposed(flipVertical: false)
    static let foldingQuote: CGImage? = TelegramThemeHooks.shared.image(.iconQuote).precomposed(flipVertical: false)

    static func textCopy(_ color: NSColor) -> CGImage? {
        TelegramVectorIcons.named("Icon_CopyCode")?.precomposed(color, flipVertical: true)
    }

    static func foldingCopy(_ color: NSColor, scale: CGFloat) -> CGImage? {
        TelegramThemeHooks.shared.image(.iconCopyCode).precomposed(color, flipVertical: true, scale: scale)
    }
}

public final class ChatLoomDrawnInlineEmoji: LoomImageSource {
    private enum Source {
        case emoji(TextInputTextCustomEmojiAttribute, textColor: NSColor, policy: LottiePlayPolicy, checkStatus: Bool)
        case avatar(EnginePeer)
        case bundleImage(LocalBundleResource, NSColor?)
        case topic(ForumTopicIconResource)
        case sticker(TelegramMediaFile, textColor: NSColor, tint: NSColor?)
    }

    public static let prefix = "chathost:"
    public static let reactionPrefix = "chat-reaction-emoji:"
    private static let imagePrefix = prefix + "image:"
    private static let qualifiedImagePrefix = "emoji:" + imagePrefix
    public static let limit = 2048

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

    public func attach(context: any AccountContextProtocol, fallback: LoomImageSource?) -> LoomImageSource {
        self.context = context
        if fallback !== self { self.fallback = fallback }
        return self
    }

    public static func register(_ item: InlineStickerItem, textColor: NSColor, policy override: LottiePlayPolicy? = nil,
                         tag: String? = nil, checkStatus: Bool = false) -> String? {
        let id: String
        let source: Source
        switch item.source {
        case let .attribute(emoji):
            if let file = emoji.file, file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource {
                return bundle(resource, tint: resource.color)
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
        return store(source, id: id)
    }

    public static func bundle(_ file: TelegramMediaFile, tint: NSColor? = nil) -> String? {
        guard file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource,
              let icon = TelegramVectorIcons.named(resource.name), icon.size.width > 0, icon.size.height > 0 else { return nil }
        return bundle(resource, tint: tint ?? resource.color)
    }

    private static func bundle(_ resource: LocalBundleResource, tint: NSColor?) -> String {
        store(.bundleImage(resource, tint), id: "\(prefix)bundle:\(resource.name):\(tint.map(key) ?? "-"):\(resource.resize)")
    }

    private static var bundleArtworks: [String: CGImage] = [:]
    private static let bundleArtworkLimit = 64

    public static func bundleArtwork(_ file: TelegramMediaFile, side: CGFloat, template: Bool) -> CGImage? {
        guard file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource else { return nil }
        let scale = System.backingScale
        let key = "\(resource.name):\(side)@\(scale):\(template ? "-" : resource.color.map(Self.key) ?? "-"):\(resource.resize)"
        lock.lock()
        let cached = bundleArtworks[key]
        lock.unlock()
        if let cached { return cached }
        guard let icon = TelegramVectorIcons.named(resource.name), icon.size.width > 0, icon.size.height > 0 else { return nil }
        let size = CGSize(width: side, height: side)
        let image = icon.precomposed(template ? nil : resource.color, scale: scale)
        let fitted = resource.resize ? icon.size.aspectFitted(size) : icon.size
        let frame = LoomImageTransform.drawRect(fitted, in: CGRect(origin: .zero, size: size), mode: "center")
        guard let artwork = LoomRaster.image(in: size.bounds, scale: scale, flipped: false, space: deviceColorSpace, draw: { $0.draw(image, in: frame) }) else { return nil }
        lock.lock()
        if bundleArtworks.count >= bundleArtworkLimit { bundleArtworks.removeAll() }
        bundleArtworks[key] = artwork
        lock.unlock()
        return artwork
    }

    private static func store(_ source: Source, id: String) -> String {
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

    public static func isRegistered(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sources[id] != nil
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.qualifiedImagePrefix) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.qualifiedImagePrefix) && fallback?.appliesTransforms(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.qualifiedImagePrefix) {
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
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
        case let .avatar(peer):
            guard let context else { return nil }
            let value = peer._asPeer()
            let photo: PeerPhoto = .peer(value, value.smallProfileImage, value.namePeerColor, peer.displayLetters, nil, nil)
            signal = peerAvatarImage(account: context.account, photo: photo, displayDimensions: size, scale: scale,
                                     font: .avatar(size.height / 3 + 3), genCap: true, synchronousLoad: false) |> map { $0.0 }
        case let .topic(resource):
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: scale)
            signal = makeTopicIcon(resource.title, bgColors: resource.bgColors, strokeColors: resource.strokeColors)
                |> map { $0.execute(arguments, $0.data)?.makeImage() }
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

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.prefix) else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        return emojiMedia(id, size: size, fitContents: false)
    }

    public func reactionLayer(_ source: String, size: CGSize) -> LoomHostedLayer? {
        return emojiMedia(String(source.dropFirst(Self.reactionPrefix.count)), size: size, fitContents: true)
    }

    private func emojiMedia(_ id: String, size: CGSize, fitContents: Bool) -> (LoomInlineMedia & LoomHostedLayer)? {
        Self.lock.lock()
        let registered = Self.sources[id]
        Self.lock.unlock()
        if case let .bundleImage(resource, tint)? = registered {
            return ChatLoomBundleMedia(resource: resource, tint: tint, size: size)
        }
        guard let source = registered, let context else { return nil }
        guard case let .emoji(emoji, textColor, policy, checkStatus) = source else { return nil }
        return ChatLoomDrawnEmojiMedia(emoji: emoji, size: size, textColor: textColor, policy: policy, checkStatus: checkStatus, fitContents: fitContents, context: context)
    }
}

private final class ChatLoomBundleMedia: LoomInlineMedia, LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    private let artwork = SimpleLayer()
    private let natural: CGSize
    private let resize: Bool

    init?(resource: LocalBundleResource, tint: NSColor?, size: CGSize) {
        guard let icon = TelegramVectorIcons.named(resource.name), icon.size.width > 0, icon.size.height > 0 else { return nil }
        natural = icon.size
        resize = resource.resize
        layer.masksToBounds = true
        layer.addSublayer(artwork)
        if let tint {
            let mask = SimpleLayer()
            mask.contents = icon
            artwork.backgroundColor = tint.cgColor
            artwork.mask = mask
        } else {
            artwork.contents = icon
        }
        layout(size, scale: System.backingScale)
    }

    private func layout(_ size: CGSize, scale: CGFloat) {
        let fitted = resize ? natural.aspectFitted(size) : natural
        artwork.frame = CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
        artwork.contentsScale = scale
        artwork.mask?.frame = artwork.bounds
        artwork.mask?.contentsScale = scale
    }

    func hosted(in view: NSView?) {}
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        layout(size, scale: scale)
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
    private static let shape = LoomShape.of(sorted: ["color", "h", "start", "w", "x", "y"])

    static func value(frame: CGRect, color: NSColor, start: CFTimeInterval = 0) -> Value {
        .record(LoomRecord(shape: shape, values: [
            ChatLoomDrawnRecord.color(color), ChatLoomDrawnRecord.number(frame.height), .double(start),
            ChatLoomDrawnRecord.number(frame.width), ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
        ]))
    }
}

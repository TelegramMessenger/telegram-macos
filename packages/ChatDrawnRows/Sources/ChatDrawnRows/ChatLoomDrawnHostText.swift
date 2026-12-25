import InputDataUI
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import Foundation; import PlatformServices; import Colors; import FoundationUtils

extension ChatLoomDrawnTextFold {
    public var record: Value {
        guard blockID != nil || canReveal || reveal != nil || thinking else { return .null }
        return Facts(block: blockID, k: "q\(index)", ink: canReveal ? ink.map(ChatLoomTextBubble.color) : nil,
                     h: canReveal ? size.height : nil, w: size.width, r: canReveal ? min(4, size.width / 2, size.height / 2) : 0,
                     rd: reveal?.duration, rf: reveal?.from, rs: reveal?.restart, rt: reveal?.to, shown: isRevealed, th: thinking ? true : nil).loomValue
    }

    private struct Facts: LoomEncodableRecord {
        let block: String?
        let k: String
        let ink: String?
        let h: Double?
        let w, r: Double
        let rd: Double?
        let rf, rs, rt: Int?
        let shown: Bool
        let th: Bool?
    }

    public var clip: (bounds: CGRect, radius: CGFloat)? {
        guard isClipped else { return nil }
        return (CGRect(origin: .zero, size: size), canReveal ? min(4, size.width / 2, size.height / 2) : 0)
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
    public func perform(item: ChatHistoryMessageRow, window: PlatformWindow?) -> Bool {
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
    public func copyCode(window: PlatformWindow?) -> Bool {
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

    static func hasUnplacedEmoji(_ text: ChatDrawnSelectableText) -> Bool {
        switch ChatDrawnTextKind(text) {
        case let .label(label): return !label.embeddedItems.isEmpty
        case .hosted: return false
        }
    }

    typealias BlockMarks = BubbleTextMarks

    static func placements(_ items: [TelegramTextLayout.EmbeddedItem]) -> [BubbleTextEmoji] {
        items.map { item in
            guard let sticker = item.value as? InlineStickerItem else { return BubbleTextEmoji(range: item.range, rect: item.rect, kind: .other) }
            let kind: BubbleTextEmoji.Kind
            switch sticker.source {
            case .attribute: kind = .custom
            case .avatar: kind = .avatar
            case .reference, .rendered: kind = .other
            }
            return BubbleTextEmoji(range: item.range, rect: item.rect, kind: kind, loops: (sticker.playPolicy ?? .loop) == .loop, identity: sticker)
        }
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

extension BubbleTextMarks {
    init(_ spans: ChatTextSpans) {
        let length = (spans.string as NSString).length
        let present = { (range: NSRange) in range.length > 0 && NSMaxRange(range) <= length }
        self.init(hasSpoiler: spans.spoilerRanges.contains(where: present), emojis: spans.emojis.filter { present($0.range) }.map { $0.sticker },
                  quotes: spans.blockStyle == nil ? [] : spans.blocks.filter { present($0.range) }.map { block in
                      if case .pre = block.mark { return (block.range, true) } else { return (block.range, false) }
                  })
    }
}

enum ChatLoomDrawnTextPainter {
    static func decoration(quotes: [TelegramTextLayout.Quote], fold: ChatLoomDrawnTextFold?) -> LoomHostTextDecoration? {
        let clip = fold?.clip, folding = fold?.canReveal == true, hidesGlyphs = fold?.hidesGlyphs == true
        guard !quotes.isEmpty || clip != nil else { return nil }
        let quotesOverGlyphs = folding && fold?.layered != true
        let fade = fold.flatMap { fold in fold.collapsed && folding ? fold.fadeOrigin.flatMap { QuoteFadeInk(size: fold.fadeFrame.size, origin: $0) } : nil }
        var bounds = quotes.reduce(CGRect.null) { $0.union($1.frame) }
        let blocks = CaptionBlocksInk(quotes: quotes, size: CGSize(width: bounds.maxX, height: bounds.maxY), dimsCode: folding, headerColor: presentation.contentFilter.apply)
        if let clip, !bounds.isNull { bounds = bounds.intersection(clip.bounds) }
        return LoomHostTextDecoration(bounds: bounds.isNull ? .zero : bounds, cost: 512 + quotes.count * 256) { context, pass, glyphs in
            func drawBlocks() {
                guard pass == .full else { return }
                context.saveGState()
                #if canImport(CoreGraphics) && !LOOM_PORTABLE
                context.setAllowsFontSmoothing(abs(context.ctm.a) <= 1)
                #endif
                blocks?.ink.draw(in: context, dirtyRect: context.boundingBoxOfClipPath, flipped: true)
                context.restoreGState()
            }
            context.saveGState()
            #if canImport(CoreGraphics) && !LOOM_PORTABLE
            if let clip {
                context.addPath(CGPath(roundedRect: clip.bounds, cornerWidth: clip.radius, cornerHeight: clip.radius, transform: nil))
                context.clip()
            }
            #else
            if let clip { context.clip(to: clip.bounds) }
            #endif
            if !quotesOverGlyphs { drawBlocks() }
            #if canImport(CoreGraphics) && !LOOM_PORTABLE
            if let fade {
                context.saveGState()
                context.clip(to: fade.rect)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                glyphs()
                context.setBlendMode(.destinationIn)
                fade.ink.draw(in: context, dirtyRect: context.boundingBoxOfClipPath, flipped: true)
                context.endTransparencyLayer()
                context.restoreGState()
            } else if !hidesGlyphs {
                glyphs()
            }
            #else
            if fade != nil || !hidesGlyphs { glyphs() }
            #endif
            if quotesOverGlyphs { drawBlocks() }
            context.restoreGState()
        }
    }
}

public final class ChatLoomDrawnInlineEmoji: LoomImageSource {
    private enum Source {
        case emoji(TextInputTextCustomEmojiAttribute, textColor: PlatformColor, policy: LottiePlayPolicy, checkStatus: Bool)
        case avatar(EnginePeer)
        case bundleImage(LocalBundleResource, PlatformColor?)
        case topic(ForumTopicIconResource)
        case sticker(TelegramMediaFile, textColor: PlatformColor, tint: PlatformColor?)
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

    public static func register(_ item: InlineStickerItem, textColor: PlatformColor, policy override: LottiePlayPolicy? = nil,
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

    public static func bundle(_ file: TelegramMediaFile, tint: PlatformColor? = nil) -> String? {
        guard file.mimeType == "bundle/jpeg", let resource = file.resource as? LocalBundleResource,
              let icon = TelegramVectorIcons.named(resource.name), icon.size.width > 0, icon.size.height > 0 else { return nil }
        return bundle(resource, tint: tint ?? resource.color)
    }

    private static func bundle(_ resource: LocalBundleResource, tint: PlatformColor?) -> String {
        store(.bundleImage(resource, tint), id: "\(prefix)bundle:\(resource.name):\(tint.map(key) ?? "-"):\(resource.resize)")
    }

    private static var bundleArtworks: [String: LoomPixelImage] = [:]
    private static let bundleArtworkLimit = 64

    private static func picture(of image: LoomPixelImage, in frame: CGRect, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        #if canImport(CoreGraphics) && !LOOM_PORTABLE
        return LoomRaster.image(in: size.bounds, scale: scale, flipped: false, space: deviceColorSpace) { $0.draw(image, in: frame) }
        #else
        var drawing = LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace)
        drawing.draw(image, in: frame)
        return drawing.image()
        #endif
    }

    public static func bundleArtwork(_ file: TelegramMediaFile, side: CGFloat, template: Bool) -> LoomPixelImage? {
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
        guard let artwork = picture(of: image, in: frame, size: size, scale: scale) else { return nil }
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

    private static func key(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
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

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.qualifiedImagePrefix) {
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.qualifiedImagePrefix) {
            return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    private func loadStatic(_ name: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        Self.lock.lock()
        let source = Self.sources[String(name.dropFirst("emoji:".count))]
        Self.lock.unlock()
        let signal: Signal<LoomPixelImage?, NoError>
        switch source {
        case let .avatar(peer):
            guard let context else { return nil }
            let value = peer._asPeer()
            let photo: PeerPhoto = .peer(value, value.smallProfileImage, value.namePeerColor, peer.displayLetters, nil, nil)
            signal = peerAvatarImage(account: context.account, photo: photo, displayDimensions: size, scale: scale,
                                     font: .avatar(size.height / 3 + 3), genCap: true, synchronousLoad: false) |> map { $0.0 }
        case let .topic(resource):
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, scale: scale)
            signal = makeTopicIcon(resource.title, resource.iconColor)
                |> map { $0.execute(arguments, $0.data)?.makeImage() }
        case let .sticker(file, textColor, tint):
            guard let context else { return nil }
            signal = ChatLoomDrawnWebpageMedia.emojiImage(file, account: context.account, size: size, scale: scale, textColor: textColor, tint: tint)
        default:
            deliver(nil, true)
            return nil
        }
        var latest: LoomPixelImage?
        let disposable = (signal |> deliverOnMainQueue).start(next: { image in
            guard let image else { return }
            latest = image
            deliver(image, false)
        }, completed: { deliver(latest, true) })
        return { disposable.dispose() }
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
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
        return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size,
                                                        playPolicy: policy, checkStatus: checkStatus, textColor: textColor, fitContents: fitContents)) {
            [weak context] in context?.isLite(.emoji) == false
        }
    }
}

private extension LoomImage {
    var layerContents: Any {
        #if canImport(AppKit) && !LOOM_PORTABLE
        return nsImage
        #else
        return precomposed(nil)
        #endif
    }
}

private final class ChatLoomBundleMedia: LoomHostedArtwork {
    private let artwork = SimpleLayer()
    private let natural: CGSize
    private let resize: Bool

    init?(resource: LocalBundleResource, tint: PlatformColor?, size: CGSize) {
        guard let icon = TelegramVectorIcons.named(resource.name), icon.size.width > 0, icon.size.height > 0 else { return nil }
        natural = icon.size
        resize = resource.resize
        super.init(playsMedia: false)
        layer.masksToBounds = true
        layer.addSublayer(artwork)
        if let tint {
            let mask = SimpleLayer()
            mask.contents = icon.layerContents
            artwork.backgroundColor = tint.cgColor
            artwork.mask = mask
        } else {
            artwork.contents = icon.layerContents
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

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        layout(size, scale: scale)
    }
}

enum ChatLoomDrawnTypingDots {
    private struct Facts: Encodable {
        let color: String
        let start: Double
    }

    static func value(frame: CGRect, color: PlatformColor, start: CFTimeInterval = 0) -> Value {
        ChatLoomDrawnRecord.placed(frame, Facts(color: ChatLoomTextBubble.color(color), start: start))
    }
}

import LoomCore
import LoomUI
import LoomAppKit; import PlatformServices
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramMedia
import SwiftSignalKit

public struct NewsNativePostContent {
    public let key: String

    func mountKey(recommendation: EngineFeedRecommendation?, surface: EngineFeedSurface) -> String {
        let attribution = recommendation.map { "\($0.messageId):\($0.id.map(String.init) ?? ""):\($0.rank)" } ?? ""
        return "\(surface.rawValue):\(attribution):\(key)"
    }
    public let size: CGSize
    public let textOrigin: CGPoint
    public let collapsedHeight: CGFloat?
    public let shortCollapsedHeight: CGFloat?
    public let shortCollapsedLineEnd: CGPoint?
    public let makeView: (() -> LoomHost)?
    public var openLink: (PlatformHost, CGPoint) -> Bool = { _, _ in false }
    public var claimOwner: (AnyObject) -> AnyObject? = { _ in nil }
    public var timings = ""
    public var drawn: NewsDrawnPostBody?
    var registration: NewsDrawnPostRegistration?
    public var drawnPreview: NewsDrawnPostPreview?
    var previewRegistration: NewsDrawnPreviewRegistration?

    public init(key: String, size: CGSize, textOrigin: CGPoint, collapsedHeight: CGFloat?, shortCollapsedHeight: CGFloat? = nil, shortCollapsedLineEnd: CGPoint? = nil, makeView: (() -> LoomHost)? = nil) {
        self.key = key
        self.size = size
        self.textOrigin = textOrigin
        self.collapsedHeight = collapsedHeight
        self.shortCollapsedHeight = shortCollapsedHeight
        self.shortCollapsedLineEnd = shortCollapsedLineEnd
        self.makeView = makeView
    }
}

public struct NewsDrawnPostBody {
    public let text: LoomHostTextLayout
    public let openLink: (String) -> Bool

    public let linkInfo: (String) -> (String, String)?
    public init(text: LoomHostTextLayout, linkInfo: @escaping (String) -> (String, String)?, openLink: @escaping (String) -> Bool) {
        self.linkInfo = linkInfo
        self.text = text
        self.openLink = openLink
    }
}

public struct NewsDrawnPostPreview {
    public let origin: CGPoint
    public let parts: [(text: LoomHostTextLayout, origin: CGPoint)]
    public let under: Value
    public let over: Value
    public let anchors: Value
    public let openLink: (String) -> Bool
    public let open: (String) -> Bool

    public init(origin: CGPoint, parts: [(text: LoomHostTextLayout, origin: CGPoint)], under: Value, over: Value, anchors: Value,
                openLink: @escaping (String) -> Bool, open: @escaping (String) -> Bool) {
        self.origin = origin
        self.parts = parts
        self.under = under
        self.over = over
        self.anchors = anchors
        self.openLink = openLink
        self.open = open
    }
}

final class NewsDrawnPreviewRegistration {
    let parts: Value
    private let texts: [NewsDrawnPostRegistration]

    init(_ preview: NewsDrawnPostPreview, registry: LoomHostText) {
        texts = preview.parts.map { NewsDrawnPostRegistration($0.text, registry: registry) }
        parts = .list(zip(texts, preview.parts).map { text, part in
            .record(LoomRecord(["s": text.spans, "x": .double(Double(part.origin.x)), "y": .double(Double(part.origin.y))]))
        })
    }
}

final class NewsDrawnImages: LoomImageSource {
    private let base: LoomImageSource
    private let drawn: LoomImageSource?

    init(base: LoomImageSource, drawn: LoomImageSource?) {
        self.base = base
        self.drawn = drawn
    }

    private func source(_ name: String) -> LoomImageSource {
        if let drawn, drawn.handles(name) { return drawn }
        return base
    }

    func handles(_ name: String) -> Bool {
        source(name).handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        source(name).appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).loadImage(name, size: size, scale: scale, options: options, update: Self.traced(update))
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).loadImage(name, size: size, scale: scale, update: Self.traced(update))
    }

    private static func traced(_ update: @escaping (CGImage?, Bool) -> Void) -> (CGImage?, Bool) -> Void {
        guard NewsFeedTrace.enabled else { return update }
        return { image, animated in
            NewsFeedTrace.section("image.update") { update(image, animated) }
        }
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        base.inlineMedia(id, size: size, tint: tint)
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        source(name).drawsRowThumbInWindowSpace(name)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        source(name).imageSize(name, scale: scale)
    }

    func contentIdentity(_ name: String) -> String {
        source(name).contentIdentity(name)
    }
}

final class NewsDrawnPostRegistration {
    private static let lock = NSLock()
    private static var counter = 0

    let spans: Value
    private let id: String
    private let registry: LoomHostText

    private static func nextId() -> String {
        lock.lock()
        counter += 1
        let number = counter
        lock.unlock()
        return "news/\(number)"
    }

    init(_ text: LoomHostTextLayout, registry: LoomHostText) {
        id = NewsDrawnPostRegistration.nextId()
        self.registry = registry
        let generation = registry.register(id, text)
        spans = LoomHostText.spans(id: id, generation: generation, text: text.string as String)
    }

    deinit {
        registry.unregister(id)
    }
}

final class NewsPostContentCache {
    static let slowContent: CFTimeInterval = 0.004

    static func translated(_ message: Message, to language: String?) -> Message {
        guard let language, let translation = message.attributes.first(where: { ($0 as? TranslationMessageAttribute)?.toLang == language }) as? TranslationMessageAttribute, !translation.text.isEmpty else {
            return message
        }
        let attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [TextEntitiesMessageAttribute(entities: translation.entities)]
        return message.withUpdatedText(translation.text).withUpdatedAttributes(attributes)
    }

    private final class Entry: NSObject {
        let post: NewsPost
        let appearance = appAppearance
        let column: CGFloat
        let fontSize: CGFloat
        let body: NewsNativePostContent?
        let preview: NewsNativePostContent?

        init(post: NewsPost, column: CGFloat, fontSize: CGFloat, body: NewsNativePostContent?, preview: NewsNativePostContent?) {
            self.post = post
            self.column = column
            self.fontSize = fontSize
            self.body = body
            self.preview = preview
        }

        func matches(_ other: NewsPost, column: CGFloat, fontSize: CGFloat) -> Bool {
            post.message === other.message && self.column == column && self.fontSize == fontSize && appearance == appAppearance
                && post.recommendations == other.recommendations && post.surface == other.surface && post.translateTo == other.translateTo
                && post.albumMessages.elementsEqual(other.albumMessages, by: ===)
        }
    }

    static let hostTextLimit = 400
    static let hostTextByteLimit = 8 * 1024 * 1024

    private let entriesLock = NSLock()
    private let entries = NSMapTable<NSString, Entry>.strongToWeakObjects()
    let hostText = LoomHostText(limit: NewsPostContentCache.hostTextLimit, costLimit: NewsPostContentCache.hostTextByteLimit)

    private func registered(_ content: NewsNativePostContent?) -> NewsNativePostContent? {
        guard var content else { return nil }
        if let drawn = content.drawn {
            content.registration = NewsDrawnPostRegistration(drawn.text, registry: hostText)
        }
        if let preview = content.drawnPreview {
            content.previewRegistration = NewsDrawnPreviewRegistration(preview, registry: hostText)
        }
        return content
    }

    private let service: any NewsFeedService

    init(service: any NewsFeedService) {
        self.service = service
    }

    func content(context: any AccountContextProtocol, post: NewsPost, column: CGFloat, fontSize: CGFloat) -> (body: NewsNativePostContent?, preview: NewsNativePostContent?, owner: AnyObject?) {
        let key = post.identity as NSString
        entriesLock.lock()
        let cached = entries.object(forKey: key)
        entriesLock.unlock()
        if let entry = cached, entry.matches(post, column: column, fontSize: fontSize) {
            return (entry.body, entry.preview, entry)
        }
        let pages = post.message.media.filter { $0 is TelegramMediaWebpage }
        let message = NewsPostContentCache.bodyMessage(NewsPostContentCache.translated(post.message, to: post.translateTo))
        let report: (MessageId, EngineFeedAction) -> Void = { [service = self.service] id, action in
            post.report(action, service: service, messageId: id)
        }
        let openPeer: (PeerId, MessageId?) -> Void = { [service = self.service] peerId, target in
            let origin = post.message.id
            let destination = NewsEmbeddedPostDestination(
                peerId: peerId, messageId: target, origin: origin, recommendation: post.recommendation(for: origin)
            )
            switch destination {
            case let .post(id, recommendation):
                AppActions.perform(.newsOpenMessage, context, (id, recommendation, peerId == origin.peerId ? post.translationVisit : nil))
            case let .channel(id, recommendation, reportOpen):
                if reportOpen {
                    post.report(.openChannel, service: service, messageId: origin)
                }
                AppActions.perform(.newsOpenPeer, context, (id, recommendation, peerId == origin.peerId ? post.translationVisit : nil))
            }
        }
        let bodyStarted = ProcessInfo.processInfo.systemUptime
        let body = NewsFeedTrace.section("content") { registered(AppActions.perform(.newsMakePostContent, context, (message, column, fontSize, report, openPeer)) ?? nil) }
        let previewStarted = ProcessInfo.processInfo.systemUptime
        let preview = pages.isEmpty ? nil : registered(AppActions.perform(.newsMakePostContent, context, (post.message.withUpdatedText("").withUpdatedMedia(pages).withUpdatedAttributes(Self.bodyAttributes(post.message.attributes)), column, fontSize, report, openPeer)) ?? nil)
        let previewEnded = ProcessInfo.processInfo.systemUptime
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("content \(post.identity) main \(Thread.isMainThread) drawn \(body?.drawn != nil) total \(NewsFeedTrace.ms(from: bodyStarted, to: previewEnded, digits: 2)) ms body \(NewsFeedTrace.ms(from: bodyStarted, to: previewStarted, digits: 2)) ms [\(body?.timings ?? "")] preview \(NewsFeedTrace.ms(from: previewStarted, to: previewEnded, digits: 2)) ms previewDrawn \(preview?.drawnPreview != nil) {\(preview?.timings ?? "")}\(previewEnded - bodyStarted > NewsPostContentCache.slowContent ? " slow" : "") text \(message.text.count) entities \(message.textEntitiesAttribute?.entities.count ?? 0) media \(post.message.media.map { String(describing: type(of: $0)) }.joined(separator: ","))")
        }
        let entry = Entry(post: post, column: column, fontSize: fontSize, body: body, preview: preview)
        entriesLock.lock()
        entries.setObject(entry, forKey: key)
        entriesLock.unlock()
        return (body, preview, entry)
    }

    static func bodyMessage(_ message: Message) -> Message {
        message.withUpdatedMedia([]).withUpdatedAttributes(bodyAttributes(message.attributes))
    }

    static func bodyAttributes(_ attributes: [MessageAttribute]) -> [MessageAttribute] {
        attributes.compactMap { attribute -> MessageAttribute? in
            if let entities = attribute as? TextEntitiesMessageAttribute {
                return TextEntitiesMessageAttribute(entities: entities.entities.filter { drawsInBody($0.type) })
            }
            if attribute is RestrictedContentMessageAttribute || attribute is EditedMessageAttribute || attribute is WebpagePreviewMessageAttribute {
                return attribute
            }
            return nil
        }
    }

    static func drawsInBody(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .CustomEmoji, .Custom, .Unknown:
            return false
        default:
            return true
        }
    }
}

enum NewsEmbeddedPostDestination: Equatable {
    case post(MessageId, EngineFeedRecommendation?)
    case channel(PeerId, EngineFeedRecommendation?, reportOpen: Bool)

    init(peerId: PeerId, messageId: MessageId?, origin: MessageId, recommendation: EngineFeedRecommendation?) {
        let sameChannel = peerId == origin.peerId
        let visit = sameChannel ? recommendation : nil
        if let messageId {
            self = .post(messageId, visit)
        } else {
            self = .channel(peerId, visit, reportOpen: sameChannel)
        }
    }
}

struct NewsExpandedPostLayout {
    private let contentOwner: AnyObject?
    let body: NewsNativePostContent?
    let preview: NewsNativePostContent?
    let columnWidth: CGFloat
    let bodyFrame: CGRect
    let previewFrame: CGRect
    let galleryY: CGFloat
    let galleryItems: [CGRect]
    let gallerySize: CGSize
    let files: [NewsPostFile]
    let filesY: CGFloat
    let height: CGFloat
    let fullHeight: CGFloat
    let fullTailStart: CGFloat
    let hasMore: Bool
    let reactions: NewsPostReactionsLayout?
    let reactionsY: CGFloat
    let isGrid: Bool
    let actionsY: CGFloat?
    let moreInline: CGPoint?

    static let readerFontSize: CGFloat = 15
    private static let cachedMoreInline = Atomic<(title: String, width: CGFloat)?>(value: nil)

    static var moreInlineWidth: CGFloat {
        let title = "… " + L.news.expandedPostViewShowMore
        if let cached = cachedMoreInline.with({ $0 }), cached.title == title {
            return cached.width
        }
        let width = ceil(LoomCoreTextBackend.Label(title, font: .normal(readerFontSize)).layout(width: 400, lineLimit: 1, alignment: .natural)?.size.width ?? 90) + 4
        _ = cachedMoreInline.swap((title, width))
        return width
    }
    static let nameFontSize: CGFloat = 15
    static let nameHeight: CGFloat = ceil(LoomCoreTextBackend.Label("Wg", font: .semibold(nameFontSize)).layout(width: 1000, lineLimit: 1, alignment: .natural)?.size.height ?? 18)

    init(context: any AccountContextProtocol, post: NewsPost, width: CGFloat, cache: NewsPostContentCache) {
        let column = max(30, min(660, width - 74))
        columnWidth = column
        let gallery = post.galleryItems
        let reader = post.locksDisplayMode
        let content = cache.content(context: context, post: post, column: column, fontSize: reader ? NewsExpandedPostLayout.readerFontSize : theme.fontSize)
        body = content.body
        preview = content.preview
        contentOwner = content.owner
        let collapsedHeight = reader ? body?.shortCollapsedHeight : body?.collapsedHeight
        hasMore = collapsedHeight != nil && !post.isTextExpanded
        let bodyHeight = hasMore ? collapsedHeight ?? 0 : body?.size.height ?? 0

        moreInline = reader && hasMore ? body?.shortCollapsedLineEnd.flatMap { $0.x + 4 + NewsExpandedPostLayout.moreInlineWidth <= column ? $0 : nil } : nil
        let dimensions = gallery.map { _, media -> CGSize in
            if let image = media as? TelegramMediaImage { return largestImageRepresentation(image.representations)?.dimensions.size ?? CGSize(width: 1, height: 1) }
            return (media as? TelegramMediaFile)?.dimensions?.size ?? CGSize(width: 1, height: 1)
        }
        files = NewsPostFile.items(post)
        reactions = reader ? NewsPostReactionsLayout(message: post.message, width: column) : nil
        let measured = NewsRowMeasurement.expandedGeometry(header: Self.nameHeight, body: bodyHeight, fullBody: body?.size.height,
                                                          preview: preview?.size.height, media: dimensions, column: column, files: files.count,
                                                          reactions: reactions?.height, reader: reader, more: hasMore, inline: moreInline != nil)
        let tiles = measured.gallery
        isGrid = tiles.isGrid
        galleryItems = tiles.tiles
        gallerySize = CGSize(width: isGrid ? tiles.width : max(width, tiles.width + 74), height: tiles.height)
        bodyFrame = CGRect(x: 60, y: measured.bodyY, width: column, height: bodyHeight)
        previewFrame = CGRect(x: 60, y: measured.previewY, width: column, height: preview?.size.height ?? 0)
        galleryY = measured.galleryY
        filesY = measured.filesY
        reactionsY = measured.reactionsY
        actionsY = measured.actionsY
        height = measured.height
        fullTailStart = measured.fullTail
        fullHeight = measured.fullHeight
    }
}

final class NewsPostSlotControl: LoomHostProvider {
    private let content: NewsNativePostContent
    private let makeView: () -> LoomHost
    lazy var nativeHost = claim(makeView())
    private var owner: AnyObject?
    private lazy var nativeFrame = view.frame
    private var viewport = CGRect.zero
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }
    var drawsOutsideFrame: Bool { true }

    init(_ content: NewsNativePostContent, makeView: @escaping () -> LoomHost) {
        (self.content, self.makeView) = (content, makeView)
    }

    private func claim(_ made: LoomHost) -> LoomHost {
        owner = content.claimOwner(made)
        return made
    }

    func frame(for rect: CGRect) -> CGRect {
        viewport = rect
        return nativeFrame.offsetBy(dx: rect.minX, dy: rect.minY)
    }

    func openLink(atWindowPoint point: CGPoint, in window: PlatformWindow) -> Bool {
        guard view.window === window, !view.isHiddenOrHasHiddenAncestor, let parent = view.superview else { return false }
        let location = parent.convert(point, from: nil)
        guard viewport.contains(location), let hit = view.hitTest(location) else { return false }
        return content.openLink(hit, point)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

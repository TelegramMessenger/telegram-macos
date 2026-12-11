import LoomCore
import LoomUI
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramMediaUtils
import Localization

public struct NewsNativePostContent {
    public let key: String
    public let size: CGSize
    public let textOrigin: CGPoint
    public let fontSize: CGFloat
    public let collapsedHeight: CGFloat?
    public let shortCollapsedHeight: CGFloat?
    public let shortCollapsedLineEnd: CGPoint?
    public let makeView: () -> NSView
    public var timings = ""
    public var drawn: NewsDrawnPostBody?
    var registration: NewsDrawnPostRegistration?
    public var drawnPreview: NewsDrawnPostPreview?
    var previewRegistration: NewsDrawnPreviewRegistration?

    public init(key: String, size: CGSize, textOrigin: CGPoint, fontSize: CGFloat, collapsedHeight: CGFloat?, shortCollapsedHeight: CGFloat? = nil, shortCollapsedLineEnd: CGPoint? = nil, makeView: @escaping () -> NSView) {
        self.key = key
        self.size = size
        self.textOrigin = textOrigin
        self.fontSize = fontSize
        self.collapsedHeight = collapsedHeight
        self.shortCollapsedHeight = shortCollapsedHeight
        self.shortCollapsedLineEnd = shortCollapsedLineEnd
        self.makeView = makeView
    }
}

public struct NewsDrawnPostBody {
    public let text: LoomHostTextLayout
    public let openLink: (String) -> Bool

    public init(text: LoomHostTextLayout, openLink: @escaping (String) -> Bool) {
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
    private let ids: [String]
    private let registry: LoomHostText

    init(_ preview: NewsDrawnPostPreview, registry: LoomHostText) {
        self.registry = registry
        var ids: [String] = []
        var parts: [Value] = []
        for part in preview.parts {
            let id = NewsDrawnPostRegistration.nextId()
            let generation = registry.register(id, part.text)
            ids.append(id)
            parts.append(.record(LoomRecord(["s": LoomHostText.spans(id: id, generation: generation, text: part.text.string as String),
                                             "x": .double(Double(part.origin.x)), "y": .double(Double(part.origin.y))])))
        }
        self.ids = ids
        self.parts = .list(parts)
    }

    deinit {
        for id in ids {
            registry.unregister(id)
        }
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

    static func nextId() -> String {
        lock.lock()
        counter += 1
        let number = counter
        lock.unlock()
        return "news/\(number)"
    }

    init(_ drawn: NewsDrawnPostBody, registry: LoomHostText) {
        id = NewsDrawnPostRegistration.nextId()
        self.registry = registry
        let generation = registry.register(id, drawn.text)
        spans = LoomHostText.spans(id: id, generation: generation, text: drawn.text.string as String)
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
        let message: Message
        let album: [Message]
        let appearance: Appearance
        let column: CGFloat
        let fontSize: CGFloat
        let recommendations: [EngineFeedRecommendation]
        let surface: EngineFeedSurface
        let translateTo: String?
        let body: NewsNativePostContent?
        let preview: NewsNativePostContent?

        init(post: NewsPost, column: CGFloat, fontSize: CGFloat, body: NewsNativePostContent?, preview: NewsNativePostContent?) {
            message = post.message
            translateTo = post.translateTo
            album = post.albumMessages
            appearance = appAppearance
            self.column = column
            self.fontSize = fontSize
            self.recommendations = post.recommendations
            self.surface = post.surface
            self.body = body
            self.preview = preview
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
            content.registration = NewsDrawnPostRegistration(drawn, registry: hostText)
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
        if let entry = cached, entry.message === post.message, entry.column == column, entry.fontSize == fontSize, entry.appearance == appAppearance, entry.recommendations == post.recommendations, entry.surface == post.surface, entry.translateTo == post.translateTo, entry.album.count == post.albumMessages.count, zip(entry.album, post.albumMessages).allSatisfy({ $0 === $1 }) {
            return (entry.body, entry.preview, entry)
        }
        let gallery = post.galleryItems
        let remaining = post.message.media.filter { media in !gallery.contains(where: { $0.1.isEqual(to: media) }) }
        let pages = remaining.filter { $0 is TelegramMediaWebpage }
        let attributes = NewsPostContentCache.bodyAttributes(post.message.attributes)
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
                AppActions.perform(.newsOpenMessage, context, (id, recommendation))
            case let .channel(id, recommendation, reportOpen):
                if reportOpen {
                    post.report(.openChannel, service: service, messageId: origin)
                }
                AppActions.perform(.newsOpenPeer, context, (id, recommendation))
            }
        }
        let bodyStarted = CACurrentMediaTime()
        let body = NewsFeedTrace.section("content") { registered(AppActions.perform(.newsMakePostContent, context, (message, column, fontSize, report, openPeer)) ?? nil) }
        let previewStarted = CACurrentMediaTime()
        let preview = pages.isEmpty ? nil : registered(AppActions.perform(.newsMakePostContent, context, (post.message.withUpdatedText("").withUpdatedMedia(pages).withUpdatedAttributes(attributes), column, fontSize, report, openPeer)) ?? nil)
        let previewEnded = CACurrentMediaTime()
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("content \(post.identity) main \(Thread.isMainThread) drawn \(body?.drawn != nil) total \(String(format: "%.2f", (previewEnded - bodyStarted) * 1000)) ms body \(String(format: "%.2f", (previewStarted - bodyStarted) * 1000)) ms [\(body?.timings ?? "")] preview \(String(format: "%.2f", (previewEnded - previewStarted) * 1000)) ms previewDrawn \(preview?.drawnPreview != nil) {\(preview?.timings ?? "")}\(previewEnded - bodyStarted > NewsPostContentCache.slowContent ? " slow" : "") text \(message.text.count) entities \(message.textEntitiesAttribute?.entities.count ?? 0) media \(post.message.media.map { String(describing: type(of: $0)) }.joined(separator: ","))")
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
    let galleryFrame: CGRect
    let galleryItems: [CGRect]
    let gallerySize: CGSize
    let files: [NewsPostFile]
    let filesFrame: CGRect
    let height: CGFloat
    let fullHeight: CGFloat
    let fullTailStart: CGFloat
    let hasMore: Bool
    let reactions: NewsPostReactionsLayout?
    let reactionsY: CGFloat
    let isGrid: Bool
    let actionsY: CGFloat?
    let moreInline: CGPoint?

    static let padding: CGFloat = 12
    static let readerFontSize: CGFloat = 15
    static let bodyHeadroom: CGFloat = 4
    private static let moreInlineLock = NSLock()
    private static var cachedMoreInline: (title: String, width: CGFloat)?

    static var moreInlineTitle: String { "… " + L.news.expandedPostViewShowMore }
    static var moreInlineWidth: CGFloat {
        let title = moreInlineTitle
        moreInlineLock.lock()
        if let cached = cachedMoreInline, cached.title == title {
            moreInlineLock.unlock()
            return cached.width
        }
        moreInlineLock.unlock()
        let width = ceil(TextSystem.shapeAttributedText(.initialize(string: title, font: .normal(readerFontSize)), maxWidth: 400, alignment: .natural, lineLimit: 1)?.size.width ?? 90) + 4
        moreInlineLock.lock()
        cachedMoreInline = (title, width)
        moreInlineLock.unlock()
        return width
    }
    static let actionsHeight: CGFloat = 30
    static let readerBottomPadding: CGFloat = 6
    static let spacing: CGFloat = 6
    static let moreHeight: CGFloat = 22
    static let nameFontSize: CGFloat = 15
    static let nameHeight: CGFloat = ceil(TextSystem.shapeAttributedText(.initialize(string: "Wg", font: .semibold(nameFontSize)), maxWidth: 1000, alignment: .natural, lineLimit: 1)?.size.height ?? 18)

    init(context: any AccountContextProtocol, post: NewsPost, width: CGFloat, cache: NewsPostContentCache) {
        let column = max(30, min(660, width - 74))
        columnWidth = column
        let gallery = post.galleryItems
        let reader = post.locksDisplayMode
        let content = cache.content(context: context, post: post, column: column, fontSize: reader ? NewsExpandedPostLayout.readerFontSize : theme.fontSize)
        body = content.body
        preview = content.preview
        contentOwner = content.owner
        let collapsedHeight = post.locksDisplayMode ? body?.shortCollapsedHeight : body?.collapsedHeight
        hasMore = collapsedHeight != nil && !post.isTextExpanded
        let bodyHeight = hasMore ? collapsedHeight ?? 0 : body?.size.height ?? 0
        let headerBottom = NewsExpandedPostLayout.padding + NewsExpandedPostLayout.nameHeight
        let bodyTop = headerBottom - NewsExpandedPostLayout.bodyHeadroom
        bodyFrame = CGRect(x: 60, y: bodyTop, width: column, height: bodyHeight)
        var bottom = body == nil ? headerBottom : bodyFrame.maxY
        var placed = body != nil
        let inlineMore = reader && hasMore ? body?.shortCollapsedLineEnd.flatMap { $0.x + 4 + NewsExpandedPostLayout.moreInlineWidth <= column ? $0 : nil } : nil
        moreInline = inlineMore
        if hasMore {
            bottom = bodyFrame.maxY + (inlineMore != nil ? 0 : NewsExpandedPostLayout.moreHeight)
        }
        let previewY = preview == nil || !placed ? bottom : bottom + NewsExpandedPostLayout.spacing
        previewFrame = CGRect(x: 60, y: previewY, width: column, height: preview?.size.height ?? 0)
        if preview != nil {
            bottom = previewFrame.maxY
            placed = true
        }
        let dimensions = gallery.map { _, media -> CGSize in
            if let image = media as? TelegramMediaImage { return largestImageRepresentation(image.representations)?.dimensions.size ?? CGSize(width: 1, height: 1) }
            return (media as? TelegramMediaFile)?.dimensions?.size ?? CGSize(width: 1, height: 1)
        }
        let grid = reader ? NewsGalleryGeometry.grid(dimensions: dimensions, columnWidth: column) : nil
        let geometry = grid ?? NewsGalleryGeometry.layout(dimensions: dimensions, columnWidth: column)
        isGrid = grid != nil
        galleryItems = geometry.frames.map { $0.offsetBy(dx: 60, dy: 0) }
        gallerySize = grid != nil ? geometry.size : CGSize(width: max(width, geometry.size.width + 74), height: geometry.size.height)
        galleryFrame = CGRect(x: 0, y: bottom + (galleryItems.isEmpty || !placed ? 0 : NewsExpandedPostLayout.spacing), width: width, height: gallerySize.height)
        if !galleryItems.isEmpty {
            bottom = galleryFrame.maxY
            placed = true
        }
        files = NewsPostFile.items(post)
        filesFrame = CGRect(x: 60, y: bottom + (files.isEmpty || !placed ? 0 : NewsExpandedPostLayout.spacing), width: column, height: NewsPostFile.blockHeight(files.count))
        if !files.isEmpty {
            bottom = filesFrame.maxY
            placed = true
        }
        if reader, let reactions = NewsPostReactionsLayout(message: post.message, width: column) {
            self.reactions = reactions
            reactionsY = bottom + (placed ? NewsPostReactionsLayout.topSpacing : 0)
            bottom = reactionsY + reactions.height
            placed = true
        } else {
            self.reactions = nil
            reactionsY = 0
        }
        if reader {
            let actionsY = bottom + (placed ? 4 : 0)
            self.actionsY = actionsY
            bottom = actionsY + NewsExpandedPostLayout.actionsHeight
            height = max(48, bottom) + NewsExpandedPostLayout.readerBottomPadding
        } else {
            actionsY = nil
            height = max(48, bottom) + NewsExpandedPostLayout.padding
        }
        let fullBodyHeight = body?.size.height ?? 0
        fullTailStart = bodyTop + fullBodyHeight + (preview == nil ? 0 : 6)
        if body == nil && preview == nil && galleryItems.isEmpty && files.isEmpty {
            fullHeight = 0
        } else {
            fullHeight = max(48, fullTailStart + previewFrame.height + (galleryItems.isEmpty ? 0 : 6) + gallerySize.height + (files.isEmpty ? 0 : 6 + filesFrame.height)) + 12
        }
    }
}

final class NewsNativePostSlot: View {
    private var key: String?
    private var recommendation: EngineFeedRecommendation?
    private var surface: EngineFeedSurface?
    private var nativeView: NSView?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = true
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    func openLink(atWindowPoint point: NSPoint) -> Bool {
        guard let superview, bounds.contains(convert(point, from: nil)),
              let text = hitTest(superview.convert(point, from: nil)) as? TextView,
              let layout = text.textLayout, let (link, _, _, _) = layout.link(at: text.convert(point, from: nil)) else { return false }
        layout.interactions.processURL(link)
        return true
    }

    func update(_ content: NewsNativePostContent?, recommendation: EngineFeedRecommendation?, surface: EngineFeedSurface) {
        guard key != content?.key || self.recommendation != recommendation || self.surface != surface else { return }
        self.recommendation = recommendation
        self.surface = surface
        nativeView?.removeFromSuperview()
        nativeView = nil
        key = content?.key
        if let content {
            let view = content.makeView()
            nativeView = view
            addSubview(view)
            view.layoutSubtreeIfNeeded()
        }
    }
}

final class NewsPostSlotControl: LoomNativeControl {
    private let slot = NewsNativePostSlot(frame: .zero)
    private weak var rows: NewsFeedRows?

    var view: NSView { slot }

    var followsAncestorOpacity: Bool { true }

    var followsAncestorMotion: Bool { true }

    init(rows: NewsFeedRows) {
        self.rows = rows
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let content = rows?.slotContent(element.style.image) else { return }
        slot.update(content.content, recommendation: content.recommendation, surface: content.surface)
    }
}

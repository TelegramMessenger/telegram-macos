import Localization
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramMediaUtils

public struct NewsNativePostContent {
    public let key: String
    public let size: CGSize
    public let textOrigin: CGPoint
    public let fontSize: CGFloat
    public let collapsedHeight: CGFloat?
    public let canRevealText: Bool
    public let makeView: () -> NSView

    public init(key: String, size: CGSize, textOrigin: CGPoint, fontSize: CGFloat, collapsedHeight: CGFloat?, canRevealText: Bool, makeView: @escaping () -> NSView) {
        self.key = key
        self.size = size
        self.textOrigin = textOrigin
        self.fontSize = fontSize
        self.collapsedHeight = collapsedHeight
        self.canRevealText = canRevealText
        self.makeView = makeView
    }
}

final class NewsPostContentCache {
    private final class Entry: NSObject {
        let message: Message
        let album: [Message]
        let appearance: Appearance
        let column: CGFloat
        let recommendations: [EngineFeedRecommendation]
        let surface: EngineFeedSurface
        let body: NewsNativePostContent?
        let preview: NewsNativePostContent?

        init(post: NewsPost, column: CGFloat, body: NewsNativePostContent?, preview: NewsNativePostContent?) {
            message = post.message
            album = post.albumMessages
            appearance = appAppearance
            self.column = column
            self.recommendations = post.recommendations
            self.surface = post.surface
            self.body = body
            self.preview = preview
        }
    }

    private let entries = NSCache<NSString, Entry>()

    private let service: any NewsFeedService

    init(service: any NewsFeedService) {
        self.service = service
        self.entries.countLimit = 256
    }

    func content(context: any AccountContextProtocol, post: NewsPost, column: CGFloat) -> (NewsNativePostContent?, NewsNativePostContent?) {
        let key = post.identity as NSString
        if let entry = entries.object(forKey: key), entry.message === post.message, entry.column == column, entry.appearance == appAppearance, entry.recommendations == post.recommendations, entry.surface == post.surface, entry.album.count == post.albumMessages.count, zip(entry.album, post.albumMessages).allSatisfy({ $0 === $1 }) {
            return (entry.body, entry.preview)
        }
        let gallery = post.galleryItems
        let remaining = post.message.media.filter { media in !gallery.contains(where: { $0.1.isEqual(to: media) }) }
        let pages = remaining.filter { $0 is TelegramMediaWebpage }
        let attributes = post.message.attributes.filter { !($0 is ReactionsMessageAttribute) && !($0 is ReplyThreadMessageAttribute) }
        let message = post.message.withUpdatedMedia(remaining.filter { !($0 is TelegramMediaWebpage) }).withUpdatedAttributes(attributes)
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
                NewsHooks.shared.openMessage(context, id, recommendation)
            case let .channel(id, recommendation, reportOpen):
                if reportOpen {
                    post.report(.openChannel, service: service, messageId: origin)
                }
                NewsHooks.shared.openPeer(context, id, recommendation)
            }
        }
        let body = NewsHooks.shared.makePostContent(context, message, column, report, openPeer)
        let preview = pages.isEmpty ? nil : NewsHooks.shared.makePostContent(context, post.message.withUpdatedText("").withUpdatedMedia(pages).withUpdatedAttributes(attributes), column, report, openPeer)
        entries.setObject(Entry(post: post, column: column, body: body, preview: preview), forKey: key)
        return (body, preview)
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
    let body: NewsNativePostContent?
    let preview: NewsNativePostContent?
    let columnX: CGFloat = 60
    let columnWidth: CGFloat
    let bodyFrame: CGRect
    let moreFrame: CGRect
    let previewFrame: CGRect
    let galleryFrame: CGRect
    let galleryItems: [CGRect]
    let gallerySize: CGSize
    let height: CGFloat
    let fullHeight: CGFloat
    let fullTailStart: CGFloat
    let hasMore: Bool

    init(context: any AccountContextProtocol, post: NewsPost, width: CGFloat, cache: NewsPostContentCache) {
        let column = max(30, min(660, width - 74))
        columnWidth = column
        let gallery = post.galleryItems
        let content = cache.content(context: context, post: post, column: column)
        body = content.0
        preview = content.1
        hasMore = body?.collapsedHeight != nil && !post.isTextExpanded
        let bodyHeight = hasMore ? body?.collapsedHeight ?? 0 : body?.size.height ?? 0
        bodyFrame = CGRect(x: 60, y: 34, width: column, height: bodyHeight)
        moreFrame = CGRect(x: 60, y: bodyFrame.maxY + 2, width: 100, height: hasMore ? 22 : 0)
        let previewY = hasMore ? moreFrame.maxY + 6 : bodyFrame.maxY + (preview == nil ? 0 : 6)
        previewFrame = CGRect(x: 60, y: previewY, width: column, height: preview?.size.height ?? 0)
        let dimensions = gallery.map { _, media -> CGSize in
            if let image = media as? TelegramMediaImage { return largestImageRepresentation(image.representations)?.dimensions.size ?? CGSize(width: 1, height: 1) }
            return (media as? TelegramMediaFile)?.dimensions?.size ?? CGSize(width: 1, height: 1)
        }
        let geometry = NewsGalleryGeometry.layout(dimensions: dimensions, columnWidth: column)
        galleryItems = geometry.frames.map { $0.offsetBy(dx: 60, dy: 0) }
        gallerySize = CGSize(width: max(width, geometry.size.width + 74), height: geometry.size.height)
        galleryFrame = CGRect(x: 0, y: previewFrame.maxY + (galleryItems.isEmpty ? 0 : 6), width: width, height: gallerySize.height)
        height = max(48, galleryFrame.maxY) + 12
        let fullBodyHeight = body?.size.height ?? 0
        fullTailStart = 34 + fullBodyHeight + (preview == nil ? 0 : 6)
        if body == nil && preview == nil && galleryItems.isEmpty {
            fullHeight = 0
        } else {
            fullHeight = max(48, fullTailStart + previewFrame.height + (galleryItems.isEmpty ? 0 : 6) + gallerySize.height) + 12
        }
    }
}

final class NewsNativePostSlot: NewsMorphSurface {
    private var key: String?
    private var recommendation: EngineFeedRecommendation?
    private var surface: EngineFeedSurface?
    private var nativeView: NSView?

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
            clippingView.addSubview(view)
            view.layoutSubtreeIfNeeded()
        }
    }
}

final class NewsExpandedPostView: View {
    private let body = NewsNativePostSlot(frame: .zero)
    private let preview = NewsNativePostSlot(frame: .zero)
    private let moreClip = NewsMorphSurface(frame: .zero)
    private let more = TextButton()
    let gallery = NewsGalleryScrollView()
    private let canvas = View()
    private(set) var tiles: [NewsThumbnailView] = []
    private var mediaKeys: [String] = []
    private var tileSurfaces: [NewsMorphSurface?] = []
    private(set) var layoutModel: NewsExpandedPostLayout?
    var expand: () -> Void = {}
    var galleryScrolled: () -> Void = {}
    private var scrollObserver: NSObjectProtocol?
    private var hasLaidOut = false

    required init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer?.masksToBounds = false
        for view in [body, preview, moreClip] { view.backgroundColor = .clear; addSubview(view) }
        moreClip.clippingView.addSubview(more)
        more.set(text: strings().newsExpandedPostViewShowMore, for: .Normal)
        more.set(font: .medium(.text), for: .Normal)
        more.set(handler: { [weak self] _ in self?.expand() }, for: .Click)
        gallery.wantsLayer = true
        gallery.drawsBackground = false
        gallery.hasHorizontalScroller = false
        gallery.hasVerticalScroller = false
        gallery.horizontalScrollElasticity = .allowed
        gallery.verticalScrollElasticity = .none
        gallery.contentView.drawsBackground = false
        gallery.contentView.copiesOnScroll = false
        gallery.contentView.postsBoundsChangedNotifications = true
        canvas.backgroundColor = .clear
        canvas.layer?.masksToBounds = false
        gallery.documentView = canvas
        addSubview(gallery)
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: gallery.contentView, queue: .main) { [weak self] _ in self?.galleryScrolled() }
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) } }

    var textOrigin: CGPoint {
        guard let model = layoutModel else { return .zero }
        return CGPoint(x: model.bodyFrame.minX + (model.body?.textOrigin.x ?? 0), y: model.bodyFrame.minY + (model.body?.textOrigin.y ?? 0))
    }

    var firstGalleryFrame: CGRect? {
        guard let tile = tiles.first, !tile.isHidden else { return nil }
        return convert(tile.bounds, from: tile)
    }

    var firstPicture: CGImage? { tiles.first?.picture }
    var galleryOffset: CGFloat { gallery.contentView.bounds.minX }
    var firstMediaKey: String? { mediaKeys.first }
    var morphBlurViews: [NSView] { [body, preview, moreClip] + tileSurfaces.compactMap { $0 } }

    func update(item: NewsPostRowItem, animated: Bool) {
        guard let model = item.expandedLayout else { return }
        let moves = animated && hasLaidOut
        layoutModel = model
        let recommendation = item.post.recommendation(for: item.post.message.id)
        body.update(model.body, recommendation: recommendation, surface: item.post.surface)
        preview.update(model.preview, recommendation: recommendation, surface: item.post.surface)
        NewsMorphMotion.frame(body, from: nil, to: model.bodyFrame, animated: moves)
        NewsMorphMotion.frame(preview, from: nil, to: model.previewFrame, animated: moves)
        body.updateSurface(canvasHeight: model.body?.size.height ?? 0, animated: moves)
        preview.updateSurface(canvasHeight: model.preview?.size.height ?? 0, animated: moves)
        let edge = model.bodyFrame.maxY
        NewsMorphMotion.frame(moreClip, from: nil, to: CGRect(x: model.moreFrame.minX, y: edge, width: model.moreFrame.width, height: model.hasMore ? 26 : 0), animated: moves)
        more.frame = CGRect(x: 0, y: 2, width: ceil(more.textSize.width), height: 22)
        moreClip.updateSurface(canvasHeight: 26, animated: moves)
        moreClip.isHidden = !model.hasMore
        more.set(color: theme.colors.accent, for: .Normal)
        more.userInteractionEnabled = model.hasMore
        let media = item.post.galleryItems
        let keys = media.map { "\($0.0.id.peerId.toInt64())_\($0.0.id.id)_\($0.1.id?.id ?? 0)" }
        if keys != mediaKeys {
            canvas.subviews.forEach { $0.removeFromSuperview() }
            tiles = media.map { _ in NewsThumbnailView(frame: .zero) }
            tileSurfaces = media.indices.map { $0 == 0 ? nil : NewsMorphSurface(frame: .zero) }
            for (index, tile) in tiles.enumerated() {
                if let surface = tileSurfaces[index] {
                    canvas.addSubview(surface)
                    surface.clippingView.addSubview(tile)
                } else { canvas.addSubview(tile) }
            }
            mediaKeys = keys
        }
        NewsMorphMotion.frame(gallery, from: nil, to: model.galleryFrame, animated: moves)
        canvas.frame = CGRect(origin: .zero, size: model.gallerySize)
        for (index, tile) in tiles.enumerated() {
            tile.removeAllHandlers()
            tile.set(handler: { [weak item, weak tile] _ in
                guard let item, let tile else { return }
                let (message, selectedMedia) = media[index]
                let eventTime = Int32(clamping: Int64(Date().timeIntervalSince1970))
                let post = item.post
                let service = item.arguments.service
                NewsHooks.shared.openGallery(item.context, media.map { $0.1 }, message, index, tile) { durationMs in
                    if let kind = EngineFeedMediaKind(media: selectedMedia) {
                        post.report(.openMedia(kind), service: service, messageId: message.id, durationMs: durationMs, eventTime: eventTime)
                    }
                }
            }, for: .Click)
            if let surface = tileSurfaces[index] {
                surface.frame = model.galleryItems[index]
                surface.updateSurface(canvasHeight: surface.frame.height, animated: false)
                tile.frame = CGRect(origin: .zero, size: surface.frame.size)
            } else { tile.frame = model.galleryItems[index] }
            tile.update(context: item.context, message: media[index].0, media: media[index].1, size: tile.bounds.size)
            tile.layer?.cornerRadius = 8
        }
        gallery.isHidden = tiles.isEmpty
        hasLaidOut = true
    }

    func morphFirstPicture(from frame: CGRect, picture: CGImage?, cornerRadius: CGFloat, labelFrame: CGRect?, in host: NSView, animated: Bool) {
        guard let tile = tiles.first else { return }
        tile.isHidden = false
        if tile.picture == nil { tile.borrow(picture, untilLanding: false) }
        let start = canvas.convert(frame, from: host)
        let target = tile.frame
        NewsMorphMotion.frame(tile, from: start, to: target, animated: animated)
        tile.layer?.add(NewsMorphMotion.spring("cornerRadius", from: cornerRadius, to: 8), forKey: "newsMorphRadius")
        if let labelFrame, let label = tile.videoLabel { NewsMorphMotion.frame(label, from: labelFrame, to: label.frame, animated: animated) }
    }

    func hideFirstPicture() { tiles.first?.isHidden = true }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) <= abs(event.scrollingDeltaY) { nextResponder?.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }
}

final class NewsGalleryScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), (documentView?.frame.width ?? 0) > bounds.width + 1 { super.scrollWheel(with: event) }
        else { nextResponder?.scrollWheel(with: event) }
    }
}

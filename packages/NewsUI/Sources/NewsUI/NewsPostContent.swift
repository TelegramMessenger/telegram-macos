import LoomCore
import LoomUI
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
    public let makeView: () -> NSView

    public init(key: String, size: CGSize, textOrigin: CGPoint, fontSize: CGFloat, collapsedHeight: CGFloat?, makeView: @escaping () -> NSView) {
        self.key = key
        self.size = size
        self.textOrigin = textOrigin
        self.fontSize = fontSize
        self.collapsedHeight = collapsedHeight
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
                AppActions.perform(.newsOpenMessage, context, (id, recommendation))
            case let .channel(id, recommendation, reportOpen):
                if reportOpen {
                    post.report(.openChannel, service: service, messageId: origin)
                }
                AppActions.perform(.newsOpenPeer, context, (id, recommendation))
            }
        }
        let body = AppActions.perform(.newsMakePostContent, context, (message, column, report, openPeer)) ?? nil
        let preview = pages.isEmpty ? nil : AppActions.perform(.newsMakePostContent, context, (post.message.withUpdatedText("").withUpdatedMedia(pages).withUpdatedAttributes(attributes), column, report, openPeer)) ?? nil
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
    let columnWidth: CGFloat
    let bodyFrame: CGRect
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
        let previewY = hasMore ? bodyFrame.maxY + 30 : bodyFrame.maxY + (preview == nil ? 0 : 6)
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

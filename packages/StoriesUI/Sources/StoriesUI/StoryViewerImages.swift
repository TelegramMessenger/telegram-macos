import AppKit
import AppAnalytics
import InlineStickerLayer
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils
import LoomAppKit

public struct StoryViewerInput {
    public let peerId: PeerId
    public let story: EngineStoryItem
    public let isChannel: Bool
    public let list: EngineStoryViewListContext
    public let images: ([(String, EngineStoryViewListContext.Item)]) -> [String: (title: String, short: String, avatar: String, ring: String?, preview: String?, mark: String?, width: Int)]
    public let visible: () -> [PeerId]
}

func storyViewersScreen<Context: AccountContextProtocol>(context: Context, list: EngineStoryViewListContext, peerId: PeerId, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext? = nil) -> LoomScreenConfiguration? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let session = StoryViewerImages(context: context)
    let input = StoryViewerInput(peerId: peerId, story: story, isChannel: isChannel, list: list,
        images: { [weak session] in session?.update($0) ?? [:] }, visible: { [weak session] in session?.visible() ?? [] })
    guard let source = StoriesHooks.shared.storyViewers?(context, input) else { return nil }
    let lifetime = StorySourceLifetime(close: source.close)
    let analytics = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    return LoomScreenConfiguration(environment: environment, state: ["source": .string(source.key)], layers: session.layer(for:), images: session.avatars,
        onClose: { lifetime.stop() }, configure: { controller in
            guard let screen = (controller as? LoomScreenModal)?.screen else { return }
            controller.analyticsContext = analytics
            screen.analyticsContext = analytics
            bind(screen)
        })

    func bind(_ screen: LoomScreenController) {
        session.screen = screen
        screen.onPublish = { [weak screen] value in
            guard let args = value.asList, let action = args.first?.asString else { return }
            let id = args.count == 2 ? args[1].text : ""
            switch action {
            case "openStory":
                guard session.opening != id else { return }
                guard let item = session.rows[id], item.storyStats != nil else {
                    _ = screen?.handle("storyOpened", [.string(id)])
                    return
                }
                let viewer = item.peer.id
                session.openProgress.set(nil)
                if let previous = session.opening {
                    _ = screen?.handle("storyOpened", [.string(previous)])
                }
                session.opening = id
                let initial = StoryInitialIndex(peerId: viewer, id: nil, messageId: nil, transitionSlot: { [weak view = screen?.loomView] _, _, _ in
                    view?.interactionView(id: "avatar-" + id).map(ObjectIdentifier.init)
                }, setProgress: { [weak session] signal in
                    guard let session else { return }
                    session.openProgress.set((signal |> deliverOnMainQueue).start(completed: { [weak session] in
                        session?.opening = nil
                        _ = screen?.handle("storyOpened", [.string(id)])
                    }))
                })
                StoryModalController<Context>.ShowStories(context: context, isHidden: false, initialId: initial, singlePeer: true, analyticsContext: analytics)
            case "openRepost":
                guard let item = session.rows[id], let story = item.story else { return }
                let storyId = StoryId(peerId: item.peer.id, id: story.id)
                let initial = StoryInitialIndex(peerId: storyId.peerId, id: storyId.id, messageId: nil, transitionSlot: { [weak view = screen?.loomView] _, _, _ in
                    view?.interactionView(id: "repost-" + id).map(ObjectIdentifier.init)
                })
                StoryModalController<Context>.ShowSingleStory(context: context, storyId: storyId, initialId: initial, analyticsContext: analytics)
            case "openPremium":
                FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .storyViewers, true, presentation, analyticsContext: analytics)
            default: break
            }
        }
    }
}

private final class StoryViewerImages {
    let context: any AccountContextProtocol
    weak var screen: LoomScreenController?
    let avatars: any LoomPeerAvatarSource
    let thumbnails: LoomMediaImages
    let openProgress = MetaDisposable()
    var opening: String?
    private(set) var rows: [String: EngineStoryViewListContext.Item] = [:]
    private var previewKeys: Set<String> = []

    init(context: any AccountContextProtocol) {
        self.context = context
        thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars = LoomPeerAvatars.make(account: context.account, fallback: thumbnails) { size in .avatar(size.width < 36 ? 10 : 12) }
    }

    deinit { openProgress.dispose() }

    func update(_ entries: [(String, EngineStoryViewListContext.Item)]) -> [String: (title: String, short: String, avatar: String, ring: String?, preview: String?, mark: String?, width: Int)] {
        rows.removeAll(keepingCapacity: true)
        avatars.update(entries.map { $0.1.peer._asPeer() })
        var images: [String: LoomMediaImages.Item] = [:]
        var details: [String: (title: String, short: String, avatar: String, ring: String?, preview: String?, mark: String?, width: Int)] = [:]
        for (id, item) in entries {
            rows[id] = item
            let peer = item.peer._asPeer()
            if let thumbnail = thumbnail(item, peer: peer) { images[id] = thumbnail }
            let markSize = PremiumStatusControl.controlSize(peer, false, left: false)
            let ring = item.storyStats.map { "storyViewers:ring:\(id):\($0.totalCount):\($0.unseenCount):\($0.hasUnseenCloseFriends):\($0.hasLiveItems)" }
            let mark = markSize.map { "storyViewers:mark:\(id):\($0.width):\(peer.emojiStatus?.fileId ?? 0)" }
            details[id] = (peer.displayTitle, peer.compactDisplayTitle, LoomPeerAvatars.name(peer.id), ring,
                           images[id].map { _ in LoomMediaImages.name(id) }, mark, Int(markSize?.width ?? 0))
        }
        let nextKeys = Set(images.keys)
        thumbnails.remove(Array(previewKeys.subtracting(nextKeys)))
        thumbnails.update(images)
        previewKeys = nextKeys
        return details
    }

    private func thumbnail(_ item: EngineStoryViewListContext.Item, peer: Peer) -> LoomMediaImages.Item? {
        guard let repost = item.story, !repost.isForwardingDisabled || peer.id == context.peerId,
              let reference = PeerReference(peer) else { return nil }
        let account = context.account
        let media = repost.media._asMedia()
        if let image = media as? TelegramMediaImage {
            let imageReference = ImageMediaReference.story(peer: reference, id: repost.id, media: image)
            return .init(media: image, dimensions: image.representations.first?.dimensions.size) { scale in
                chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10_000, 10_000), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
            }
        }
        if let file = media as? TelegramMediaFile {
            let fileReference = FileMediaReference.story(peer: reference, id: repost.id, media: file)
            return .init(media: file, dimensions: file.dimensions?.size) { scale in
                chatMessageVideo(account: account, fileReference: fileReference, scale: scale)
            }
        }
        return nil
    }

    func visible() -> [PeerId] {
        guard let view = screen?.loomView, let scroll = view.firstScroll() else { return [] }
        let viewport = view.rect(of: scroll)
        return rows.compactMap { id, item -> PeerId? in
            guard let element = view.element(id: id), view.rect(of: element).intersects(viewport) else { return nil }
            return item.peer.id
        }
    }

    func layer(for element: Element) -> LoomHostedLayer? {
        let parts = element.style.image.split(separator: ":")
        guard parts.count >= 3, parts[0] == "storyViewers", let item = rows[String(parts[2])] else { return nil }
        switch parts[1] {
        case "mark":
            return LoomEmojiStatusLayer(peer: item.peer._asPeer(), account: context.account, context: context, isBig: false, selected: false)
        case "reaction":
            return StoryViewerArtwork { size, _ in self.reactionLayer(item, size: size).map { ($0, nil) } }
        default:
            return nil
        }
    }

    private func reactionLayer(_ item: EngineStoryViewListContext.Item, size: CGSize) -> CALayer? {
        let layer: InlineStickerItemLayer
        switch item.reaction {
        case let .custom(id):
            let file: TelegramMediaFile?
            if case let .view(view) = item { file = view.reactionFile } else { file = nil }
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: id, file: file, emoji: ""), size: size, playPolicy: .onceEnd)
        case .builtin:
            guard let animation = context.reactions.available?.reactions.first(where: { $0.value == item.reaction }) else { return nil }
            layer = InlineStickerItemLayer(account: context.account, file: animation.selectAnimation._parse(), size: size, playPolicy: .onceEnd)
        case .stars:
            layer = InlineStickerItemLayer(account: context.account, file: storiesBundleStickerFile("star_currency_new"), size: size)
        case nil:
            return nil
        }
        layer.isPlayable = false
        return layer
    }
}

final class StoryViewerArtwork: LoomHostedLayer {
    let layer = CALayer()
    private let makeLayer: (CGSize, NSView?) -> (layer: CALayer, setVisibilityView: ((NSView?) -> Void)?)?
    private var setVisibilityView: ((NSView?) -> Void)?
    private weak var view: NSView?
    private var currentSize: CGSize = .zero

    init(_ makeLayer: @escaping (CGSize, NSView?) -> (layer: CALayer, setVisibilityView: ((NSView?) -> Void)?)?) {
        self.makeLayer = makeLayer
    }

    func hosted(in view: NSView?) {
        self.view = view
        self.setVisibilityView?(view)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != currentSize, size.width > 0, size.height > 0 else { return }
        currentSize = size
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        setVisibilityView = nil
        if let result = makeLayer(size, view) {
            result.setVisibilityView?(view)
            result.layer.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(result.layer)
            setVisibilityView = result.setVisibilityView
        }
    }
}

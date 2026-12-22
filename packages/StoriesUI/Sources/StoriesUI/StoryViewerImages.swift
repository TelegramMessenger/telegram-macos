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
import PlatformServices

public struct StoryViewerInput {
    public let peerId: PeerId
    public let story: EngineStoryItem
    public let isChannel: Bool
    public let list: EngineStoryViewListContext
    public let images: ([(String, EngineStoryViewListContext.Item)]) -> [String: (title: String, short: String, avatar: String, ring: String?, preview: String?, mark: String?, width: Int)]
    public let visible: () -> [PeerId]
}

final class StoryViewerImages: LoomScreenLibrary {
    private let context: any AccountContextProtocol, presentation: TelegramPresentationTheme
    let analytics: AnalyticsContext
    private weak var screen: LoomScreenController?
    private let avatars: any LoomPeerAvatarSource
    private let thumbnails: LoomMediaImages
    private let openProgress = MetaDisposable()
    private var opening: String?
    private var rows: [String: EngineStoryViewListContext.Item] = [:]
    private var previewKeys: Set<String> = []
    private var source: (key: String, close: () -> Void)?

    init(context: any AccountContextProtocol, list: EngineStoryViewListContext, peerId: PeerId, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext) {
        (self.context, self.presentation) = (context, presentation)
        analytics = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars = LoomPeerAvatars.make(account: context.account, fallback: thumbnails) { size in .avatar(size.width < 36 ? 10 : 12) }
        source = StoriesHooks.shared.storyViewers?(context, StoryViewerInput(peerId: peerId, story: story, isChannel: isChannel, list: list,
            images: { [weak self] in self?.update($0) ?? [:] }, visible: { [weak self] in self?.visible() ?? [] }))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.environment = InputDataUIHooks.shared.loomEnvironment(presentation)
        (screen.layers, screen.images) = (layer(for:), avatars)
        if let source { screen.state["source"] = .string(source.key) }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = { [weak self] in self?.open($0) }
    }

    func close() {
        source?.close()
        source = nil
    }

    private func open(_ value: Value) {
        guard let args = value.asList, let action = args.first?.asString else { return }
        let id = args.count == 2 ? args[1].text : ""
        switch action {
        case "openStory":
            guard opening != id else { return }
            guard let item = rows[id], item.storyStats != nil else {
                screen?.handle("storyOpened", [.string(id)])
                return
            }
            openProgress.set(nil)
            if let opening { screen?.handle("storyOpened", [.string(opening)]) }
            opening = id
            let initial = StoryInitialIndex(peerId: item.peer.id, id: nil, messageId: nil, transitionSlot: { [weak view = screen?.loomView] _, _, _ in
                view?.interactionView(id: "avatar-" + id).map(ObjectIdentifier.init)
            }, setProgress: { [weak self] signal in
                self?.openProgress.set((signal |> deliverOnMainQueue).start(completed: { [weak self] in
                    self?.opening = nil
                    self?.screen?.handle("storyOpened", [.string(id)])
                }))
            })
            StoryViewerLoomLibrary.showStories(context: context, isHidden: false, initialId: initial, singlePeer: true, analyticsContext: analytics)
        case "openRepost":
            guard let item = rows[id], let story = item.story else { return }
            let storyId = StoryId(peerId: item.peer.id, id: story.id)
            let initial = StoryInitialIndex(peerId: storyId.peerId, id: storyId.id, messageId: nil, transitionSlot: { [weak view = screen?.loomView] _, _, _ in
                view?.interactionView(id: "repost-" + id).map(ObjectIdentifier.init)
            })
            StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initial, readGlobally: true, emptyCallback: nil, analyticsContext: analytics, waiting: nil)
        case "openPremium":
            FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .storyViewers, true, presentation, analyticsContext: analytics)
        default: break
        }
    }

    deinit {
        close()
        openProgress.dispose()
    }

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
            return StoryViewerArtwork { size, _ in self.reactionLayer(item, size: size) }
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
    private let makeLayer: (CGSize, PlatformHost?) -> CALayer?
    private weak var view: PlatformHost?
    private var currentSize: CGSize = .zero

    init(_ makeLayer: @escaping (CGSize, PlatformHost?) -> CALayer?) {
        self.makeLayer = makeLayer
    }

    func hosted(in view: NSView?) {
        self.view = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != currentSize, size.width > 0, size.height > 0 else { return }
        currentSize = size
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        if let result = makeLayer(size, view) {
            result.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(result)
        }
    }
}

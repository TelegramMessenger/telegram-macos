import AppKit
import AppAnalytics
import AvatarUI
import ChatUI
import HiddenChats
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumStatusUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import InlineStickers
import Reactions
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum StoryViewersLoomLibrary {
    typealias Screen = (libraries: LoomLibraries, images: LoomPeerAvatars, layers: LoomHostedLayerFactory, modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController)

    static func make<Context: AccountContextProtocol>(context: Context, list: EngineStoryViewListContext, peerId: PeerId, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext?) -> Screen {
        let session = Session(context: context, isChannel: isChannel, story: story, presentation: presentation)
        let analytics = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let libraries = session.libraries { args in
            let mode: EngineStoryViewListContext.ListMode = args[0].asString == "contacts" ? .contacts : .everyone
            let defaultSort: EngineStoryViewListContext.SortMode = isChannel ? .repostsFirst : .reactionsFirst
            let sort: EngineStoryViewListContext.SortMode
            switch args[1].asString {
            case "recent": sort = .recentFirst
            case "reposts": sort = .repostsFirst
            case "reactions": sort = .reactionsFirst
            default: sort = defaultSort
            }
            let query = args[2].text
            let active: EngineStoryViewListContext
            if mode == .everyone && sort == defaultSort && query.isEmpty {
                active = list
            } else {
                let views = story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false)
                active = context.engine.messages.storyViewList(peerId: peerId, id: story.id, views: views, listMode: mode, sortMode: sort, searchQuery: query.isEmpty ? nil : query, parentSource: query.isEmpty ? list : (session.active ?? list))
            }
            session.active = active
            return active.state
        }
        libraries.implementAction("storyViewers.loadMore") { _, call in
            session.refreshVisibleStories(call.origin as? LoomView)
            session.active?.loadMore()
        }
        libraries.implementAction("storyViewers.openStory") { args, call in
            let id = args[0].text
            guard session.opening != id else { return }
            guard let item = session.rows[id], item.storyStats != nil else {
                call.send("storyOpened", [.string(id)])
                return
            }
            let viewer = item.peer.id
            session.openProgress.set(nil)
            if let previous = session.opening {
                call.send("storyOpened", [.string(previous)])
            }
            session.opening = id
            let initial = StoryInitialIndex(peerId: viewer, id: nil, messageId: nil, takeControl: { [weak view = call.origin as? LoomView] _, _, _ in
                view?.interactionView(id: "avatar-" + id)
            }, setProgress: { [weak session] signal in
                guard let session else { return }
                session.openProgress.set((signal |> deliverOnMainQueue).start(completed: { [weak session] in
                    session?.opening = nil
                    call.send("storyOpened", [.string(id)])
                }))
            })
            StoryModalController<Context>.ShowStories(context: context, isHidden: false, initialId: initial, singlePeer: true, analyticsContext: analytics)
        }
        libraries.implementAction("storyViewers.openRepost") { args, call in
            let id = args[0].text
            guard let item = session.rows[id], let story = item.story else { return }
            let storyId = StoryId(peerId: item.peer.id, id: story.id)
            let initial = StoryInitialIndex(peerId: storyId.peerId, id: storyId.id, messageId: nil, takeControl: { [weak view = call.origin as? LoomView] _, _, _ in
                view?.interactionView(id: "repost-" + id)
            })
            StoryModalController<Context>.ShowSingleStory(context: context, storyId: storyId, initialId: initial, analyticsContext: analytics)
        }
        libraries.implementAction("storyViewers.openPremium") { _, _ in
            FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, .storyViewers, true, presentation, analyticsContext: analytics)
        }
        libraries.implementAction("storyViewers.updateViewer") { args, call in
            guard let raw = Int64(args[0].text) else { return }
            session.updateViewer(PeerId(raw), action: args[1].text, event: args[2].text, call: call)
        }
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            screen.analyticsContext = analytics
            let modal = StoryViewersLoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = analytics
            return modal
        }
        return (libraries, session.avatars, session.layer(for:), modal)
    }

    #if DEBUG
    public static func preview(context: any AccountContextProtocol, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, page: EngineStoryViewListContext.State) -> (libraries: LoomLibraries, images: LoomPeerAvatars, layers: LoomHostedLayerFactory) {
        let session = Session(context: context, isChannel: isChannel, story: story, presentation: presentation)
        return (session.libraries { _ in .single(page) }, session.avatars, session.layer(for:))
    }
    #endif

    private final class Session {
        let context: any AccountContextProtocol
        let isChannel: Bool
        let story: EngineStoryItem
        let presentation: TelegramPresentationTheme
        let avatars: LoomPeerAvatars
        let thumbnails: LoomMediaImages
        let openProgress = MetaDisposable()
        var opening: String?
        var active: EngineStoryViewListContext?
        var rows: [String: EngineStoryViewListContext.Item] = [:]
        private let menuLookup = MetaDisposable()
        private var lastPage: EngineStoryViewListContext.State?
        private var previewKeys: Set<String> = []
        private var refreshedPeers: Set<PeerId> = []

        init(context: any AccountContextProtocol, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme) {
            self.context = context
            self.isChannel = isChannel
            self.story = story
            self.presentation = presentation
            thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
            avatars = LoomPeerAvatars(account: context.account, fallback: thumbnails) { size in .avatar(size.width < 36 ? 10 : 12) }
        }

        deinit {
            menuLookup.dispose()
            openProgress.dispose()
        }

        func libraries(page: @escaping ([Value]) -> Signal<EngineStoryViewListContext.State, NoError>) -> LoomLibraries {
            let libraries = LoomLibraries([LoomTelegramLibraries.storyViewers])
            libraries.implementSource("storyViewers.story") { _, _, update in
                update(self.storyRecord())
                return {}
            }
            libraries.implementSource("storyViewers.page") { args, _, update in
                let previous = self.lastPage
                let pages = page(args) |> deliverOnMainQueue |> map { [weak self] state -> EngineStoryViewListContext.State? in
                    guard let self else { return nil }
                    if state.loadMoreToken != nil {
                        self.active?.loadMore()
                    }
                    if state.items.isEmpty && state.totalCount > 0 && state.loadMoreToken != nil {
                        return previous
                    }
                    self.lastPage = state
                    return state
                }
                let visibility = HiddenChatsContext.context(for: self.context.account).visibility
                let updates = combineLatest(pages, visibility) |> mapToSignal { [weak self] state, visibility -> Signal<Value, NoError> in
                    guard let self, let state else { return .single(.null) }
                    let visible = state.items.filter { visibility.allowsActivity(from: $0.peer.id) }
                    if visible.isEmpty {
                        return .single(self.records([], state: state, views: nil))
                    }
                    let keys = Set(visible.map { self.menuKey($0.peer.id) })
                    return self.context.account.postbox.combinedView(keys: Array(keys))
                    |> deliverOnMainQueue
                    |> map { [weak self] views in
                        guard let self else { return .null }
                        return self.records(visible, state: state, views: views)
                    }
                }
                let disposable = updates.start(next: update)
                return { disposable.dispose() }
            }
            return libraries
        }

        private func storyRecord() -> Value {
            let views = story.views
            let expired = Int64(story.expirationTimestamp) + 86_400 < Int64(context.timestamp)
            let restricted = story.privacy.map { $0.base != .everyone } ?? false
            return .record([
                "channel": .bool(isChannel),
                "seen": .int(views?.seenCount ?? 0),
                "reacted": .int(views?.reactedCount ?? 0),
                "forwarded": .int(views?.forwardCount ?? 0),
                "restricted": .bool(restricted),
                "expired": .bool(expired),
                "premium": .bool(context.isPremium),
                "hasViews": .bool(views != nil),
            ])
        }

        private func menuKey(_ peerId: PeerId) -> PostboxViewKey {
            .peer(peerId: peerId, components: [.cachedData])
        }

        private func records(_ items: [EngineStoryViewListContext.Item], state: EngineStoryViewListContext.State, views: CombinedView?) -> Value {
            rows.removeAll(keepingCapacity: true)
            avatars.update(items.map { $0.peer._asPeer() })
            var images: [String: LoomMediaImages.Item] = [:]
            var records: [Value] = []
            for item in items {
                let peer = item.peer._asPeer()
                let peerId = String(peer.id.toInt64())
                let kind: String
                let suffix: String
                switch item {
                case .view:
                    kind = "view"
                    suffix = ""
                case let .repost(repost):
                    kind = "repost"
                    suffix = "-\(repost.story.id)"
                case let .forward(forward):
                    kind = "forward"
                    suffix = "-\(forward.message.id.namespace)-\(forward.message.id.id)"
                }
                let id = "\(kind)-\(peerId)\(suffix)"
                guard rows.updateValue(item, forKey: id) == nil else { continue }
                let view = views?.views[menuKey(peer.id)] as? PeerView
                let cached = view?.cachedData as? CachedUserData
                if let thumbnail = thumbnail(item, peer: peer) { images[id] = thumbnail }
                let markSize = PremiumStatusControl.controlSize(peer, false, left: false)
                let reaction: String
                let spoken: String
                switch item.reaction {
                case .builtin(let text):
                    reaction = item.reaction == .defaultStoryLike ? "like" : "storyViewers:reaction:\(id):\(text)"
                    spoken = text
                case let .custom(fileId):
                    reaction = "storyViewers:reaction:\(id):\(fileId)"
                    spoken = ""
                case .stars:
                    reaction = "storyViewers:reaction:\(id):stars"
                    spoken = ""
                case nil:
                    reaction = ""
                    spoken = ""
                }
                let ring = item.storyStats.map { "storyViewers:ring:\(id):\($0.totalCount):\($0.unseenCount):\($0.hasUnseenCloseFriends):\($0.hasLiveItems)" } ?? ""
                records.append(.record([
                    "id": .string(id),
                    "kind": .string(kind),
                    "peerId": .string(peerId),
                    "name": .string(peer.displayTitle),
                    "shortName": .string(peer.compactDisplayTitle),
                    "date": .string(Self.date(item.timestamp, relativeTo: context.timestamp)),
                    "avatar": .string(LoomPeerAvatars.name(peer.id)),
                    "ring": .bool(item.storyStats != nil),
                    "ringImage": .string(ring),
                    "repost": .bool(item.story != nil),
                    "preview": .string(images[id] == nil ? "" : LoomMediaImages.name(id)),
                    "reacted": .bool(item.reaction != nil),
                    "reaction": .string(reaction),
                    "spokenReaction": .string(spoken),
                    "premium": .bool(peer.isPremium),
                    "mark": .string(markSize.map { "storyViewers:mark:\(id):\($0.width):\(peer.emojiStatus?.fileId ?? 0)" } ?? ""),
                    "markWidth": .int(Int(markSize?.width ?? 0)),
                    "hasMenu": .bool(cached != nil),
                    "hidesStories": .bool(cached?.flags.contains(.isBlockedFromStories) == true),
                    "blocked": .bool(cached?.isBlocked == true),
                    "contact": .bool(view?.peerIsContact == true),
                ]))
            }
            let nextKeys = Set(images.keys)
            thumbnails.remove(Array(previewKeys.subtracting(nextKeys)))
            thumbnails.update(images)
            previewKeys = nextKeys
            if active != nil {
                let ids = Set(items.map { $0.peer.id })
                let missing = ids.subtracting(refreshedPeers)
                if !missing.isEmpty {
                    refreshedPeers.formUnion(missing)
                    context.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: Array(missing))
                }
            }
            return .record(["rows": .list(records), "total": .int(state.totalCount), "loaded": .int(state.items.count)])
        }

        private static func date(_ timestamp: Int32, relativeTo now: Int32) -> String {
            let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
            if Calendar.current.isDate(date, inSameDayAs: Date(timeIntervalSince1970: TimeInterval(now))) {
                return stringForRelativeTimestamp(relativeTimestamp: timestamp, relativeTo: now)
            }
            return DateSelectorUtil.chatFullDateFormatter.string(from: date)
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

        func refreshVisibleStories(_ view: LoomView?) {
            guard let view, let scroll = view.firstScroll() else { return }
            let viewport = view.rect(of: scroll)
            let ids = Set(rows.compactMap { id, item -> PeerId? in
                guard let element = view.element(id: id), view.rect(of: element).intersects(viewport) else { return nil }
                return item.peer.id
            })
            if !ids.isEmpty { context.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: Array(ids)) }
        }

        func updateViewer(_ id: PeerId, action: String, event: String, call: LoomCall) {
            guard rows.values.contains(where: { $0.peer.id == id }) else { return }
            let signal = context.account.postbox.peerView(id: id) |> take(1) |> deliverOnMainQueue
            menuLookup.set(signal.start(next: { [weak self] view in
                guard let self, let peer = peerViewMainPeer(view), let cached = view.cachedData as? CachedUserData else { return }
                let key: String
                switch action {
                case "show" where cached.flags.contains(.isBlockedFromStories):
                    _ = AppActions.perform(.storiesBlockedPeersContext, self.context)?.remove(peerId: id).start()
                    key = "StoryView.Tooltip.ShowMyStories"
                case "hide" where !cached.flags.contains(.isBlockedFromStories):
                    _ = AppActions.perform(.storiesBlockedPeersContext, self.context)?.add(peerId: id).start()
                    key = "StoryView.Tooltip.HideMyStories"
                case "delete" where view.peerIsContact:
                    _ = self.context.engine.contacts.deleteContactPeerInteractively(peerId: id).start()
                    key = "StoryView.Tooltip.DeleteContact"
                case "unblock" where !view.peerIsContact && cached.isBlocked:
                    _ = self.context.blockedPeersContext.remove(peerId: id).start()
                    key = "StoryView.Tooltip.Unblock"
                case "block" where !view.peerIsContact && !cached.isBlocked:
                    _ = self.context.blockedPeersContext.add(peerId: id).start()
                    key = "StoryView.Tooltip.Block"
                default:
                    return
                }
                call.send(event, [.string(key), .string(peer.compactDisplayTitle)])
            }))
        }

        func layer(for element: Element) -> LoomHostedLayer? {
            let parts = element.style.image.split(separator: ":")
            guard parts.count >= 3, parts[0] == "storyViewers", let item = rows[String(parts[2])] else { return nil }
            switch parts[1] {
            case "mark":
                return StoryViewerArtwork { _, view in
                    let layer = PremiumStatusLayer.layer(item.peer._asPeer(), account: self.context.account, inlinePacksContext: self.context.inlinePacksContext, left: false, isSelected: false, cached: nil, animated: false)
                    layer?.visibilityView = view
                    return layer
                }
            case "ring":
                guard let stats = item.storyStats else { return nil }
                let component = AvatarStoryIndicatorComponent(stats: stats, presentation: presentation)
                let loading = parts.last == "loading"
                return StoryViewerArtwork { size, _ in
                    let layer = AvatarStoryIndicatorComponent.IndicatorLayer()
                    layer.update(component: component, availableSize: CGSize(width: size.width - 6, height: size.height - 6), transition: .immediate, displayProgress: loading)
                    return layer
                }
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
                layer = InlineStickerItemLayer(account: context.account, file: LocalAnimatedSticker.star_currency_new.file, size: size)
            case nil:
                return nil
            }
            layer.isPlayable = false
            return layer
        }
    }
}

private final class StoryViewerArtwork: LoomHostedLayer {
    let layer = CALayer()
    private let makeLayer: (CGSize, NSView?) -> CALayer?
    private weak var view: NSView?
    private var currentSize: CGSize = .zero

    init(_ makeLayer: @escaping (CGSize, NSView?) -> CALayer?) {
        self.makeLayer = makeLayer
    }

    func hosted(in view: NSView?) {
        self.view = view
        (layer.sublayers?.first as? PremiumStatusLayer)?.visibilityView = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != currentSize, size.width > 0, size.height > 0 else { return }
        currentSize = size
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        if let artwork = makeLayer(size, view) {
            artwork.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(artwork)
        }
    }
}

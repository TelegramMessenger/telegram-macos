import AppAnalytics
import Colors; import FoundationUtils
import HiddenChats
import FeatureNavigation
import InputDataUI
import LoomApp; import struct LoomCore.LoomCall
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import PlatformServices
import StoryViewerPolicy

extension StoryPreviewMedia {
    func item(account: Account) -> LoomMediaImages.Item {
        switch self {
        case let .photo(reference, dimensions):
            return .init(media: reference.media, dimensions: dimensions?.size) { scale in
                chatMessagePhoto(account: account, imageReference: reference, toRepresentationSize: CGSize(width: 10_000, height: 10_000), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
            }
        case let .video(reference, dimensions):
            return .init(media: reference.media, dimensions: dimensions?.size) { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        }
    }
}

final class StoryViewerImages: LoomAppDataHost, LoomScreenLibrary {
    private let context: any AccountContextProtocol, presentation: TelegramPresentationTheme
    let analytics: AnalyticsContext
    private weak var screen: LoomScreenController?
    private let avatars: any LoomPeerAvatarSource
    private let thumbnails: LoomMediaImages
    private let openProgress = MetaDisposable()
    private var opening: String?
    private var rows: [String: EngineStoryViewListContext.Item] = [:]
    private var previewKeys: Set<String> = []
    private var frames: [FrameSourceDescriptor: EmojiFrameRegistration] = [:]
    private let peerId: EnginePeer.Id, story: EngineStoryItem, isChannel: Bool, lookup = MetaDisposable()
    private var lists: StoryViewerLists<EngineStoryViewListContext>, active: EngineStoryViewListContext?, lastPage: EngineStoryViewListContext.State?
    private var peers = Set<EnginePeer.Id>(), refreshed = Set<EnginePeer.Id>()

    init(context: any AccountContextProtocol, list: EngineStoryViewListContext, peerId: EnginePeer.Id, isChannel: Bool, story: EngineStoryItem, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext) {
        (self.context, self.presentation) = (context, presentation)
        analytics = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars = LoomPeerAvatars.make(account: context.account, fallback: thumbnails) { size in .avatar(size.width < 36 ? 10 : 12) }
        (self.peerId, self.story, self.isChannel, lists) = (peerId, story, isChannel, .init(list))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.environment = InputDataUIHooks.loomEnvironment(presentation)
        screen.images = avatars
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("storyViewers") { self }
        screen.onPublish = { [weak self] in self?.open($0) }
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
            let initial = StoryInitialIndex(peerId: item.peer.id, id: nil, messageId: nil, transitionSlot: { [weak view = screen?.platformView] _, _, _ in
                view?.popoverAnchor(id: "avatar-" + id).map(ObjectIdentifier.init)
            }, setProgress: { [weak self] signal in
                self?.openProgress.set((signal |> deliverOnMainQueue).start(completed: { [weak self] in
                    self?.opening = nil
                    self?.screen?.handle("storyOpened", [.string(id)])
                }))
            })
            StoryViewerLoomLibrary.showStories(context: context, isHidden: false, initialId: initial, singlePeer: true, analyticsContext: analytics)
        case "openRepost":
            guard let item = rows[id], let story = item.story else { return }
            let storyId = EngineStoryId(peerId: item.peer.id, id: story.id)
            let initial = StoryInitialIndex(peerId: storyId.peerId, id: storyId.id, messageId: nil, transitionSlot: { [weak view = screen?.platformView] _, _, _ in
                view?.popoverAnchor(id: "repost-" + id).map(ObjectIdentifier.init)
            })
            StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initial, analyticsContext: analytics)
        case "openPremium":
            context.showPremium(.story_viewers, features: true, theme: presentation, analyticsContext: analytics)
        default: break
        }
    }

    deinit {
        openProgress.dispose()
        lookup.dispose()
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case let .viewers(filter, order, query) = request.fields else {
            update(["channel": .bool(isChannel), "premium": .bool(context.isPremium), "timestamp": .int(Int(context.timestamp)), "expiresAt": .integer(story.expirationTimestamp),
                    "audience": story.privacy.map { .integer($0.base.rawValue) } ?? .null,
                    "views": story.views.map { ["seen": .int($0.seenCount), "reacted": .int($0.reactedCount), "forwarded": .int($0.forwardCount)] } ?? .null])
            return {}
        }
        let engine = context.engine, usual: EngineStoryViewListContext.SortMode = isChannel ? .repostsFirst : .reactionsFirst
        let sort = ["recent": .recentFirst, "reposts": .repostsFirst, "reactions": .reactionsFirst][order] ?? usual, active: EngineStoryViewListContext
        if filter != "contacts" && sort == usual && query.isEmpty { active = lists.everyone } else {
            let views = story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], topReactors: [], paidUnlocksCount: 0, hasList: false)
            active = lists.open(contacts: filter == "contacts", searching: !query.isEmpty) {
                engine.messages.storyViewList(peerId: peerId, id: story.id, views: views, listMode: filter == "contacts" ? .contacts : .everyone, sortMode: sort, searchQuery: query.isEmpty ? nil : query, parentSource: $0)
            }
        }
        self.active = active
        let previous = lastPage
        let pages = active.state |> deliverOnMainQueue |> map { [weak self] state -> (EngineStoryViewListContext.State, Bool)? in
            guard let self else { return nil }
            if state.loadMoreToken != nil { self.active?.loadMore() }
            let pending = state.items.isEmpty && (state.loadMoreToken != nil || state.totalCount > 0)
            if !pending || state.totalCount == 0 { lastPage = state; return (state, pending) }
            return (previous ?? state, true)
        }
        return (combineLatest(queue: .mainQueue(), pages, HiddenChatsContext.context(for: context.account).visibility) |> mapToSignal { page, visibility -> Signal<Value, NoError> in
            guard let (state, pending) = page else { return .single(.null) }
            let items = state.items.filter { visibility.allowsActivity(from: $0.peer.id) }, ids = Set(items.map(\.peer.id))
            let menus: Signal<[EnginePeer.Id: Value], NoError> = ids.isEmpty ? .single([:]) : engine.data.subscribe(EngineDataMap(ids.map(PeerItem.IsContact.init)), EngineDataMap(ids.map(PeerItem.IsBlocked.init)), EngineDataMap(ids.map(PeerItem.IsBlockedFromStories.init))) |> map { contacts, blocked, hidden in
                ids.reduce(into: [:]) { menus, id in
                    guard case let .known(isBlocked)? = blocked[id], case let .known(isHidden)? = hidden[id] else { return }
                    menus[id] = ["hidesStories": .bool(isHidden), "blocked": .bool(isBlocked), "contact": .bool(contacts[id] == true)]
                }
            } |> deliverOnMainQueue
            return menus |> map { [weak self] menus in
                guard let self else { return .null }
                return ["rows": .list(records(items, menus: menus)), "total": .int(state.totalCount), "loaded": .int(state.items.count), "pending": .bool(pending)]
            }
        }).start(next: update).dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .loadViewers:
            refresh(peers.intersection(visible()))
            active?.loadMore()
        case let .updateViewer(peer, action):
            guard let id = Int64(peer).map(EnginePeer.Id.init), peers.contains(id) else { return }
            lookup.set((context.engine.data.get(PeerItem.Peer(id: id), PeerItem.IsContact(id: id), PeerItem.IsBlocked(id: id), PeerItem.IsBlockedFromStories(id: id)) |> deliverOnMainQueue).start(next: { [weak self] peer, isContact, blocked, hidden in
                guard let self, peers.contains(id), let peer, case let .known(isBlocked) = blocked, case let .known(isHidden) = hidden else { return }
                let stories = (context as? any LoomAppDataAccountProviding)?.storiesBlockedPeersContext, window = call.window(in: context), request: Signal<Bool, NoError>
                switch action {
                case "show" where isHidden: request = context.setBlocked(id, false, in: stories, window: window)
                case "hide" where !isHidden: request = context.setBlocked(id, in: stories, window: window)
                case "delete" where isContact: request = context.engine.contacts.deleteContactPeerInteractively(peerId: id) |> map { _ -> Bool in } |> then(.single(true))
                case "unblock" where !isContact && isBlocked: request = context.setBlocked(id, false, window: window)
                case "block" where !isContact && !isBlocked: request = context.setBlocked(id, window: window)
                default: return
                }
                _ = pendingToast(request |> deliverOnMainQueue, for: window).start(next: { if $0 { call.send("viewerUpdated", [.string(action), .string(peer._asPeer().compactDisplayTitle)]) } })
            }))
        default: break
        }
    }

    private typealias PeerItem = TelegramEngine.EngineData.Item.Peer
    private func refresh(_ ids: Set<EnginePeer.Id>) { if !ids.isEmpty { context.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: Array(ids)) } }

    private func records(_ items: [EngineStoryViewListContext.Item], menus: [EnginePeer.Id: Value]) -> [Value] {
        rows.removeAll(keepingCapacity: true)
        avatars.update(items.map { $0.peer._asPeer() })
        var images: [String: LoomMediaImages.Item] = [:], records: [Value] = []
        let still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
        var artwork: [FrameSourceDescriptor: EmojiFrameRegistration] = [:]
        func key(_ fileId: Int64, file: TelegramMediaFile? = nil) -> Value {
            let descriptor = EmojiFrames.descriptor(fileId: fileId, file: file)
            artwork[descriptor] = artwork[descriptor] ?? frames[descriptor] ?? EmojiFrames.register(fileId: fileId, file: file, context: context)
            return artwork[descriptor].map { .string($0.key) } ?? .null
        }
        for item in items {
            let peer = item.peer._asPeer(), peerId = String(peer.id.toInt64()), kind: String, suffix: String
            switch item {
            case .view: (kind, suffix) = ("view", "")
            case let .repost(repost): (kind, suffix) = ("repost", "-\(repost.story.id)")
            case let .forward(forward): (kind, suffix) = ("forward", "-\(forward.message.id.namespace)-\(forward.message.id.id)")
            }
            let id = "\(kind)-\(peerId)\(suffix)"
            guard rows[id] == nil else { continue }
            rows[id] = item
            if let repost = item.story, !repost.isForwardingDisabled || peer.id == context.peerId, let reference = PeerReference(peer),
               let preview = StoryPreviewMedia(peer: reference, storyId: repost.id, media: repost.media) {
                images[id] = preview.item(account: context.account)
            }
            let ring = item.storyStats.map { "storyViewers:ring:\(id):\($0.totalCount):\($0.unseenCount):\($0.hasUnseenCloseFriends):\($0.hasLiveItems)" }
            var marks = LoomPeerRecord.marks(peer)
            marks["statusKey"] = peer.emojiStatus.map { key($0.fileId) }
            marks["still"] = .bool(still)
            if case let .starGift(_, _, _, _, _, color, _, _, _)? = peer.emojiStatus?.content {
                marks["giftColor"] = .string(presentation.contentFilter.apply(PlatformColor(UInt32(color))).loomSRGBHex(uppercase: true))
            }
            let reaction: Value, reactionKey: Value, builtinReaction: Bool
            switch item.reaction {
            case let .builtin(text):
                let file = context.reactions.available?.reactions.first { $0.value == item.reaction }?.selectAnimation._parse()
                (reaction, reactionKey, builtinReaction) = (.string(text), file.map { key($0.fileId.id, file: $0) } ?? .null, true)
            case let .custom(id):
                let file: TelegramMediaFile? = if case let .view(view) = item { view.reactionFile } else { nil }
                (reaction, reactionKey, builtinReaction) = (.string(String(id)), key(id, file: file), false)
            case .stars:
                let file = storiesBundleStickerFile("star_currency_new")
                (reaction, reactionKey, builtinReaction) = ("stars", key(file.fileId.id, file: file), false)
            case nil: (reaction, reactionKey, builtinReaction) = (.null, .null, false)
            }
            records.append(["id": .string(id), "kind": .string(kind), "peerId": .string(peerId), "name": .string(peer.displayTitle), "shortName": .string(peer.compactDisplayTitle),
                            "timestamp": .integer(item.timestamp), "avatar": .string(LoomPeerAvatars.name(peer.id)), "ringImage": .optionalString(ring),
                            "preview": .optionalString(images[id].map { _ in LoomMediaImages.name(id) }), "reaction": reaction, "builtinReaction": .bool(builtinReaction),
                            "marks": .record(marks), "reactionKey": reactionKey, "menu": menus[peer.id] ?? .null])
        }
        frames = artwork
        let nextKeys = Set(images.keys)
        thumbnails.remove(Array(previewKeys.subtracting(nextKeys)))
        thumbnails.update(images)
        previewKeys = nextKeys
        peers = Set(items.map { $0.peer.id })
        let missing = peers.subtracting(refreshed)
        refreshed.formUnion(missing)
        refresh(missing)
        return records
    }

    func visible() -> [EnginePeer.Id] {
        screen?.platformView?.visibleRows().compactMap { rows[$0.key.text]?.peer.id } ?? []
    }
}

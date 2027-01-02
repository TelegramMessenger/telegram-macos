import PlatformServices; import Foundation
import InputDataUI
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import FoundationUtils

final class ChatListStoriesStrip {
    private let context: any AccountContextProtocol
    private let images: StoryStripImages
    private let uploadDisposable = MetaDisposable()
    private let screen: LoomEmbeddedScreen
    private var menuRevision = 0
    private var menuAction: ((String) -> Void)?
    private let actions: PeerListActions
    private var subscriptions: EngineStorySubscriptions?
    private var accountTitle: String?
    private var isArchive = false
    private var composes = false
    private var isUploading = false
    private var opening: EnginePeer.Id?
    private var lastTheme: TelegramPresentationTheme?
    private var themeVersion = 0

    var view: any LoomPageView { screen.platformView }

    init?(frame: NSRect, arguments: PeerListActions) {
        let context = arguments.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        actions = arguments
        self.context = context
        images = StoryStripImages(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.stories-strip", bundle: .module), environment: environment, account: context, frame: frame, images: images) else { return nil }
        self.screen = screen
        screen.set("composeShader", .bool(LoomShaders.isAvailable))
        view.layer?.masksToBounds = false
        view.horizontalScrollClaim = { [weak self] point in
            guard let self, self.actions.storyReveal.fraction > 0 else { return false }
            return self.view.bounds.contains(self.view.convert(point, from: nil))
        }
        screen.onEvent = { [weak self] event, args in self?.handle(event, args.first?.asString ?? "") }
    }

    deinit {
        uploadDisposable.dispose()
    }

    private func peer(_ id: EnginePeer.Id) -> EnginePeer? {
        guard let subscriptions else { return nil }
        if accountTitle != nil, let account = subscriptions.accountItem, account.peer.id == id { return account.peer }
        return subscriptions.items.first { $0.storyCount > 0 && $0.peer.id == id }?.peer
    }

    private func handle(_ event: String, _ id: String) {
        let entry = Int64(id).flatMap { peer(EnginePeer.Id($0)) }
        switch (event, entry) {
        case ("reveal", _): actions.revealStoriesState()
        case ("loadMore", _): context.account.filteredStorySubscriptionsContext?.loadMore()
        case ("storyMenuSelection", _): menuAction?(id)
        case let ("open", peer?): open(peer.id, id: id)
        case let ("compose", peer?): AppActions.perform(.featureShowStoryCreator, context, (context.window, sourceView(peer.id), nil))
        case let ("menu", peer?): menu(peer, id: id)
        default: break
        }
    }

    func set(_ state: EngineStorySubscriptions, panels: ChatListSlots, animated: Bool) {
        let first = subscriptions == nil
        let title = panels["storyAccount"] ? L.storyList.myStory : nil
        let changed = subscriptions != state || subscriptions?.accountItem?.hasPending != state.accountItem?.hasPending
            || accountTitle != title || composes != panels["addStory"] || isArchive != panels["archive"]
        guard changed else { return }
        subscriptions = state
        accountTitle = title
        isArchive = panels["archive"]
        composes = panels["addStory"]
        screen.set("composes", .bool(composes))
        resize(width: view.frame.width, animated: animated)
        var peers: [EngineRawPeer] = []
        var rows: [Value] = []
        peers.reserveCapacity(state.items.count + 1)
        rows.reserveCapacity(state.items.count + 1)
        func append(_ story: EngineStorySubscriptions.Item, mine: Bool, composer: Bool, title: String) {
            peers.append(story.peer._asPeer())
            rows.append(.record([
                "id": .string(String(story.peer.id.toInt64())), "title": .string(title), "mine": .bool(mine),
                "opensComposer": .bool(composer), "storyCount": .int(story.storyCount), "unseenCount": .int(story.unseenCount),
                "unseen": .bool(story.hasUnseen), "closeFriends": .bool(story.hasUnseenCloseFriends), "live": .bool(story.hasLiveItems),
            ]))
        }
        if let title, let account = state.accountItem {
            append(account, mine: true, composer: panels["storyComposer"], title: title)
        }
        for story in state.items where story.storyCount > 0 {
            append(story, mine: false, composer: false, title: story.peer._asPeer().compactDisplayTitle)
        }
        images.avatars.replacePeers(peers)
        screen.handle("show", [.list(rows), .bool(state.hasMoreToken != nil)])
        if opening.map({ peer($0) == nil }) == true {
            opening = nil
            screen.set("loadingId", .null)
        }
        if view.hasPendingUpdate { view.updateNow() }
        if first && !isArchive { followUpload() }
    }

    func resize(width: CGFloat, animated: Bool? = nil) {
        let progress = actions.storyReveal.fraction
        if lastTheme !== theme {
            lastTheme = theme
            themeVersion &+= 1
            let badge = images.liveBadge(for: theme).size
            screen.set("themeVersion", .int(themeVersion))
            screen.set("liveBadge", .list([.double(Double(badge.width)), .double(Double(badge.height))]))
        }
        screen.set("backingScale", .double(Double(view.window?.backingScaleFactor ?? System.backingScale)))
        screen.set("systemScale", .double(Double(System.backingScale)))
        let size = CGSize(width: max(300, width), height: 30 + 36 * progress)
        if view.frame.size != size { view.setFrameSize(size) }
        screen.handle("resize", [.double(size.width), .double(size.height), .double(progress), .bool(animated ?? false)])
        if progress < 1 && opening != nil {
            opening = nil
            screen.set("loadingId", .null)
        }
        if animated == nil && view.hasPendingUpdate { view.updateNow() }
    }

    private func followUpload() {
        let peerId = context.peerId
        uploadDisposable.set((context.engine.messages.allStoriesUploadProgress()
            |> map { $0[peerId] }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self else { return }
                if self.isUploading, value == nil { self.screen.set("uploadDoneAt", .double(PlatformClock.now)) }
                self.isUploading = value != nil
                self.screen.set("upload", value.map { .double(Double($0)) } ?? .null)
            }))
    }

    private func open(_ peerId: EnginePeer.Id, id: String) {
        guard actions.storyReveal.fraction == 1 else { return }
        actions.openStory(.init(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak self] peerId, _, _ in
            self?.sourceView(peerId).map(ObjectIdentifier.init)
        }, setProgress: { [weak self] signal in
            self?.opening = peerId
            self?.screen.set("loadingId", .null)
            trackStoryOpening(signal) { [weak self] loading in
                guard let self, self.opening == peerId else { return }
                self.screen.set("loadingId", loading ? .string(id) : .null)
            }
        }), false, isArchive)
    }

    private func sourceView(_ peerId: EnginePeer.Id) -> PlatformHost? {
        guard peer(peerId) != nil else { return nil }
        let key = String(peerId.toInt64())
        screen.handle("bringIntoView", [.string(key)])
        view.updateNow()
        let id = "story-avatar-" + key
        return view.pageRect(id: id)?.intersects(view.bounds) == true ? view.interactionView(id: id) : nil
    }

    private func menu(_ peer: EnginePeer, id: String) {
        guard actions.storyReveal.fraction == 1, view.window != nil, !LoomMenuPresenter.isShown else { return }
        let channel = peer._asPeer() as? TelegramChannel
        let user = peer._asPeer() as? TelegramUser
        let broadcast = if case .broadcast? = channel?.info { true } else { false }
        let input = Value.record([
            "owner": .bool(peer.id == context.peerId), "service": .bool(peer.isService), "channel": .bool(broadcast),
            "supergroup": .bool(channel != nil && !broadcast), "archived": .bool(user?.storiesHidden ?? channel?.storiesHidden ?? false),
        ])
        menuRevision &+= 1
        let revision = menuRevision
        menuAction = { [context] action in
            Self.performStoryMenuAction(action, peer: peer, context: context)
        }
        let event = view.menuInput ?? Platform.current.input.currentEvent
        var options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: "story-card-" + id))
        options.onClose = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.menuRevision == revision else { return }
                self.menuAction = nil
            }
        }
        view.withMenu(options) { _ = screen.handle("storyMenuItems", [input]) }
        if !LoomMenuPresenter.isShown { menuAction = nil }
    }
}

private final class StoryStripImages: LoomImageSource {
    let avatars: any LoomPeerAvatarSource
    private var cachedLiveBadge: (theme: TelegramPresentationTheme, scale: CGFloat, image: LoomPixelImage, size: CGSize)?

    init(context: any AccountContextProtocol) {
        avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, roundsForumAvatars: true, placeholderFont: { .avatar($0.width < 30 ? 7 : 15) })
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("story-strip-") }

    func liveBadge(for theme: TelegramPresentationTheme) -> (image: LoomPixelImage, size: CGSize) {
        let scale = System.backingScale
        if let cachedLiveBadge, cachedLiveBadge.theme === theme, cachedLiveBadge.scale == scale {
            return (cachedLiveBadge.image, cachedLiveBadge.size)
        }
        let image = generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background)
        let size = image.backingSize
        cachedLiveBadge = (theme, scale, image, size)
        return (image, size)
    }

    func loadImage(_ name: String, size _: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("story-strip-live:") {
            update(liveBadge(for: theme).image, false)
            return nil
        }
        let fields = name.split(separator: ":")
        guard fields.count == 3, fields[0] == "story-strip-avatar", let side = Int(fields[1]), let id = Int64(fields[2]) else { return nil }
        let size = CGSize(width: side, height: side)
        return avatars.loadImage(LoomPeerAvatars.name(EnginePeer.Id(id)), size: size, scale: scale, update: update)
    }
}

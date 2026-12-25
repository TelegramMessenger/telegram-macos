import PlatformServices; import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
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
    private var item: StoryListChatListRowItem?
    private var entries: [StoryStripEntry] = []
    private var isUploading = false
    private var opening: (id: String, token: UUID)?
    private var lastTheme: TelegramPresentationTheme?
    private var themeVersion = 0

    var view: LoomView { screen.view }

    init?(frame: NSRect, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil) {
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.context = context
        images = StoryStripImages(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.stories-strip", bundle: .module), environment: environment, account: context, frame: frame, images: images) else { return nil }
        self.screen = screen
        view.runtime.set("composeShader", .bool(LoomShaders.isAvailable))
        view.layer?.masksToBounds = false
        view.horizontalScrollClaim = { [weak self] point in
            guard let self, let item = self.item, item.progress > 0 else { return false }
            return self.view.bounds.contains(self.view.convert(point, from: nil))
        }
        screen.onEvent = { [weak self] event, args in self?.handle(event, args.first?.asString ?? "") }
    }

    deinit {
        uploadDisposable.dispose()
    }

    private func handle(_ event: String, _ id: String) {
        let entry = entries.first { $0.id == id }
        switch (event, entry) {
        case ("reveal", _): item?.reveal()
        case ("loadMore", _): context.account.filteredStorySubscriptionsContext?.loadMore()
        case ("storyMenuSelection", _): menuAction?(id)
        case let ("open", entry?): open(entry)
        case let ("compose", entry?): AppActions.perform(.featureShowStoryCreator, context, (context.window, sourceView(entry.story.peer.id), nil))
        case let ("menu", entry?): menu(entry)
        default: break
        }
    }

    func set(item: StoryListChatListRowItem, size: CGSize? = nil, animated: Bool) {
        let previous = self.item, title = L.storyList.myStory
        self.item = item
        let changed = previous?.state != item.state || previous?.state.accountItem?.hasPending != item.state.accountItem?.hasPending
            || previous?.isArchive != item.isArchive || previous?.showsAddStory != item.showsAddStory || entries.first.map { $0.mine && $0.title != title } == true
        if lastTheme !== theme {
            lastTheme = theme
            themeVersion &+= 1
            let badge = images.liveBadge(for: theme).size
            view.runtime.set("themeVersion", .int(themeVersion))
            view.runtime.set("liveBadge", .list([.double(Double(badge.width)), .double(Double(badge.height))]))
        }
        view.runtime.set("backingScale", .double(Double(view.window?.backingScaleFactor ?? System.backingScale)))
        view.runtime.set("systemScale", .double(Double(System.backingScale)))
        view.runtime.set("composes", .bool(item.showsAddStory))
        let size = CGSize(width: max(300, size?.width ?? view.frame.width), height: size?.height ?? item.height)
        if view.frame.size != size { view.setFrameSize(size) }
        screen.handle("resize", [.double(Double(size.width)), .double(Double(size.height)), .double(Double(item.progress)), .bool(animated && changed)])
        if changed {
            entries = StoryStripEntry.all(item.state, account: item.displayedAccountItem, showsAddStory: item.showsAddStory, accountTitle: title, title: { $0.compactDisplayTitle })
            images.avatars.replacePeers(entries.map { $0.story.peer._asPeer() })
            screen.handle("show", [.list(entries.map(\.record)), .bool(item.state.hasMoreToken != nil)])
        }
        if item.progress < 1 || opening.map({ pending in !entries.contains { $0.id == pending.id } }) == true {
            opening = nil
            view.runtime.set("loadingId", .null)
        }
        if view.hasPendingUpdate { view.updateNow() }
        if previous == nil, !item.isArchive { followUpload() }
    }

    private func followUpload() {
        let peerId = context.peerId
        uploadDisposable.set((context.engine.messages.allStoriesUploadProgress()
            |> map { $0[peerId] }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self else { return }
                if self.isUploading, value == nil { self.view.runtime.set("uploadDoneAt", .double(PlatformClock.now)) }
                self.isUploading = value != nil
                self.view.runtime.set("upload", value.map { .double(Double($0)) } ?? .null)
            }))
    }

    private func open(_ entry: StoryStripEntry) {
        guard let item, item.progress == 1 else { return }
        item.open(.init(peerId: entry.story.peer.id, id: nil, messageId: nil, transitionSlot: { [weak self] peerId, _, _ in
            self?.sourceView(peerId).map(ObjectIdentifier.init)
        }, setProgress: { [weak self] signal in
            self?.trackOpening(signal, id: entry.id)
        }), false, item.isArchive)
    }

    private func trackOpening(_ signal: Signal<Never, NoError>, id: String) {
        guard item?.progress == 1, entries.contains(where: { $0.id == id }) else { return }
        let token = UUID()
        opening = (id, token)
        view.runtime.set("loadingId", .null)
        ChatListLoomRows.updateStoryOpeningProgress(signal) { [weak self] loading in
            guard let self, self.opening?.token == token else { return }
            if !loading { self.opening = nil }
            self.view.runtime.set("loadingId", loading ? .string(id) : .null)
        }
    }

    private func sourceView(_ peerId: PeerId) -> PlatformHost? {
        guard let entry = entries.first(where: { $0.story.peer.id == peerId }) else { return nil }
        screen.handle("bringIntoView", [.string(entry.id)])
        view.updateNow()
        let id = "story-avatar-" + entry.id
        guard let element = view.element(id: id), view.rect(of: element).intersects(view.bounds) else { return nil }
        return view.interactionView(id: id)
    }

    private func menu(_ entry: StoryStripEntry) {
        guard item?.progress == 1, view.window != nil, !LoomMenuPresenter.isShown else { return }
        let input = entry.menu(account: context.peerId)
        menuRevision &+= 1
        let revision = menuRevision
        menuAction = { [context] action in
            StoryListChatListRowItem.performStoryMenuAction(action, peer: entry.story.peer, context: context)
        }
        let event = view.menuInput ?? Platform.current.input.currentEvent
        var options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: "story-card-" + entry.id))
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
        return avatars.loadImage(LoomPeerAvatars.name(PeerId(id)), size: size, scale: scale, update: update)
    }
}

import PlatformServices; import Foundation
import StoryStripInput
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
    private let scrollView = ScrollView(frame: .zero)
    private let documentView = LoomHostView(frame: .zero)
    private let images: StoryStripImages
    private let uploadDisposable = MetaDisposable()
    private var menuRevision = 0
    private var menuAction: ((String) -> Void)?
    private var screen: LoomEmbeddedScreen!
    private var item: StoryListChatListRowItem?
    private var entries: [StoryStripEntry] = []
    private var uploadProgress: Float?
    private var uploadDoneAt: TimeInterval?
    private var composeReturn: Value = .null
    private var opening: (id: String, token: UUID)?
    private var loadingId: String?
    private var size = CGSize.zero
    private var progress: CGFloat = 0
    private var expandedOffset: CGFloat = 0
    private var applyingOffset = false
    private var router = StoryStripScrollRouter()
    private var composeDistance: CGFloat = 0
    private var composeAnimation: LoomTween?
    private var lastTheme: TelegramPresentationTheme?
    private var lastMyStoryTitle: String?
    private var themeVersion = 0
    private var visibleRange: Range<Int>?

    private static let avatarDiameter: CGFloat = 52

    var forwardVerticalScroll: ((PlatformInputEvent) -> Void)?
    var view: ScrollView { scrollView }

    init?(frame: NSRect, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil) {
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        LoomShaders.register(bundle: .module)
        self.context = context
        self.images = StoryStripImages(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.stories-strip", bundle: .module), environment: environment, account: context, frame: frame.size.bounds, images: images) else { return nil }
        self.screen = screen
        screen.view.runtime.set("composeShader", .bool(LoomShaders.isAvailable))
        scrollView.frame = frame
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.background = .clear
        scrollView.clips = false
        documentView.layer?.masksToBounds = false
        screen.view.layer?.masksToBounds = false
        scrollView.documentView = documentView
        documentView.addSubview(screen.view)
        screen.onEvent = { [weak self] event, args in
            guard let self else { return }
            if event == "reveal" {
                self.item?.reveal()
            } else if event == "storyMenuSelection", let id = args.first?.asString {
                self.menuAction?(id)
            } else if let id = args.first?.asString, let entry = self.entries.first(where: { $0.id == id }) {
                if event == "open" { self.open(entry) }
                if event == "compose", self.progress == 1, entry.mine { self.openComposer(entry, pulled: false) }
                if event == "menu" { self.menu(entry) }
            }
        }
        scrollView.applyExternalScroll = { [weak self] event in self?.route(event) ?? false }
        screen.view.horizontalScrollClaim = { [weak self] point in
            guard let self, self.progress > 0 else { return false }
            return self.scrollView.bounds.contains(self.scrollView.convert(point, from: nil))
        }
        scrollView.onScroll = { [weak self] in self?.didScroll() }
    }

    deinit {
        uploadDisposable.dispose()
    }

    func set(item: StoryListChatListRowItem, size: CGSize? = nil, animated: Bool) {
        let myStoryTitle = L.storyList.myStory
        let changed = self.item?.state != item.state || self.item?.state.accountItem?.hasPending != item.state.accountItem?.hasPending
            || self.item?.isArchive != item.isArchive || self.item?.showsAddStory != item.showsAddStory
        let previousProgress = progress
        let first = self.item == nil
        self.item = item
        self.size = CGSize(width: max(300, size?.width ?? view.frame.width), height: size?.height ?? item.height)
        self.progress = item.progress
        if changed || lastTheme !== theme || lastMyStoryTitle != myStoryTitle {
            lastMyStoryTitle = myStoryTitle
            if lastTheme !== theme {
                lastTheme = theme
                themeVersion &+= 1
            }
            entries = StoryStripEntry.all(item.state, account: item.displayedAccountItem, showsAddStory: item.showsAddStory, accountTitle: myStoryTitle, title: { $0.compactDisplayTitle })
            images.avatars.replacePeers(entries.map { $0.story.peer._asPeer() })
            if item.state.hasMoreToken != nil, CGFloat(entries.count) * 70 < self.size.width * 10 {
                context.account.filteredStorySubscriptionsContext?.loadMore()
            }
        }
        if progress < 1 || opening.map({ pending in !entries.contains(where: { $0.id == pending.id }) }) == true {
            opening = nil
            loadingId = nil
        }
        if progress < 1 {
            composeAnimation = nil
            composeDistance = 0
        }
        if progress != previousProgress, progress == 0 { expandedOffset = 0 }
        let desired = floorToScreenPixels(backingScale, expandedOffset * progress)
        render(animated: animated && changed, desiredOffset: desired)
        if first, !item.isArchive {
            let peerId = context.peerId
            uploadDisposable.set((context.engine.messages.allStoriesUploadProgress()
                |> map { $0[peerId] }
                |> distinctUntilChanged
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    guard let self, self.uploadProgress != value else { return }
                    let finished = self.uploadProgress != nil && value == nil
                    self.uploadProgress = value
                    if finished { self.uploadDoneAt = PlatformClock.now }
                    self.render(animated: false)
                }))
        }
    }

    private var backingScale: CGFloat { view.window?.backingScaleFactor ?? System.backingScale }

    private var layout: StoryStripLayout {
        let count = item?.itemsCount ?? 0
        return StoryStripLayout(count: entries.count, total: count, compact: item?.compactItemsCount ?? count, hasAccount: entries.first?.mine == true,
                                size: size, progress: progress, scale: System.backingScale)
    }

    private var composeScale: CGFloat {
        let layout = self.layout
        return layout.avatar(in: layout.frame(0)).width / Self.avatarDiameter
    }

    private func render(animated: Bool, desiredOffset: CGFloat? = nil, visibleRangeOnly: Bool = false) {
        guard item != nil else { return }
        let view = screen.view
        let layout = self.layout
        let width = layout.width
        let documentSize = CGSize(width: width, height: size.height)
        applyingOffset = true
        if scrollView.frame.size != size { scrollView.setFrameSize(size) }
        if documentView.frame.size != documentSize { documentView.setFrameSize(documentSize) }
        applyingOffset = false
        if let desiredOffset, abs(scrollView.offset.x - desiredOffset) >= 0.5 { setOffset(desiredOffset) }
        let viewport = scrollView.documentVisibleRect
        let composeShift = composeDistance * (entries.first?.mine == true ? composeScale : 0)
        let range = layout.visible(in: viewport)
        if visibleRangeOnly, range == visibleRange { return }
        visibleRange = range
        let visibleStories = range.prefix(256)
        let upload = uploadProgress.map {
            StoryStripEntry.Upload(share: $0, percent: NumberFormatter.localizedString(from: NSNumber(value: min(1, max(0, $0))), number: .percent))
        }
        let records = visibleStories.map { index -> Value in
            let entry = entries[index]
            return entry.record(layout, at: index, shift: composeShift, live: entry.story.hasLiveItems ? images.liveBadge(for: theme).size : .zero,
                                isLoading: loadingId == entry.id, upload: upload)
        }
        view.runtime.set("themeVersion", .int(themeVersion))
        view.runtime.set("backingScale", .double(backingScale))
        view.runtime.set("systemScale", .double(System.backingScale))
        view.runtime.set("stories", .list(records))
        view.runtime.set("stripWidth", .double(width))
        view.runtime.set("stripHeight", .double(size.height))
        view.runtime.set("progress", .double(progress))
        view.runtime.set("smoothText", .bool(backingScale == 1))
        view.runtime.set("animated", .bool(animated))
        view.runtime.set("composeDistance", .double(composeDistance))
        view.runtime.set("uploadDoneAt", uploadDoneAt.map(Value.double) ?? .null)
        view.runtime.set("composeReturn", composeReturn)
        let documentFrame = CGRect(origin: .zero, size: documentSize)
        if view.frame != documentFrame { view.frame = documentFrame }
        if view.hasPendingUpdate { view.updateNow() }
    }

    private func didScroll() {
        guard !applyingOffset, progress == 1 else { return }
        expandedOffset = scrollView.offset.x
        render(animated: false, visibleRangeOnly: true)
        if let item, item.state.hasMoreToken != nil, scrollView.documentVisibleRect.maxX >= layout.width - 70 {
            context.account.filteredStorySubscriptionsContext?.loadMore()
        }
    }

    private func setOffset(_ offset: CGFloat) {
        applyingOffset = true
        scrollView.offset = NSPoint(x: offset, y: 0)
        applyingOffset = false
    }

    private func storyStripPhase(_ phase: PlatformScrollPhase) -> StoryStripPhase {
        switch phase { case .none: return .none; case .mayBegin: return .mayBegin; case .began: return .began; case .active: return .changed; case .ended: return .ended; case .cancelled: return .cancelled }
    }

    private func route(_ event: PlatformInputEvent) -> Bool {
        guard let forwardVerticalScroll else { return false }
        if event.scrollPhase == .mayBegin || event.scrollPhase == .began, composeDistance > 0 {
            setComposeDistance(0, animated: false)
        }
        let route = router.route(phase: storyStripPhase(event.scrollPhase), momentum: storyStripPhase(event.momentumScrollPhase), dx: event.scrollingDeltaX,
                                 dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                 expanded: progress >= 1, time: event.timestamp,
                                 composeAtLeadingEdge: item?.showsAddStory == true && entries.first?.mine == true && scrollView.offset.x <= 0.5)
        switch route {
        case .forward: forwardVerticalScroll(event)
        case .ignore: break
        case .native: return false
        case let .scrollHorizontally(delta):
            if let offset = StoryStripScrollRouter.wheelOffset(current: scrollView.offset.x, delta: delta, limit: layout.width - size.width) {
                setOffset(floorToScreenPixels(backingScale, offset))
                didScroll()
            } else {
                forwardVerticalScroll(event)
            }
        case let .composePull(distance, open):
            if open, let entry = entries.first, entry.mine {
                openComposer(entry, pulled: true)
            } else {
                setComposeDistance(distance, animated: event.scrollPhase == .ended || event.scrollPhase == .cancelled)
            }
        }
        return true
    }

    private func setComposeDistance(_ distance: CGFloat, animated: Bool) {
        if animated, composeAnimation != nil { return }
        composeAnimation = nil
        if animated, composeDistance > 0 {
            composeAnimation = LoomTween(duration: 0.2, from: composeDistance, to: distance, curve: .timing("easeInOut"), update: { [weak self] value in
                self?.setComposeDistanceImmediately(value)
            }, completion: { [weak self] in self?.composeAnimation = nil })
        } else {
            setComposeDistanceImmediately(distance)
        }
    }

    private func setComposeDistanceImmediately(_ distance: CGFloat) {
        composeDistance = distance
        render(animated: false)
    }

    private func openComposer(_ entry: StoryStripEntry, pulled: Bool) {
        if pulled {
            let shift = composeDistance * composeScale
            composeReturn = .record(["at": .double(PlatformClock.now), "shift": .double(shift), "id": .string(entry.id)])
            setComposeDistance(0, animated: false)
        }
        AppActions.perform(.featureShowStoryCreator, context, (context.window, sourceView(entry.story.peer.id), nil))
    }

    private func open(_ entry: StoryStripEntry) {
        guard progress == 1, let item else { return }
        item.open(.init(peerId: entry.story.peer.id, id: nil, messageId: nil, transitionSlot: { [weak self] peerId, _, _ in
            self?.sourceView(peerId).map(ObjectIdentifier.init)
        }, setProgress: { [weak self] signal in
            self?.trackOpening(signal, id: entry.id)
        }), false, item.isArchive)
    }

    private func trackOpening(_ signal: Signal<Never, NoError>, id: String) {
        guard progress == 1, entries.contains(where: { $0.id == id }) else { return }
        let token = UUID()
        opening = (id, token)
        setLoadingId(nil)
        ChatListLoomRows.updateStoryOpeningProgress(signal) { [weak self] loading in
            guard let self, self.opening?.token == token else { return }
            if !loading { self.opening = nil }
            self.setLoadingId(loading ? id : nil)
        }
    }

    private func setLoadingId(_ id: String?) {
        guard loadingId != id else { return }
        loadingId = id
        render(animated: false)
    }

    private func sourceView(_ peerId: PeerId) -> PlatformHost? {
        guard let index = entries.firstIndex(where: { $0.story.peer.id == peerId }) else { return nil }
        let layout = self.layout
        let frame = layout.frame(index)
        if progress >= 1, !scrollView.documentVisibleRect.contains(frame) {
            setOffset(min(max(frame.midX - size.width / 2, 0), max(0, layout.width - size.width)))
            didScroll()
        }
        let id = "story-avatar-" + entries[index].id
        guard let element = screen.view.element(id: id), screen.view.rect(of: element).intersects(scrollView.documentVisibleRect) else { return nil }
        return screen.view.interactionView(id: id)
    }

    private func menu(_ entry: StoryStripEntry) {
        let view = screen.view
        guard progress == 1, let context = item?.context, view.window != nil, !LoomMenuPresenter.isShown else { return }
        let input = entry.menu(account: context.peerId)
        menuRevision &+= 1
        let revision = menuRevision
        menuAction = { action in
            StoryListChatListRowItem.performStoryMenuAction(action, peer: entry.story.peer, context: context)
        }
        let event = view.menuEvent ?? Platform.current.input.currentEvent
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

import Cocoa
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
import LoomAppKit; import FoundationUtils

final class ChatListStoriesStrip {
    private struct Entry {
        let story: EngineStorySubscriptions.Item
        let title: String
        let mine: Bool
        let opensComposer: Bool

        init(story: EngineStorySubscriptions.Item, title: String, mine: Bool, opensComposer: Bool) {
            self.story = story
            self.title = title
            self.mine = mine
            self.opensComposer = opensComposer
        }

        var id: String { String(story.peer.id.toInt64()) }
    }

    private let context: any AccountContextProtocol
    private let scrollView = ScrollView(frame: .zero)
    private let documentView = View(frame: .zero)
    private let images: StoryStripImages
    private let uploadDisposable = MetaDisposable()
    private var menuRevision = 0
    private var menuAction: ((String) -> Void)?
    private var screen: LoomEmbeddedScreen!
    private var observer: NSObjectProtocol?
    private var item: StoryListChatListRowItem?
    private var entries: [Entry] = []
    private var uploadProgress: Float?
    private var uploadDoneAt: CFTimeInterval?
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

    private static func badgeCutoutFrame(in avatar: CGRect, backingScale: CGFloat) -> CGRect {
        let scale = avatar.width / avatarDiameter
        let pixel = 1 / backingScale
        let size = (18 + pixel * 2) * scale
        return CGRect(x: avatar.maxX - size + pixel * scale, y: avatar.maxY - size + (pixel - 1) * scale,
                      width: size, height: size)
    }

    private static func composerAvatarMask(size: CGSize, backingScale: CGFloat) -> Value {
        let bounds = CGRect(origin: .zero, size: size)
        let path = CGMutablePath()
        path.addEllipse(in: bounds)
        path.addEllipse(in: Self.badgeCutoutFrame(in: bounds, backingScale: backingScale))
        var data = ""
        func coordinates(_ point: CGPoint) -> String { "\(point.x) \(point.y)" }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: data += "M" + coordinates(points[0])
            case .addCurveToPoint: data += "C" + coordinates(points[0]) + " " + coordinates(points[1]) + " " + coordinates(points[2])
            case .closeSubpath: data += "Z"
            default: break
            }
        }
        return .record(["path": .string(data), "fillRule": .string("evenOdd")])
    }

    var forwardVerticalScroll: ((NSEvent) -> Void)?
    var view: NSView { scrollView }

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
        scrollView.layer?.masksToBounds = false
        scrollView.contentView.layer?.masksToBounds = false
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
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: nil) { [weak self] _ in
            self?.didScroll()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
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
            entries = []
            if let accountStory = item.displayedAccountItem {
                entries.append(Entry(story: accountStory, title: myStoryTitle, mine: true,
                                     opensComposer: item.showsAddStory && accountStory.storyCount == 0 && !accountStory.hasPending))
            }
            entries += item.state.items.filter { $0.storyCount > 0 }.map {
                Entry(story: $0, title: $0.peer._asPeer().compactDisplayTitle, mine: false, opensComposer: false)
            }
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
                    if finished { self.uploadDoneAt = CACurrentMediaTime() }
                    self.render(animated: false)
                }))
        }
    }

    private var backingScale: CGFloat { view.window?.backingScaleFactor ?? System.backingScale }

    private var focusRange: Range<Int> {
        guard let item else { return 0 ..< 0 }
        let count = item.itemsCount
        if item.compactItemsCount < count {
            return 1 ..< (1 + min(3, item.compactItemsCount))
        }
        return entries.first?.mine == true && count > 3 ? 1 ..< 4 : 0 ..< min(3, count)
    }

    private func frame(at index: Int, progress: CGFloat) -> CGRect {
        let focus = focusRange
        let width = 24 + 26 * progress
        let height = 24 + 42 * progress
        let count = CGFloat(entries.count)
        let gap = max(10, (size.width - 50 * count) / (count + 1))
        let reduce = index < focus.lowerBound || index >= focus.upperBound
        let factor = reduce ? 1 - (1 - progress) / 2 : 1
        let x: CGFloat
        if index < focus.lowerBound {
            x = CGFloat(index) * width + gap * CGFloat(index + 1)
        } else {
            let relative = CGFloat(index - focus.lowerBound)
            let collapsed = (1 - progress) * (relative * width + 13 - relative * width / 2)
            let expanded = (CGFloat(index) * width + gap * CGFloat(index + 1)) * progress
            let excess = max(0, index - focus.upperBound)
            x = collapsed + expanded - gap * CGFloat(excess) * (1 - progress)
        }
        return CGRect(x: x, y: (size.height - height * factor) / 2, width: width * factor, height: height * factor).toScreenPixel
    }

    private func avatarFrame(in frame: CGRect) -> CGRect {
        let side = frame.width - 6 + (1 - progress) * (System.backingScale == 1 ? 2 : 1)
        return CGRect(x: floorToScreenPixels((frame.width - side) / 2), y: floorToScreenPixels(3 - (1 - progress) * 0.5), width: side, height: side)
    }

    private var contentWidth: CGFloat {
        guard !entries.isEmpty else { return size.width }
        return max(size.width, frame(at: entries.count - 1, progress: progress).maxX + 10)
    }

    private func render(animated: Bool, desiredOffset: CGFloat? = nil, visibleRangeOnly: Bool = false) {
        guard item != nil else { return }
        let view = screen.view
        let width = contentWidth
        let documentSize = CGSize(width: width, height: size.height)
        applyingOffset = true
        if scrollView.frame.size != size { scrollView.setFrameSize(size) }
        if documentView.frame.size != documentSize { documentView.setFrameSize(documentSize) }
        applyingOffset = false
        if let desiredOffset, abs(scrollView.contentView.bounds.minX - desiredOffset) >= 0.5 { setOffset(desiredOffset) }
        let viewport = scrollView.documentVisibleRect
        let composeShift = composeDistance * (entries.first?.mine == true ? avatarFrame(in: frame(at: 0, progress: progress)).width / Self.avatarDiameter : 0)
        let visible = entries.indices.filter { viewport.intersects(frame(at: $0, progress: 1)) }
        let range = visible.first.flatMap { first in visible.last.map { max(0, first - 1) ..< min(entries.count, $0 + 2) } } ?? entries.indices
        if visibleRangeOnly, range == visibleRange { return }
        visibleRange = range
        let visibleStories = range.prefix(256)
        let uploadPercent = uploadProgress.map { NumberFormatter.localizedString(from: NSNumber(value: min(1, max(0, $0))), number: .percent) }
        let records = visibleStories.map { index -> Value in
            let entry = entries[index]
            let story = entry.story
            let frame = frame(at: index, progress: progress)
            let avatar = avatarFrame(in: frame)
            let badge = entry.opensComposer && (!entry.mine || uploadPercent == nil) && progress > 0
            let live = story.hasLiveItems ? images.liveBadge(for: theme).size : .zero
            return .record([
                "id": .string(entry.id), "title": .string(entry.title),
                "mine": .bool(entry.mine), "opensComposer": .bool(entry.opensComposer), "focused": .bool(focusRange.contains(index)),
                "uploadPercent": (entry.mine ? uploadPercent : nil).map(Value.string) ?? .null,
                "upload": (entry.mine ? uploadProgress : nil).map { .double(Double($0)) } ?? .null,
                "x": .double(frame.minX + composeShift), "y": .double(frame.minY), "width": .double(frame.width), "height": .double(frame.height),
                "avatarMask": badge ? Self.composerAvatarMask(size: avatar.size, backingScale: backingScale) : .null,
                "avatarX": .double(avatar.minX), "avatarY": .double(avatar.minY), "avatarSize": .double(avatar.width),
                "liveWidth": .double(live.width), "liveHeight": .double(live.height),
                "loading": .bool(loadingId == entry.id), "storyCount": .int(story.storyCount), "unseenCount": .int(story.unseenCount),
                "unseen": .bool(story.hasUnseen), "closeFriends": .bool(story.hasUnseenCloseFriends), "live": .bool(story.hasLiveItems)
            ])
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
        expandedOffset = scrollView.contentView.bounds.minX
        render(animated: false, visibleRangeOnly: true)
        if let item, item.state.hasMoreToken != nil, scrollView.documentVisibleRect.maxX >= contentWidth - 70 {
            context.account.filteredStorySubscriptionsContext?.loadMore()
        }
    }

    private func setOffset(_ offset: CGFloat) {
        applyingOffset = true
        scrollView.contentView.scroll(to: NSPoint(x: offset, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        applyingOffset = false
    }

    private func route(_ event: NSEvent) -> Bool {
        guard let forwardVerticalScroll else { return false }
        if event.phase == .mayBegin || event.phase == .began, composeDistance > 0 {
            setComposeDistance(0, animated: false)
        }
        let route = router.route(phase: StoryStripPhase(event.phase), momentum: StoryStripPhase(event.momentumPhase), dx: event.scrollingDeltaX,
                                 dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                 expanded: progress >= 1, time: event.timestamp,
                                 composeAtLeadingEdge: item?.showsAddStory == true && entries.first?.mine == true && scrollView.contentView.bounds.minX <= 0.5)
        switch route {
        case .forward: forwardVerticalScroll(event)
        case .ignore: break
        case .native: return false
        case let .scrollHorizontally(delta):
            if let offset = StoryStripScrollRouter.wheelOffset(current: scrollView.contentView.bounds.minX, delta: delta, limit: contentWidth - size.width) {
                setOffset(floorToScreenPixels(backingScale, offset))
                didScroll()
            } else {
                forwardVerticalScroll(event)
            }
        case let .composePull(distance, open):
            if open, let entry = entries.first, entry.mine {
                openComposer(entry, pulled: true)
            } else {
                setComposeDistance(distance, animated: event.phase == .ended || event.phase == .cancelled)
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

    private func openComposer(_ entry: Entry, pulled: Bool) {
        if pulled {
            let shift = composeDistance * avatarFrame(in: frame(at: 0, progress: progress)).width / Self.avatarDiameter
            composeReturn = .record(["at": .double(CACurrentMediaTime()), "shift": .double(shift), "id": .string(entry.id)])
            setComposeDistance(0, animated: false)
        }
        AppActions.perform(.featureShowStoryCreator, context, (context.window, sourceView(entry.story.peer.id)))
    }

    private func open(_ entry: Entry) {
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

    private func sourceView(_ peerId: PeerId) -> NSView? {
        guard let index = entries.firstIndex(where: { $0.story.peer.id == peerId }) else { return nil }
        let frame = frame(at: index, progress: progress)
        if progress >= 1, !scrollView.documentVisibleRect.contains(frame) {
            setOffset(min(max(frame.midX - size.width / 2, 0), max(0, contentWidth - size.width)))
            didScroll()
        }
        let id = "story-avatar-" + entries[index].id
        guard let element = screen.view.element(id: id), screen.view.rect(of: element).intersects(scrollView.documentVisibleRect) else { return nil }
        return screen.view.interactionView(id: id)
    }

    private func menu(_ entry: Entry) {
        let view = screen.view
        guard progress == 1, let context = item?.context, view.window != nil, !LoomMenuPresenter.isShown else { return }
        let enginePeer = entry.story.peer
        let peer = enginePeer._asPeer()
        let input: Value = .record([
            "owner": .bool(enginePeer.id == context.peerId),
            "service": .bool(enginePeer.isService),
            "channel": .bool(peer.isChannel),
            "supergroup": .bool(peer.isSupergroup),
            "archived": .bool(peer.storyArchived),
        ])
        menuRevision &+= 1
        let revision = menuRevision
        menuAction = { action in
            StoryListChatListRowItem.performStoryMenuAction(action, peer: enginePeer, context: context)
        }
        let event = view.menuEvent ?? Platform.current.input.nativeEvent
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
    private var cachedLiveBadge: (theme: TelegramPresentationTheme, scale: CGFloat, image: CGImage, size: CGSize)?

    init(context: any AccountContextProtocol) {
        avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, roundsForumAvatars: true, placeholderFont: { .avatar($0.width < 30 ? 7 : 15) })
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("story-strip-") }

    func liveBadge(for theme: TelegramPresentationTheme) -> (image: CGImage, size: CGSize) {
        let scale = System.backingScale
        if let cachedLiveBadge, cachedLiveBadge.theme === theme, cachedLiveBadge.scale == scale {
            return (cachedLiveBadge.image, cachedLiveBadge.size)
        }
        let image = generateLiveStreamBadge(fontSize: 9.5, outerColor: theme.colors.background)
        let size = image.backingSize
        cachedLiveBadge = (theme, scale, image, size)
        return (image, size)
    }

    func loadImage(_ name: String, size _: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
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

extension StoryStripPhase {
    init(_ phase: NSEvent.Phase) {
        switch phase {
        case []: self = .none
        case .mayBegin: self = .mayBegin
        case .began: self = .began
        case .changed: self = .changed
        case .stationary: self = .stationary
        case .ended: self = .ended
        case .cancelled: self = .cancelled
        default: self = .other
        }
    }
}

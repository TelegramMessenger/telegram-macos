import Cocoa
import AvatarUI
import CoreText
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatListStoriesStrip {
    private struct Entry {
        let story: EngineStorySubscriptions.Item
        let title: String
        let titleWidth: CGFloat
        let mine: Bool
        let opensComposer: Bool

        init(story: EngineStorySubscriptions.Item, title: String, mine: Bool, opensComposer: Bool) {
            self.story = story
            self.title = title
            self.titleWidth = ChatListStoriesStrip.titleWidth(title)
            self.mine = mine
            self.opensComposer = opensComposer
        }

        var id: String { String(story.peer.id.toInt64()) }
    }

    private final class ContainerView: View, HorizontalScrollConsuming {
        var storyProgress: CGFloat = 0

        func consumesHorizontalScroll(atWindowPoint point: NSPoint) -> Bool {
            storyProgress > 0 && bounds.contains(convert(point, from: nil))
        }
    }

    private let context: any AccountContextProtocol
    private let containerView = ContainerView(frame: .zero)
    private let scrollView = ScrollView(frame: .zero)
    private let documentView = View(frame: .zero)
    private let images: StoryStripImages
    private let uploadDisposable = MetaDisposable()
    private let menuDisposable = MetaDisposable()
    private let menus = ChatListRowLoomMenu()
    private var screen: LoomEmbeddedScreen!
    private var observer: NSObjectProtocol?
    private var item: StoryListChatListRowItem?
    private var entries: [Entry] = []
    private var uploadProgress: Float?
    private weak var uploadingRing: RingGraphic?
    private var opening: (id: String, token: UUID)?
    private var loadingId: String?
    private var size = CGSize.zero
    private var progress: CGFloat = 0
    private var expandedOffset: CGFloat = 0
    private var applyingOffset = false
    private var router = StoryStripScrollRouter()
    private var composeDistance: CGFloat = 0
    private var composeAnimation: DisplayLinkAnimator?
    private var lastTheme: TelegramPresentationTheme?
    private var lastMyStoryTitle: String?
    private var themeVersion = 0
    private var visibleRange: Range<Int>?

    private static func titleWidth(_ title: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.normal(10)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: attributes))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
        guard width >= 55 else { return ceil(width) }
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let truncated = CTLineCreateTruncatedLine(line, 55, .end, ellipsis) ?? ellipsis
        return ceil(CTLineGetTypographicBounds(truncated, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(truncated))
    }

    private static func composerAvatarMask(size: CGSize, backingScale: CGFloat) -> Value {
        let bounds = CGRect(origin: .zero, size: size)
        let path = CGMutablePath()
        path.addEllipse(in: bounds)
        path.addEllipse(in: StoryComposePullLayer.badgeCutoutFrame(in: bounds, backingScale: backingScale))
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
    var view: NSView { containerView }

    init?(frame: NSRect, context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil) {
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.context = context
        self.images = StoryStripImages(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.stories-strip", bundle: .module), environment: environment, account: context, frame: frame.size.bounds, images: images, layers: { [weak self] element in
            self?.layer(for: element)
        }) else { return nil }
        self.screen = screen
        containerView.frame = frame
        containerView.layer?.masksToBounds = false
        containerView.addSubview(scrollView)
        scrollView.frame = frame.size.bounds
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
            } else if event == "storyMenuSelection", let id = args.first {
                self.menus.pick(id)
            } else if let id = args.first?.asString, let entry = self.entries.first(where: { $0.id == id }) {
                if event == "open" { self.open(entry) }
                if event == "menu" { self.menu(entry) }
            }
        }
        scrollView.applyExternalScroll = { [weak self] event in self?.route(event) ?? false }
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.clipView, queue: nil) { [weak self] _ in
            self?.didScroll()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        uploadDisposable.dispose()
        menuDisposable.dispose()
    }

    func set(item: StoryListChatListRowItem, size: CGSize? = nil, animated: Bool) {
        let myStoryTitle = L.storyList.myStory
        let changed = self.item?.state != item.state || self.item?.state.accountItem?.hasPending != item.state.accountItem?.hasPending
            || self.item?.isArchive != item.isArchive || self.item?.showsAddStory != item.showsAddStory
        let previousIds = animated && changed ? Set(entries.map(\.id)) : nil
        let previousProgress = progress
        let first = self.item == nil
        self.item = item
        self.size = CGSize(width: max(300, size?.width ?? view.frame.width), height: size?.height ?? item.height)
        self.progress = item.progress
        containerView.storyProgress = progress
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
        if let previousIds { animateInsertedStories(excluding: previousIds) }
        if first, !item.isArchive {
            let peerId = context.peerId
            uploadDisposable.set((context.engine.messages.allStoriesUploadProgress()
                |> map { $0[peerId] }
                |> distinctUntilChanged
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    guard let self, self.uploadProgress != value else { return }
                    let finished = self.uploadProgress != nil && value == nil
                    self.uploadProgress = value
                    self.uploadingRing?.setUploadProgress(value)
                    self.render(animated: false)
                    if finished { self.animateUploadCompletion(for: peerId) }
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
        if scrollView.frame.size != size { scrollView.frame = size.bounds }
        if documentView.frame.size != documentSize { documentView.setFrameSize(documentSize) }
        applyingOffset = false
        if let desiredOffset, abs(scrollView.documentOffset.x - desiredOffset) >= 0.5 { setOffset(desiredOffset) }
        let viewport = scrollView.documentVisibleRect
        let composeShift = composeDistance * (entries.first?.mine == true ? avatarFrame(in: frame(at: 0, progress: progress)).width / StoryComposePullLayer.avatarDiameter : 0)
        let visible = entries.indices.filter { viewport.intersects(frame(at: $0, progress: 1)) }
        let range = visible.first.flatMap { first in visible.last.map { max(0, first - 1) ..< min(entries.count, $0 + 2) } } ?? entries.indices
        if visibleRangeOnly, range == visibleRange { return }
        visibleRange = range
        let visibleStories = range.prefix(256)
        let uploadingTitle = L.storyChatListView.uploading
        let uploadingTitleWidth = uploadProgress == nil ? 0 : Self.titleWidth(uploadingTitle)
        let records = visibleStories.enumerated().map { position, index -> Value in
            let entry = entries[index]
            let frame = frame(at: index, progress: progress)
            let avatar = avatarFrame(in: frame)
            let focus = focusRange.contains(index)
            let uploading = entry.mine ? uploadProgress : nil
            let badge = entry.opensComposer && uploading == nil && progress > 0
            let badgeRect = StoryComposePullLayer.badgeFrame(in: avatar)
            let border = entry.story.hasUnseen ? 1.0 : 1.5
            let live = entry.story.hasLiveItems ? images.liveBadge(for: theme).size : .zero
            let title = uploading == nil ? entry.title : uploadingTitle
            let titleWidth = uploading == nil ? entry.titleWidth : uploadingTitleWidth
            let titleX = ((frame.width - titleWidth) / 2).rounded() + floorToScreenPixels(backingScale, titleWidth * (1 - progress) / 2)
            let accessibility = uploading == nil
                ? entry.title + (entry.opensComposer ? L.storyChatListView.addStoryAccessibilitySuffix : ", " + L.voiceOver.commonStory)
                : entry.title
            let value = uploading.map { NumberFormatter.localizedString(from: NSNumber(value: min(1, max(0, $0))), number: .percent) }
                ?? (entry.story.hasUnseen ? L.voiceOver.commonUnread : "")
            let story = entry.story
            let ringFlags = (story.hasUnseen ? 1 : 0) + (story.hasUnseenCloseFriends ? 2 : 0) + (story.hasLiveItems ? 4 : 0)
            let ringState = "story-strip-ring:\(entry.id):\(loadingId == entry.id ? 1 : 0):\(story.storyCount):\(story.unseenCount):\(ringFlags)"
            return .record([
                "id": .string(entry.id), "title": .string(title), "label": .string(accessibility), "accessibilityValue": .string(value),
                "nameColor": .string(entry.mine || entry.story.hasUnseen ? "text" : "secondary"),
                "x": .double(frame.minX + composeShift), "y": .double(frame.minY), "width": .double(frame.width), "height": .double(frame.height),
                "opacity": .double(focus ? 1 : progress), "z": .int(visibleStories.count - position + (focus ? 256 : 0)),
                "avatar": .string("story-strip-avatar:\(progress == 0 ? 24 : 44):\(entry.id)"),
                "avatarMask": badge ? Self.composerAvatarMask(size: avatar.size, backingScale: backingScale) : .null,
                "avatarX": .double(avatar.minX), "avatarY": .double(avatar.minY), "avatarSize": .double(avatar.width),
                "border": .double(entry.opensComposer ? 0 : border), "ring": .bool(!entry.opensComposer || uploading != nil), "ringZ": .int(position - 256),
                "titleX": .double(titleX), "titleY": .double(floorToScreenPixels(avatar.maxY + 3 + 4 * progress)),
                "badge": .string(badge ? "story-strip-badge:\(themeVersion)" : ""), "badgeX": .double(badgeRect.minX - avatar.minX),
                "badgeY": .double(badgeRect.minY - avatar.minY), "badgeSize": .double(badgeRect.width),
                "live": .string(live == .zero ? "" : "story-strip-live:\(themeVersion)"), "liveWidth": .double(live.width),
                "liveHeight": .double(live.height), "liveY": .double(avatar.maxY - floorToScreenPixels(live.height * 0.7)),
                "ringState": .string(ringState)
            ])
        }
        view.runtime.set("stories", .list(records))
        view.runtime.set("stripWidth", .double(width))
        view.runtime.set("stripHeight", .double(size.height))
        view.runtime.set("progress", .double(progress))
        view.runtime.set("smoothText", .bool(backingScale == 1))
        view.runtime.set("animated", .bool(animated))
        view.runtime.set("composeDistance", .double(composeDistance))
        let documentFrame = CGRect(origin: .zero, size: documentSize)
        if view.frame != documentFrame { view.frame = documentFrame }
        if view.hasPendingUpdate { view.updateNow() }
    }

    private func didScroll() {
        guard !applyingOffset, progress == 1 else { return }
        expandedOffset = scrollView.documentOffset.x
        render(animated: false, visibleRangeOnly: true)
        if let item, item.state.hasMoreToken != nil, scrollView.documentVisibleRect.maxX >= contentWidth - 70 {
            context.account.filteredStorySubscriptionsContext?.loadMore()
        }
    }

    private func setOffset(_ offset: CGFloat) {
        applyingOffset = true
        scrollView.clipView.scroll(to: NSPoint(x: offset, y: 0))
        scrollView.reflectScrolledClipView(scrollView.clipView)
        applyingOffset = false
    }

    private func route(_ event: NSEvent) -> Bool {
        guard let forwardVerticalScroll else { return false }
        if event.phase == .mayBegin || event.phase == .began, composeDistance > 0 {
            setComposeDistance(0, animated: false)
        }
        let route = router.route(phase: event.phase, momentumPhase: event.momentumPhase, dx: event.scrollingDeltaX,
                                 dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                 expanded: progress >= 1, time: event.timestamp,
                                 composeAtLeadingEdge: item?.showsAddStory == true && entries.first?.mine == true && scrollView.documentOffset.x <= 0.5)
        switch route {
        case .forward: forwardVerticalScroll(event)
        case .ignore: break
        case .native: return false
        case let .scrollHorizontally(delta):
            if let offset = StoryStripScrollRouter.wheelOffset(current: scrollView.documentOffset.x, delta: delta, limit: contentWidth - size.width) {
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
            composeAnimation = DisplayLinkAnimator(duration: 0.2, from: composeDistance, to: distance, timingFunction: CAMediaTimingFunction(name: .easeInEaseOut), update: { [weak self] value in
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
            let shift = composeDistance * avatarFrame(in: frame(at: 0, progress: progress)).width / StoryComposePullLayer.avatarDiameter
            setComposeDistance(0, animated: false)
            if shift > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let animation = CABasicAnimation(keyPath: "position.x")
                animation.fromValue = shift
                animation.toValue = 0
                animation.isAdditive = true
                animation.duration = 0.42
                animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.35, 1)
                for other in entries where other.id != entry.id {
                    for prefix in ["story-card-", "story-ring-frame-"] {
                        (screen.view.element(id: prefix + other.id)?.renderObject as? CALayer)?.add(animation, forKey: "storyComposerReturn")
                    }
                }
            }
        }
        AppActions.perform(.featureShowStoryCreator, context, (context.window, sourceView(entry.story.peer.id)))
    }

    private func open(_ entry: Entry) {
        guard progress == 1, let item else { return }
        if entry.opensComposer, uploadProgress == nil {
            openComposer(entry, pulled: false)
            return
        }
        item.open(.init(peerId: entry.story.peer.id, id: nil, messageId: nil, takeControl: { [weak self] peerId, _, _ in
            self?.sourceView(peerId)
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
        guard progress == 1, let item else { return }
        let event = screen.view.menuEvent ?? NSApp.currentEvent
        menuDisposable.set(item.storyMenuItems(peer: entry.story.peer).start(next: { [weak self] items in
            guard let self, self.progress == 1, self.entries.contains(where: { $0.id == entry.id }) else { return }
            let view = self.screen.view
            let options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: "story-card-" + entry.id))
            self.menus.present(items, in: view, options: options) { records in
                _ = self.screen.handle("storyMenuItems", [records])
            }
        }))
    }

    private func animateInsertedStories(excluding previousIds: Set<String>) {
        let scale = CABasicAnimation(keyPath: "transform")
        scale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        scale.duration = 0.2
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = 0
        alpha.duration = 0.2
        alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
        for entry in entries where !previousIds.contains(entry.id) {
            for prefix in ["story-card-", "story-ring-frame-"] {
                guard let layer = screen.view.element(id: prefix + entry.id)?.renderObject as? CALayer else { continue }
                let centerX = floorToScreenPixels(System.backingScale, layer.bounds.width / 2) - layer.anchorPoint.x * layer.bounds.width
                let centerY = floorToScreenPixels(System.backingScale, layer.bounds.height / 2) - layer.anchorPoint.y * layer.bounds.height
                var initial = CATransform3DMakeScale(0.1, 0.1, 1)
                initial.m41 = centerX * 0.9
                initial.m42 = centerY * 0.9
                scale.fromValue = NSValue(caTransform3D: initial)
                layer.add(scale, forKey: "storyInsertScale")
                layer.add(alpha, forKey: "storyInsertOpacity")
            }
        }
    }

    private func animateUploadCompletion(for peerId: PeerId) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, view.window != nil,
              let layer = screen.view.element(id: "story-avatar-" + String(peerId.toInt64()))?.renderObject as? CALayer else { return }
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1, 1.08, 1]
        pulse.keyTimes = [0, NSNumber(value: 0.2 / 0.35), 1]
        pulse.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
        pulse.duration = 0.35
        layer.add(pulse, forKey: "storyUploadComplete")
        if let title = screen.view.element(id: "story-title-" + String(peerId.toInt64()))?.renderObject as? CALayer {
            title.animateAlpha(from: 0, to: CGFloat(title.opacity), duration: 0.25)
        }
    }

    private func layer(for element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        if name == "story-strip-compose", let entry = entries.first, entry.mine {
            return ComposeGraphic(owner: self, opensComposer: entry.opensComposer)
        }
        let fields = name.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 6, fields[0] == "story-strip-ring", let entry = entries.first(where: { $0.id == fields[1] }) else { return nil }
        let graphic = RingGraphic(story: entry.story, uploadProgress: entry.mine ? uploadProgress : nil, loading: fields[2] == "1")
        if entry.mine { uploadingRing = graphic }
        return graphic
    }

    #if DEBUG
    var debugHorizontalOffset: CGFloat {
        scrollView.contentView.layer?.presentation()?.bounds.origin.x ?? scrollView.documentOffset.x
    }

    func debugFocusedAvatarRect(in coordinateView: NSView) -> CGRect? {
        guard let index = focusRange.first, entries.indices.contains(index),
              let element = screen.view.element(id: "story-avatar-" + entries[index].id) else { return nil }
        let frame = screen.view.rect(of: element)
        guard screen.view.visibleRect.contains(frame) else { return nil }
        return coordinateView.convert(frame, from: screen.view)
    }

    func debugResetHorizontalOffset() {
        expandedOffset = 0
        setOffset(0)
        render(animated: false)
    }
    #endif

    private final class RingGraphic: LoomHostedLayer {
        private let ring = AvatarStoryIndicatorComponent.IndicatorLayer()
        private let story: EngineStorySubscriptions.Item
        private let loading: Bool
        private var uploadProgress: Float?
        private var size = CGSize.zero
        private var revealProgress: CGFloat = 0

        init(story: EngineStorySubscriptions.Item, uploadProgress: Float?, loading: Bool) {
            self.story = story
            self.uploadProgress = uploadProgress
            self.loading = loading
        }

        var layer: CALayer { ring }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
            self.size = size
            revealProgress = CGFloat(element.style.value)
            redraw(transition: .immediate)
        }

        func setUploadProgress(_ uploadProgress: Float?) {
            guard self.uploadProgress != uploadProgress else { return }
            self.uploadProgress = uploadProgress
            if size.width > 0 {
                let transition: ContainedViewLayoutTransition = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .immediate : .animated(duration: 0.2, curve: .easeInOut)
                redraw(transition: transition)
            }
        }

        private func redraw(transition: ContainedViewLayoutTransition) {
            ring.update(component: .init(story: story, presentation: presentation, isRoundedRect: false),
                        availableSize: CGSize(width: size.width - 6, height: size.height - 6),
                        progress: revealProgress, transition: transition,
                        displayProgress: loading, uploadProgress: uploadProgress)
        }
    }

    private final class ComposeGraphic: LoomHostedLayer {
        let layer = CALayer()
        private weak var owner: ChatListStoriesStrip?
        private let effect: StoryComposePullLayer

        init(owner: ChatListStoriesStrip, opensComposer: Bool) {
            self.owner = owner
            let seen = theme.colors.isDark ? theme.colors.grayText : NSColor(rgb: 0xD8D8E1)
            effect = StoryComposePullLayer(avatarScale: 44 / StoryComposePullLayer.avatarDiameter, backingScale: owner.backingScale,
                                           accent: theme.colors.accent, foreground: theme.colors.underSelectedColor, text: theme.colors.text,
                                           title: L.storyChatListView.addStory, storyColors: opensComposer ? nil : (seen, seen))
            layer.addSublayer(effect)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard let owner else { return }
            let frame = owner.frame(at: 0, progress: owner.progress)
            let avatar = owner.avatarFrame(in: frame).offsetBy(dx: frame.minX, dy: frame.minY)
            let distance = CGFloat(element.style.value)
            let avatarScale = avatar.width / StoryComposePullLayer.avatarDiameter
            effect.update(distance: distance,
                          avatarCenter: CGPoint(x: avatar.midX + distance * avatarScale, y: avatar.midY),
                          captionCenterY: avatar.maxY + 13, avatarScale: avatarScale)
        }
    }
}

private final class StoryStripImages: LoomImageSource {
    let avatars: LoomPeerAvatars
    private var cachedLiveBadge: (theme: TelegramPresentationTheme, scale: CGFloat, image: CGImage, size: CGSize)?

    init(context: any AccountContextProtocol) {
        avatars = LoomPeerAvatars(account: context.account, fallback: nil, roundsForumAvatars: true, placeholderFont: { .avatar($0.width < 30 ? 7 : 15) })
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
        if name.hasPrefix("story-strip-badge:") {
            update(StoryComposePullLayer.badgeImage(avatarScale: 44 / StoryComposePullLayer.avatarDiameter, backingScale: scale,
                                                    fill: theme.colors.accent, foreground: theme.colors.underSelectedColor), false)
            return nil
        }
        let fields = name.split(separator: ":")
        guard fields.count == 3, fields[0] == "story-strip-avatar", let side = Int(fields[1]), let id = Int64(fields[2]) else { return nil }
        let size = CGSize(width: side, height: side)
        return avatars.loadImage(LoomPeerAvatars.name(PeerId(id)), size: size, scale: scale, update: update)
    }
}

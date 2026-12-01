import Cocoa
import AlertsUI
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import LocalAnimations
import ColorPalette
import TelegramIconsTheme
import InAppSettings

enum NewsEmptyAction: Equatable {
    case retryForYou
    case refreshForYou
    case retryAdded

    var title: String {
        switch self {
        case .retryForYou, .retryAdded:
            return strings().newsControllerRetry
        case .refreshForYou:
            return strings().newsControllerRefresh
        }
    }
}

final class NewsArguments {
    let postContentCache: NewsPostContentCache
    let service: any NewsFeedService
    var expandText: (NewsPost) -> Void = { _ in }
    var toggleDisplayMode: (NewsPost) -> Void = { _ in }
    let context: any AccountContextProtocol
    var recordReadActivity: () -> Void = {}
    let open: (NewsPost) -> Void
    let openPeer: (NewsPost) -> Void
    let addToChats: (Peer) -> Void
    let updateNews: (Peer, Bool) -> Void
    let copyLink: (String) -> Void
    let toggleInterest: (Int32) -> Void
    let performEmptyAction: (NewsEmptyAction) -> Void
    let swipeAction: (NewsPost, NewsPostSwipeAction) -> Void
    let undoFeedback: (NewsPost) -> Void
    let chooseFeedback: (NewsPost, NewsPostFeedbackChoice) -> Void

    init(context: any AccountContextProtocol, service: any NewsFeedService, open: @escaping (NewsPost) -> Void, openPeer: @escaping (NewsPost) -> Void, addToChats: @escaping (Peer) -> Void, updateNews: @escaping (Peer, Bool) -> Void, copyLink: @escaping (String) -> Void, toggleInterest: @escaping (Int32) -> Void, performEmptyAction: @escaping (NewsEmptyAction) -> Void, swipeAction: @escaping (NewsPost, NewsPostSwipeAction) -> Void, undoFeedback: @escaping (NewsPost) -> Void, chooseFeedback: @escaping (NewsPost, NewsPostFeedbackChoice) -> Void) {
        self.context = context
        self.service = service
        self.postContentCache = NewsPostContentCache(service: service)
        self.open = open
        self.openPeer = openPeer
        self.addToChats = addToChats
        self.updateNews = updateNews
        self.copyLink = copyLink
        self.toggleInterest = toggleInterest
        self.performEmptyAction = performEmptyAction
        self.swipeAction = swipeAction
        self.undoFeedback = undoFeedback
        self.chooseFeedback = chooseFeedback
    }
}

private enum NewsTab: Equatable {
    case recommended
    case added
}

private struct NewsScopedPost: Equatable {
    let scope: Int
    let identity: String
}

private struct NewsModeStage: Equatable {
    enum Phase: Equatable {
        case visible
        case remaining
    }

    let id: Int
    let tab: NewsTab
    let visiblePostIds: Set<String>
    let previousMode: NewsDisplayMode
    let previousOverrides: [Int: [String: NewsDisplayMode]]
    let displayedModes: [Int: [String: NewsDisplayMode]]
    var readyPostIds: [Int: Set<String>]
    var remainingPosts: [NewsScopedPost]
    var phase: Phase = .visible

    mutating func advance() {
        phase = .remaining
        let count = min(24, remainingPosts.count)
        for post in remainingPosts.prefix(count) {
            readyPostIds[post.scope, default: []].insert(post.identity)
        }
        remainingPosts.removeFirst(count)
    }
}

private struct NewsState: Equatable {
    var tab: NewsTab
    var displayMode: NewsDisplayMode = .saved
    var rowModes: [Int: [String: NewsDisplayMode]] = [:]
    var modeStage: NewsModeStage?
    var expandedText = Set<String>()
    var searchVisible = false
    var forYou: NewsForYouFeed?
    var forYouOpenBatch = 0
    var added: NewsAddedFeed?
    var addedReadMark: EngineFeedPosition?
    var addedReposition: Int
    var interests: EngineInterestCategories?
    var pendingInterests: [Int32]?
    var interestsTouched: Bool
    var selectedPostId: MessageId?
    var addedJumping: Bool
    var reloading: NewsTab?
    var feedback: NewsPostFeedbackState
    var postAppearTimes: [String: Double]
    var panelAppearTimes: [String: Double]

    var selectedInterestIds: Set<Int32> {
        return Set(pendingInterests ?? interests?.selectedIds ?? [])
    }
}

private let newsInterestsSaveDelay: Double = 1.0
private let newsReloadTimeout: Double = 5.0

private enum NewsEntry: TableItemListNodeEntry {
    case post(index: Int, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?)
    case feedback(index: Int, post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?)
    case interests(index: Int, categories: [EngineInterestCategory], selected: Set<Int32>, touched: Bool)
    case loading(index: Int, fills: Bool)
    case empty(index: Int, text: String, action: NewsEmptyAction?)

    static let loadingStableId: AnyHashable = "loading"

    var index: Int {
        switch self {
        case let .post(index, _, _, _, _):
            return index
        case let .feedback(index, _, _, _, _):
            return index
        case let .interests(index, _, _, _):
            return index
        case let .loading(index, _):
            return index
        case let .empty(index, _, _):
            return index
        }
    }

    var stableId: AnyHashable {
        switch self {
        case let .post(_, post, _, _, _):
            return post.identity
        case let .feedback(_, post, _, _, _):
            return NewsPostFeedbackPanelId(post: post.identity)
        case .interests:
            return "interests"
        case .loading:
            return NewsEntry.loadingStableId
        case .empty:
            return "empty"
        }
    }

    static func ==(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        switch lhs {
        case let .post(_, post, isActive, hidesSeparator, feedback):
            if case .post(_, post, isActive, hidesSeparator, feedback) = rhs {
                return true
            }
            return false
        case let .feedback(_, post, phase, fading, appearTime):
            if case .feedback(_, post, phase, fading, appearTime) = rhs {
                return true
            }
            return false
        case let .interests(_, categories, selected, touched):
            if case .interests(_, categories, selected, touched) = rhs {
                return true
            }
            return false
        case let .loading(_, fills):
            if case .loading(_, fills) = rhs {
                return true
            }
            return false
        case let .empty(_, text, action):
            if case .empty(_, text, action) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: NewsEntry, rhs: NewsEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func item(_ arguments: NewsArguments, initialSize: NSSize) -> TableRowItem {
        switch self {
        case let .post(_, post, isActive, hidesSeparator, feedback):
            return NewsPostRowItem(initialSize, stableId: stableId, context: arguments.context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments)
        case let .feedback(_, post, phase, fading, appearTime):
            return NewsPostFeedbackRowItem(initialSize, stableId: stableId, context: arguments.context, post: post, phase: phase, fading: fading, appearTime: appearTime, undo: {
                arguments.undoFeedback(post)
            }, choose: { choice in
                arguments.chooseFeedback(post, choice)
            })
        case let .interests(_, categories, selected, touched):
            return NewsInterestsRowItem(initialSize, stableId: stableId, context: arguments.context, categories: categories, selected: selected, acknowledged: touched && !selected.isEmpty, toggle: arguments.toggleInterest)
        case let .loading(_, fills):
            return NewsShimmerRowItem(initialSize, stableId: stableId, fills: fills)
        case let .empty(_, text, action):
            return NewsEmptyRowItem(initialSize, stableId: stableId, text: text, actionTitle: action?.title, action: action.map { action in
                return {
                    arguments.performEmptyAction(action)
                }
            })
        }
    }
}

private func newsNewPostsPillTitle() -> String {
    let key = "News.NewPostsPill"
    let translation = _NSLocalizedString(key)
    let title = translation == key ? strings().newsControllerNewPosts : translation
    return "↑ \(title)"
}

private enum NewsListStatus {
    case none
    case loading
    case empty(String, NewsEmptyAction?)
}

private func newsEntries(_ state: NewsState, tab: NewsTab) -> [NewsEntry] {
    let errorText = strings().newsControllerLoadFailed
    let items: [NewsFeedItem]
    let status: NewsListStatus

    switch tab {
    case .recommended:
        guard let feed = state.forYou, feed.state.didLoadSnapshot else { return [] }
        guard state.reloading != .recommended else {
            return [.loading(index: 0, fills: true)]
        }
        items = feed.items
        if !feed.hasPosts {
            if feed.state.hasError {
                status = .empty(errorText, .retryForYou)
            } else if feed.state.isExhausted && !feed.state.isLoadingMore {
                status = .empty(strings().newsControllerNoPosts, .refreshForYou)
            } else {
                return [.loading(index: 0, fills: true)]
            }
        } else if feed.state.isLoadingMore {
            status = .loading
        } else if feed.state.hasError {
            status = .empty(errorText, .retryForYou)
        } else {
            status = .none
        }
    case .added:
        guard let feed = state.added, feed.state.didLoadSnapshot else { return [] }
        guard state.reloading != .added, !state.addedJumping else {
            return [.loading(index: 0, fills: true)]
        }
        if !feed.isResolved && feed.posts.isEmpty { return [] }
        items = feed.posts.map { .post($0) }
        if feed.posts.isEmpty {
            if feed.state.isLoadingInitial {
                return [.loading(index: 0, fills: true)]
            } else if feed.state.hasError {
                status = .empty(errorText, .retryAdded)
            } else {
                status = .empty(strings().newsControllerChannelsEmpty, nil)
            }
        } else {
            status = .none
        }
    }

    var entries: [NewsEntry] = []
    var index: Int = 0
    for (i, item) in items.enumerated() {
        switch item {
        case .interests:
            guard let interests = state.interests, !interests.categories.isEmpty else {
                continue
            }
            entries.append(.interests(index: index, categories: interests.categories, selected: state.selectedInterestIds, touched: state.interestsTouched))
            index += 1
        case var .post(post):
            post.presentationScope = tab == .recommended ? 0 : 1
            let selectedMode = state.rowModes[post.presentationScope]?[post.identity] ?? state.displayMode
            if let stage = state.modeStage, stage.readyPostIds[post.presentationScope]?.contains(post.identity) != true {
                post.displayMode = stage.displayedModes[post.presentationScope]?[post.identity] ?? stage.previousOverrides[post.presentationScope]?[post.identity] ?? stage.previousMode
            } else {
                post.displayMode = selectedMode
            }
            post.isTextExpanded = state.expandedText.contains(post.identity)
            post.animatesPresentation = !state.searchVisible && state.tab == tab && state.modeStage?.phase != .remaining
            let isActive = post.messageId == state.selectedPostId
            var nextIsActive = false
            if i + 1 < items.count, case let .post(next) = items[i + 1] {
                nextIsActive = next.messageId == state.selectedPostId
            }
            var rowFeedback: NewsPostRowFeedback?
            if tab == .recommended {
                switch state.feedback.row(post: post.identity, channel: post.peer.id) {
                case .hidden:
                    continue
                case let .panel(phase, fading):
                    entries.append(.feedback(index: index, post: post, phase: phase, fading: fading, appearTime: state.panelAppearTimes[post.identity]))
                    index += 1
                    continue
                case let .post(fading):
                    rowFeedback = NewsPostRowFeedback(swipes: !state.feedback.isLeaving(post.identity), fading: fading, appearTime: state.postAppearTimes[post.identity])
                }
            }
            entries.append(.post(index: index, post: post, isActive: isActive, hidesSeparator: isActive || nextIsActive, feedback: rowFeedback))
            index += 1
        }
    }

    switch status {
    case .none:
        break
    case .loading:
        entries.append(.loading(index: index, fills: false))
    case let .empty(text, action):
        entries.append(.empty(index: index, text: text, action: action))
    }

    return entries
}

private let newsAppearResponse: Double = 0.45
private let newsAppearStagger: Double = 0.045
private let newsAppearMaxStaggerIndex: Int = 8
private let newsAppearOffset: CGFloat = 12
private let newsLensDelay: Double = 0.14
private let newsLensStagger: Double = 0.06

private func newsLensIn(_ tableView: TableView, stableIds: [AnyHashable]) {
    let indices = Set(stableIds.compactMap { tableView.item(stableId: $0)?.index }).sorted()
    let visibleHeight = tableView.frame.height
    var runs: [[Int]] = []
    for index in indices where tableView.rectOf(index: index).minY < visibleHeight {
        if let last = runs.last?.last, last + 1 == index {
            runs[runs.count - 1].append(index)
        } else {
            runs.append([index])
        }
    }
    let now = CACurrentMediaTime()
    var order = 0
    for run in runs {
        for (position, index) in run.enumerated() {
            guard let view = tableView.viewNecessary(at: index, makeIfNecessary: true) as? NewsPostRowView else {
                continue
            }
            view.animateFresh(first: position == 0, last: position == run.count - 1, beginTime: now + newsLensDelay + Double(order) * newsLensStagger, now: now)
            order += 1
        }
    }
}

private func newsCascadeIn(_ tableView: TableView) {
    let topInset = tableView.contentInsets.top
    let viewport = NSMakeRect(0, tableView.documentOffset.y + topInset, tableView.frame.width, tableView.frame.height - topInset)
    let now = CACurrentMediaTime()
    var order = 0
    tableView.enumerateVisibleItems(inset: topInset, with: { item in
        guard tableView.rectOf(item: item).intersects(viewport), let layer = tableView.viewNecessary(at: item.index, makeIfNecessary: true)?.layer else {
            return true
        }
        let beginTime = now + Double(min(order, newsAppearMaxStaggerIndex)) * newsAppearStagger
        layer.add(newsSpring("opacity", from: 0, to: 1, beginTime: beginTime, response: newsAppearResponse), forKey: "newsAppearOpacity")
        let position = newsSpring("position", from: NSValue(point: NSMakePoint(0, newsAppearOffset)), to: NSValue(point: .zero), beginTime: beginTime, response: newsAppearResponse)
        position.isAdditive = true
        layer.add(position, forKey: "newsAppearPosition")
        order += 1
        return true
    })
}

private enum NewsScroll {
    case initial
    case keep
    case top
    case bottom(AnyHashable)
}

private func newsAddedScroll(_ state: NewsState) -> NewsScroll {
    guard let feed = state.added, feed.state.windowAnchor == .readMark, let post = newsAddedFirstUnreadPost(feed.posts, readMark: state.addedReadMark) else {
        return .top
    }
    return .bottom(post.identity)
}

private func newsBaseIdentity(_ stableId: AnyHashable) -> AnyHashable {
    if let panelId = stableId.base as? NewsPostFeedbackPanelId {
        return AnyHashable(panelId.post)
    }
    return stableId
}

private func prepareTransition(left: [AppearanceWrapperEntry<NewsEntry>], right: [AppearanceWrapperEntry<NewsEntry>], initialSize: NSSize, arguments: NewsArguments, scroll: NewsScroll, preservesPrepends: Bool) -> TableUpdateTransition {
    let (removed, inserted, updated) = proccessEntriesWithoutReverse(left, right: right) { entry -> TableRowItem in
        let item = entry.entry.item(arguments, initialSize: initialSize)
        _ = item.makeSize(initialSize.width)
        item.premeasuredWidth = initialSize.width
        return item
    }
    let state: TableScrollState
    let animated: Bool
    switch scroll {
    case .initial:
        state = .none(nil)
        animated = false
    case .top:
        state = .upOffset(false, 0)
        animated = false
    case let .bottom(stableId):
        state = .bottom(id: stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0)
        animated = false
    case .keep:
        let leftIds = left.map { newsBaseIdentity($0.stableId) }
        let rightIds = right.map { newsBaseIdentity($0.stableId) }
        let common = Set(leftIds).intersection(rightIds)
        let keepsOrder = leftIds.filter { common.contains($0) } == rightIds.filter { common.contains($0) }
        let changes = (leftIds.count - common.count) + (rightIds.count - common.count)
        let prepended = (rightIds.firstIndex(where: { common.contains($0) }) ?? 0) > 0
        if (!keepsOrder || prepended) && preservesPrepends {
            state = .saveVisible(.upper, false)
            animated = false
        } else {
            state = .none(nil)
            animated = changes <= 12
        }
    }
    let grouping: Bool
    switch scroll {
    case .initial, .keep:
        grouping = true
    case .top, .bottom:
        grouping = false
    }
    return TableUpdateTransition(deleted: removed, inserted: inserted, updated: updated, animated: animated, state: state, grouping: grouping)
}

private func newsDisplayModeMenuItem(mode: NewsDisplayMode, selected: NewsDisplayMode?, change: @escaping (NewsDisplayMode) -> Void) -> ContextMenuItem {
    let image = NSImage(named: mode == .compact ? "NewsCompact" : "NewsExpanded")?.precomposed(theme.colors.text)
    return ContextMenuItem(mode == .compact ? strings().newsControllerCompact : strings().newsControllerExpanded, handler: {
        DispatchQueue.main.async { change(mode) }
    }, image: image.map { NSImage(cgImage: $0, size: $0.backingSize) }, state: selected == mode ? .on : nil)
}

public final class NewsView: View {
    static let statusHeight: CGFloat = 50

    private static var cornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 20
        }
        return 8
    }

    let searchView = SearchView(frame: NSMakeRect(10, 0, 0, 30))
    let segmentView = NewsSegmentView(frame: .zero)
    let refreshDropView = NewsRefreshDropView(frame: .zero)
    let moreButton = ImageButton()
    private let titleView = TextView()
    private(set) var pagesView: View?
    private(set) var searchContainer: NSView?
    var activeTableView: (() -> TableView?)?
    var changeNewsMode: (NewsDisplayMode) -> Void = { _ in }
    private var pinchState: NewsPinchState?
    private weak var pinchingTable: TableView?
    private weak var feedbackTable: TableView?
    private var pinchStartScale: CGFloat = 1

    @objc private func pinchNews(_ gesture: NSMagnificationGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchState = nil
            pinchingTable = nil
            guard let table = activeTableView?() else { return }
            let viewport = CGRect(x: 0, y: table.contentInsets.top, width: table.bounds.width, height: max(0, table.bounds.height - table.contentInsets.top - table.contentInsets.bottom))
            guard viewport.contains(gesture.location(in: table)) else { return }
            table.clipView.updateBounds(to: table.liveDocumentOffset, cancel: true)
            let shown = feedbackTable === table ? table.clipView.layer?.presentation()?.sublayerTransform.m11 ?? table.clipView.layer?.sublayerTransform.m11 ?? 1 : 1
            resetPinchFeedback(animated: false)
            feedbackTable = table
            pinchStartScale = min(1.04, max(0.96, shown))
            pinchingTable = table
            pinchState = NewsPinchState()
            applyPinchFeedback(table: table, scale: pinchStartScale)
        case .changed:
            guard let table = pinchingTable, activeTableView?() === table else {
                pinchState = nil
                pinchingTable = nil
                resetPinchFeedback(animated: false)
                return
            }
            let ratio = 1 + gesture.magnification
            if ratio.isFinite, ratio > 0 {
                applyPinchFeedback(table: table, scale: min(1.04, max(0.96, pinchStartScale * NewsPinchState.feedbackScale(ratio: ratio))))
            }
            if let mode = pinchState?.update(ratio: ratio) { changeNewsMode(mode) }
        case .ended, .cancelled, .failed:
            if gesture.state == .ended, let table = pinchingTable, activeTableView?() === table,
               let mode = pinchState?.update(ratio: 1 + gesture.magnification) { changeNewsMode(mode) }
            pinchState = nil
            pinchingTable = nil
            resetPinchFeedback(animated: true)
        default:
            break
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            pinchState = nil
            pinchingTable = nil
            resetPinchFeedback(animated: false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func applyPinchFeedback(table: TableView, scale: CGFloat) {
        guard let layer = table.clipView.layer else { return }
        let scale = NewsMorphMotion.reducesMotion ? 1 : scale
        let centre = CGPoint(x: layer.bounds.midX, y: layer.bounds.minY + (table.contentInsets.top + layer.bounds.height - table.contentInsets.bottom) / 2)
        let pivot = CGPoint(x: layer.bounds.minX + layer.bounds.width * layer.anchorPoint.x, y: layer.bounds.minY + layer.bounds.height * layer.anchorPoint.y)
        var transform = CATransform3DMakeScale(scale, scale, 1)
        transform.m41 = (centre.x - pivot.x) * (1 - scale)
        transform.m42 = (centre.y - pivot.y) * (1 - scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        CATransaction.commit()
    }

    private func resetPinchFeedback(animated: Bool) {
        guard let layer = feedbackTable?.clipView.layer else { feedbackTable = nil; return }
        let shown = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        layer.removeAnimation(forKey: "newsPinchReturn")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DIdentity
        if animated, !NewsMorphMotion.reducesMotion, !CATransform3DIsIdentity(shown) {
            let animation = CABasicAnimation(keyPath: "sublayerTransform")
            animation.fromValue = NSValue(caTransform3D: shown)
            animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            animation.duration = 0.18
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: "newsPinchReturn")
        } else {
            feedbackTable = nil
        }
        CATransaction.commit()
    }


    func set(pagesView: View) {
        self.pagesView?.removeFromSuperview()
        self.pagesView = pagesView
        pagesView.layer?.cornerRadius = NewsView.cornerRadius
        pagesView.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        pagesView.layer?.masksToBounds = true
        addSubview(pagesView, positioned: .below, relativeTo: titleView)
        needsLayout = true
    }

    public override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        let header: [NSView] = [titleView, moreButton, searchView, segmentView].filter { $0.superview === self }
        let rest = subviews.filter { view in !header.contains(where: { $0 === view }) }
        return NSAccessibility.unignoredChildren(from: header + rest)
    }

    var headerHeight: CGFloat {
        return NewsView.statusHeight + 40 + NewsSegmentView.height + 10
    }

    var pagesRect: NSRect {
        return NSMakeRect(0, 0, frame.width, frame.height)
    }

    var searchRect: NSRect {
        let y = NewsView.statusHeight + 40
        return NSMakeRect(0, y, frame.width, max(0, frame.height - y))
    }

    func showSearch(_ view: NSView, animated: Bool, completion: @escaping () -> Void) {
        let rect = searchRect
        view.frame = rect
        addSubview(view)
        searchContainer = view
        if animated {
            view.layer?.animateAlpha(from: 0.0, to: 1.0, duration: 0.25, completion: { completed in
                if completed {
                    completion()
                }
            })
            view.layer?.animateScaleSpring(from: 1.05, to: 1.0, duration: 0.4, bounce: false)
            view.layer?.animatePosition(from: NSMakePoint(rect.minX, rect.minY + 15), to: rect.origin, duration: 0.4, timingFunction: .spring)
        } else {
            completion()
        }
        pagesView?.change(opacity: 0, animated: animated)
        segmentView.change(opacity: 0, animated: animated)
    }

    func hideSearch(animated: Bool) {
        pagesView?.change(opacity: 1, animated: animated)
        segmentView.change(opacity: 1, animated: animated)
        guard let view = searchContainer else {
            return
        }
        searchContainer = nil
        view.layer?.opacity = animated ? 1.0 : 0.0
        view._change(opacity: 0, animated: animated, duration: 0.25, timingFunction: .spring, completion: { [weak view] _ in
            view?.removeFromSuperview()
        })
        if animated {
            view.layer?.animateScaleSpring(from: 1.0, to: 1.05, duration: 0.4, removeOnCompletion: false, bounce: false)
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear

        addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(pinchNews(_:))))
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false

        moreButton.autohighlight = false
        moreButton.animates = false
        moreButton.scaleOnClick = true
        moreButton.setAccessibilityLabel(strings().voiceOverCommonMore)

        searchView.externalScroll = { [weak self] event in
            self?.activeTableView?()?.scrollWheel(with: event)
        }

        addSubview(titleView)
        addSubview(moreButton)
        addSubview(searchView)
        addSubview(segmentView)

        let titles = [strings().newsControllerForYou, strings().newsControllerAdded]
        segmentView.set(titles: titles, selected: 0, animated: false)

        updateLocalizationAndTheme(theme: theme)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme

        backgroundColor = .clear

        let title = strings().newsControllerNews
        let layout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.title)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        titleView.update(layout)

        moreButton.set(image: theme.icons.chatActions.highlight(color: theme.colors.accent), for: .Normal)
        moreButton.set(image: theme.icons.chatActions.highlight(color: theme.colors.accent), for: .Hover)
        moreButton.sizeToFit(.zero, NSMakeSize(30, 30), thatFit: true)

        searchView.searchTheme = .init(theme.colors.background, theme.search.searchImage, theme.search.clearImage, {
            return strings().searchFieldSearch
        }, theme.search.textColor, theme.search.placeholderColor)
        searchView.layer?.borderWidth = 1
        searchView.layer?.borderColor = theme.colors.border.withAlphaComponent(0.75).cgColor

        needsLayout = true
    }

    public override func layout() {
        super.layout()

        let width = frame.width
        let statusHeight = NewsView.statusHeight
        let headerHeight = self.headerHeight

        titleView.centerX(y: floorToScreenPixels(backingScaleFactor, (statusHeight - titleView.frame.height) / 2))
        moreButton.frame = NSMakeRect(width - 14 - 30, floorToScreenPixels(backingScaleFactor, (statusHeight - 30) / 2), 30, 30)

        let searchRect = NSMakeRect(10, statusHeight, width - 20, 30)
        searchView.frame = searchRect
        searchView.updateLayout(size: searchRect.size, transition: .immediate)

        segmentView.frame = NSMakeRect(10, searchRect.maxY + 10, width - 20, NewsSegmentView.height)

        pagesView?.frame = pagesRect
        searchContainer?.frame = searchRect
        if let table = pinchingTable {
            applyPinchFeedback(table: table, scale: table.clipView.layer?.sublayerTransform.m11 ?? 1)
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        if let view = view, let pagesView = pagesView, searchContainer == nil, view.isDescendant(of: pagesView), convert(point, from: superview).y < headerHeight {
            return self
        }
        return view
    }

    public override func scrollWheel(with event: NSEvent) {
        if searchContainer == nil, let tableView = activeTableView?() {
            tableView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

public final class NewsController<Context: AccountContextProtocol>: TelegramGenericViewController<NewsView, Context> {
    private let forYouTransitionDisposable = MetaDisposable()
    private let addedTransitionDisposable = MetaDisposable()
    private let forYouDisposable = MetaDisposable()
    private let addedDisposable = MetaDisposable()
    private let interestsDisposable = MetaDisposable()
    private let saveInterestsDisposable = MetaDisposable()
    private let searchReadyDisposable = MetaDisposable()
    private let searchLoadingDisposable = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let feedbackDisposable = DisposableSet()
    private var voteQueue = NewsPostVoteQueue()
    private var dislikedMessageIds: [String: MessageId] = [:]
    private var forYouRevealScrollOffset: CGFloat = 0
    private var forYouOpening = NewsForYouOpening()
    private var forYouOpenRefresh: (knownPosts: Set<AnyHashable>, sawRefreshing: Bool)?
    private var forYouUnseenPosts = NewsForYouUnseenPosts()
    private var forYouPendingUnseen: [Int: Set<AnyHashable>] = [:]
    private var forYouRetryLoadMore = false
    private var tabsWithContent: Set<NewsTab> = []
    private var addedJumpInFlight = false
    private var addedSlideAwaitingSkeleton = false
    private var reloadGeneration = 0
    private var reloadSawRefreshing = false
    private let statePromise: ValuePromise<NewsState>
    private let stateValue: Atomic<NewsState>
    private let preloader: NewsContentPreloader
    private let forYouScrolledToTop = Atomic<Bool>(value: true)
    private let forYouList = NewsListController()
    private let addedList = NewsListController()
    private var section: SectionViewController?
    private let feedService: any NewsFeedService
    private var forYouFeed: (any NewsForYouFeedSource)?
    private var addedFeed: (any NewsAddedFeedSource)?
    private var appliedAddedGeneration: Int = -1
    private var addedRepositionOffset: CGFloat?
    private var addedRepositionPending: Bool = true
    private var addedAwaitingReposition: Bool = false
    private var previousItemCounts: [NewsTab: Int] = [:]
    private var interestsTimer: SwiftSignalKit.Timer?
    private var timeTimer: SwiftSignalKit.Timer?
    private var activeObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?
    private var isPreloading: Bool = false
    private var isShown: Bool = false
    private var forYouReadTracking: NewsReadTracking?
    private var addedReadTracking: NewsReadTracking?
    private var readObservers: [NSObjectProtocol] = []
    private var search: NewsSearchController?
    private var arguments: NewsArguments?
    private var pullToRefresh: NewsPullToRefresh?
    private var pendingTransitions: [NewsTab: [(TableUpdateTransition, NewsModeStage?)]] = [:]
    private var nextModeStageId = 0

    public override var wantsContainerGlass: Bool {
        return false
    }

    public override var containerCornerRadius: CGFloat {
        return 0
    }

    public override convenience init(_ context: Context) {
        self.init(context, service: makeNewsFeedService(context: context))
    }

    init(_ context: Context, service: any NewsFeedService) {
        self.feedService = service
        let initialState = NewsState(
            tab: .recommended,
            modeStage: nil,
            forYou: nil,
            added: nil,
            addedReadMark: nil,
            addedReposition: 0,
            interests: nil,
            pendingInterests: nil,
            interestsTouched: false,
            selectedPostId: nil,
            addedJumping: false,
            reloading: nil,
            feedback: NewsPostFeedbackState(),
            postAppearTimes: [:],
            panelAppearTimes: [:]
        )
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        self.preloader = NewsContentPreloader(context: context)
        super.init(context)
        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()
    }

    private func updateState(_ f: (NewsState) -> NewsState) {
        let state = stateValue.modify(f)
        statePromise.set(state)
        search?.updatePresentation(mode: state.displayMode, rowModes: state.rowModes[2] ?? [:], expandedText: state.expandedText)
    }

    private func changeDisplayMode(_ mode: NewsDisplayMode) {
        let current = stateValue.with { $0 }
        guard current.displayMode != mode || !current.rowModes.isEmpty else { return }
        mode.save()
        let table = tableView(current.tab)
        let viewport = CGRect(x: 0, y: table.liveDocumentOffset.y, width: table.frame.width, height: table.frame.height)
        let visiblePosts = table.allItems.compactMap { item -> NewsPostRowItem? in
            guard let post = item as? NewsPostRowItem, table.rectOf(item: item).intersects(viewport) else { return nil }
            return post
        }
        let visible = Set(visiblePosts.map { $0.post.identity })
        let visibleChanges = Set(visiblePosts.filter { $0.post.displayMode != mode }.map { $0.post.identity })
        let canStage = mode == .expanded && !current.searchVisible && !visibleChanges.isEmpty && pullToRefresh?.holds(table) != true
        var displayedModes: [Int: [String: NewsDisplayMode]] = [:]
        var remainingPosts: [NewsScopedPost] = []
        if canStage {
            let activeScope = current.tab == .recommended ? 0 : 1
            let lists = current.tab == .recommended ? [(0, forYouList.tableView), (1, addedList.tableView)] : [(1, addedList.tableView), (0, forYouList.tableView)]
            for (scope, list) in lists {
                for item in list.allItems {
                    if let post = item as? NewsPostRowItem {
                        displayedModes[scope, default: [:]][post.post.identity] = post.post.displayMode
                        if scope != activeScope || !visible.contains(post.post.identity) {
                            remainingPosts.append(NewsScopedPost(scope: scope, identity: post.post.identity))
                        }
                    }
                }
            }
            nextModeStageId += 1
        }
        let scope = current.tab == .recommended ? 0 : 1
        let stage = canStage ? NewsModeStage(id: nextModeStageId, tab: current.tab, visiblePostIds: visibleChanges, previousMode: current.displayMode, previousOverrides: current.rowModes, displayedModes: displayedModes, readyPostIds: [scope: visible], remainingPosts: remainingPosts) : nil
        updateState { value in
            var state = value
            state.displayMode = mode
            state.rowModes.removeAll()
            state.modeStage = stage
            return state
        }
    }

    public func preload() {
        let appConfiguration = context.appConfiguration
        guard !isPreloading, isNewsFeedEnabled(appConfiguration: appConfiguration) else {
            return
        }
        isPreloading = true

        let serverAvailable = isNewsFeedServerAvailable(appConfiguration: appConfiguration)
        if !serverAvailable {
            updateState { current in
                var current = current
                current.tab = .added
                return current
            }
        }

        let forYou = self.feedService.makeForYouFeed()
        let added = self.feedService.makeAddedFeed(serverAvailable: serverAvailable)
        self.forYouFeed = forYou
        self.addedFeed = added

        forYouDisposable.set((newsForYouFeed(service: self.feedService, feed: forYou) |> deliverOnMainQueue).startStrict(next: { [weak self] feed in
            self?.applyForYouFeed(feed)
        }))

        addedDisposable.set((newsAddedFeed(service: self.feedService, feed: added) |> deliverOnMainQueue).startStrict(next: { [weak self] feed in
            self?.applyAddedFeed(feed)
        }))

        interestsDisposable.set((self.feedService.interestCategories() |> deliverOnMainQueue).startStrict(next: { [weak self] interests in
            self?.updateState { current in
                var current = current
                current.interests = interests
                return current
            }
        }))

        let preloadPosts = statePromise.get()
        |> map { state -> [NewsPost] in
            var posts: [NewsPost] = []
            for item in state.forYou?.items ?? [] {
                if case let .post(post) = item {
                    posts.append(post)
                    if posts.count >= newsPreloadPostsLimit {
                        break
                    }
                }
            }
            return posts + Array((state.added?.posts ?? []).prefix(newsPreloadPostsLimit))
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue

        actionsDisposable.add(preloadPosts.startStrict(next: { [weak self] posts in
            self?.preloader.update(posts: posts)
        }))
    }

    private func refreshForYouOnOpen() {
        let state = stateValue.with { $0 }
        guard isShown, search == nil, state.tab == .recommended, state.reloading != .recommended,
              let feed = state.forYou, feed.state.didLoadSnapshot, let source = forYouFeed,
              forYouOpenRefresh == nil, pullToRefresh?.holds(forYouList.tableView) != true else { return }
        guard forYouOpening.shouldRefresh(hasPosts: feed.hasPosts, isRefreshing: feed.state.isRefreshing, now: Date().timeIntervalSince1970) else { return }
        forYouOpenRefresh = (Set(forYouPostIds(feed)), false)
        source.refresh()
    }

    private func forYouPostIds(_ feed: NewsForYouFeed) -> [AnyHashable] {
        feed.items.compactMap { item -> AnyHashable? in
            if case let .post(post) = item { return post.identity }
            return nil
        }
    }

    private func loadMoreForYou() {
        if forYouOpenRefresh != nil {
            forYouRetryLoadMore = true
        } else {
            forYouFeed?.loadMore()
        }
    }

    private func applyForYouFeed(_ feed: NewsForYouFeed) {
        let firstSnapshot = feed.state.didLoadSnapshot && stateValue.with { $0.forYou?.state.didLoadSnapshot } != true
        var insertedPosts: Set<AnyHashable> = []
        if var refresh = forYouOpenRefresh {
            if feed.state.isRefreshing {
                refresh.sawRefreshing = true
                forYouOpenRefresh = refresh
            } else if refresh.sawRefreshing {
                forYouOpenRefresh = nil
                insertedPosts = newsForYouPrependedPostIds(forYouPostIds(feed), known: refresh.knownPosts)
            }
        }

        if !insertedPosts.isEmpty {
            let batch = stateValue.with { $0.forYouOpenBatch + 1 }
            forYouPendingUnseen[batch] = insertedPosts
        }

        var endsReload = false
        if stateValue.with({ $0.reloading }) == .recommended {
            if feed.state.isRefreshing {
                reloadSawRefreshing = true
            } else if reloadSawRefreshing || feed.state.hasError {
                endsReload = true
            }
        }
        updateState { current in
            var current = current
            current.forYou = feed
            if !insertedPosts.isEmpty {
                current.forYouOpenBatch += 1
            }
            if endsReload {
                current.reloading = nil
            }
            return current
        }
        if firstSnapshot {
            DispatchQueue.main.async { [weak self] in self?.refreshForYouOnOpen() }
        }
        if forYouRetryLoadMore, forYouOpenRefresh == nil, !feed.state.isRefreshing {
            forYouRetryLoadMore = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isShown, self.search == nil,
                      self.stateValue.with({ $0.tab }) == .recommended else { return }
                self.checkEdges(.recommended, force: true)
            }
        }
    }

    private var addedUserScrolled: Bool {
        guard isLoaded(), let offset = addedRepositionOffset else {
            return false
        }
        return abs(addedList.tableView.documentOffset.y - offset) > 1
    }

    private func tableView(_ tab: NewsTab) -> TableView {
        switch tab {
        case .recommended:
            return forYouList.tableView
        case .added:
            return addedList.tableView
        }
    }

    private var activeTableView: TableView {
        return tableView(stateValue.with { $0.tab })
    }

    private func applyAddedFeed(_ feed: NewsAddedFeed) {
        let replaced = feed.isResolved && feed.state.windowGeneration != appliedAddedGeneration
        var reposition = false
        if replaced {
            appliedAddedGeneration = feed.state.windowGeneration
            reposition = feed.state.windowAnchor == .top || !addedUserScrolled
            addedJumpInFlight = false
        }
        let endsReload = replaced || feed.state.hasError
        updateState { current in
            var current = current
            var displayedFeed = feed
            if !feed.isResolved, let previous = current.added, !previous.posts.isEmpty {
                displayedFeed.posts = previous.posts
            }
            current.added = displayedFeed
            if replaced {
                current.addedReadMark = feed.state.windowReadMarkPosition
                current.addedJumping = false
            }
            if endsReload, current.reloading == .added {
                current.reloading = nil
            }
            return current
        }
        if reposition {
            requestAddedReposition()
        }
    }

    private func requestAddedReposition() {
        let state = stateValue.with { $0 }
        guard state.tab == .added, state.added != nil else {
            addedRepositionPending = true
            return
        }
        addedRepositionPending = false
        addedAwaitingReposition = true
        updateState { current in
            var current = current
            current.addedReposition += 1
            return current
        }
    }

    private func updateHistoryPreload() {
        guard isShown, isLoaded() else {
            return
        }
        let tableView = activeTableView
        var peerIds: [PeerId] = []
        tableView.enumerateVisibleItems(inset: tableView.frame.height / 2, with: { item in
            if let item = item as? NewsPostRowItem, !peerIds.contains(item.post.peer.id) {
                peerIds.append(item.post.peer.id)
            }
            return true
        })
        preloader.addHistory(peerIds: peerIds)
    }

    private func trackNewsReading(activity: Bool = false) {
        let tracksFeed = self.isShown && self.search == nil
        let tab = self.stateValue.with { $0.tab }
        self.forYouReadTracking?.update(table: tracksFeed && tab == .recommended ? self.forYouList.tableView : nil, activity: activity)
        self.addedReadTracking?.update(table: tracksFeed && tab == .added ? self.addedList.tableView : nil, activity: activity)
        self.search?.updateReadTracking(active: self.isShown, activity: activity)
    }

    private func trackAddedReading(activity: Bool = false) {
        self.trackNewsReading(activity: activity)
        guard isShown, isLoaded(), search == nil, !addedAwaitingReposition, !FastSettings.newsSkipReadHistory, let feed = addedFeed else {
            return
        }
        guard NSApp.isActive, context.window.isKeyWindow, context.window.occlusionState.contains(.visible) else {
            return
        }
        guard stateValue.with({ $0.tab }) == .added else {
            return
        }
        let tableView = addedList.tableView
        let topInset = tableView.contentInsets.top
        let viewport = NSMakeRect(0, tableView.documentOffset.y + topInset, tableView.frame.width, tableView.frame.height - topInset).insetBy(dx: 0, dy: -0.5)
        var newest: EngineFeedPosition?
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem {
                let rect = tableView.rectOf(item: item)
                if rect.minY >= viewport.minY && rect.maxY <= viewport.maxY {
                    if let current = newest, item.post.position <= current {
                        return true
                    }
                    newest = item.post.position
                }
            }
            return true
        })
        if let newest = newest {
            feed.markRead(upTo: newest)
        }
    }

    private func checkEdges(force: Bool) {
        checkEdges(.recommended, force: force)
        checkEdges(.added, force: force)
    }

    private func checkEdges(_ tab: NewsTab, force: Bool) {
        guard isLoaded() else {
            return
        }
        let tableView = self.tableView(tab)
        let count = tableView.count
        let grew = count > (previousItemCounts[tab] ?? 0)
        previousItemCounts[tab] = count
        guard isShown, grew || force, search == nil else {
            return
        }
        let offset = tableView.documentOffset.y
        let atTop = isAtTop(tableView)
        let atBottom = offset + tableView.frame.height >= tableView.documentSize.height - 1
        switch tab {
        case .recommended:
            if atBottom {
                loadMoreForYou()
            }
        case .added:
            if atBottom {
                addedFeed?.loadOlder()
            }
            if atTop {
                addedFeed?.loadNewer()
            }
        }
    }

    private func fadeOutShimmer(frame: NSRect, in tableView: TableView) {
        let view = NewsShimmerView(frame: frame)
        view.update(size: frame.size)
        tableView.documentView?.addSubview(view)
        view.layer?.animate(from: 1 as NSNumber, to: 0 as NSNumber, keyPath: "opacity", timingFunction: .easeOut, duration: 0.25, removeOnCompletion: false, completion: { [weak view] _ in
            view?.removeFromSuperview()
        })
    }

    private func reloadFeed() {
        guard isLoaded() else {
            return
        }
        let state = stateValue.with { $0 }
        let tab = state.tab
        switch tab {
        case .recommended:
            guard state.forYou?.state.didLoadSnapshot == true, let forYouFeed = forYouFeed else {
                return
            }
            reloadSawRefreshing = state.forYou?.state.isRefreshing == true
            resetForYouOpeningForManualRefresh()
            setReloading(tab)
            forYouFeed.refresh()
        case .added:
            guard state.added != nil, let addedFeed = addedFeed else {
                return
            }
            if addedJumpInFlight {
                endAddedJump()
            }
            addedRepositionOffset = nil
            setReloading(tab)
            addedFeed.reload()
        }
        activeTableView.scroll(to: .upOffset(false, 0))
        reloadGeneration += 1
        let generation = reloadGeneration
        afterFeedbackDelay(newsReloadTimeout, { [weak self] in
            guard let self = self, self.reloadGeneration == generation else {
                return
            }
            self.setReloading(nil)
        })
    }

    private func setReloading(_ tab: NewsTab?) {
        guard stateValue.with({ $0.reloading }) != tab else {
            return
        }
        updateState { current in
            var current = current
            current.reloading = tab
            return current
        }
    }

    private func addedJumpCut() -> CGFloat {
        let tableView = addedList.tableView
        let topInset = tableView.contentInsets.top
        let offset = tableView.documentOffset.y
        var cut = topInset
        tableView.enumerateVisibleItems(with: { item in
            let rect = tableView.rectOf(item: item)
            if rect.maxY > offset + topInset + 1 {
                cut = max(topInset, rect.minY - offset)
                return false
            }
            return true
        })
        return min(cut, tableView.frame.height)
    }

    @discardableResult private func beginAddedJump() -> Bool {
        let state = stateValue.with { $0 }
        guard !addedJumpInFlight, state.reloading != .added, let feed = state.added, feed.state.hasNewer, !feed.state.isLoadingInitial, let addedFeed = addedFeed else {
            return false
        }
        addedJumpInFlight = true
        updatePill(animated: true)
        if isLoaded(), isShown, state.tab == .added, !feed.posts.isEmpty {
            addedList.genericView.slideForJump(cut: addedJumpCut(), completion: { [weak self] in
                guard let self = self else {
                    return
                }
                if self.addedJumpInFlight {
                    self.addedSlideAwaitingSkeleton = true
                    self.updateState { current in
                        var current = current
                        current.addedJumping = true
                        return current
                    }
                } else {
                    self.addedList.genericView.endJumpSlide()
                }
            })
        } else {
            updateState { current in
                var current = current
                current.addedJumping = true
                return current
            }
        }
        addedFeed.jumpToNewest(completion: { [weak self] success in
            guard let self = self, !success, self.addedJumpInFlight else {
                return
            }
            self.endAddedJump()
            if self.isLoaded() {
                self.addedList.tableView.scroll(to: .upOffset(true, 0))
            }
        })
        return true
    }

    private func endAddedJump() {
        addedJumpInFlight = false
        if stateValue.with({ $0.addedJumping }) {
            updateState { current in
                var current = current
                current.addedJumping = false
                return current
            }
        }
        updatePill(animated: true)
    }

    private func goToTopOfAdded() {
        guard !addedJumpInFlight, !beginAddedJump(), isLoaded() else {
            return
        }
        addedList.tableView.scroll(to: .upOffset(true, 0))
    }

    private func scrollActiveListToTop() {
        guard isLoaded() else {
            return
        }
        switch stateValue.with({ $0.tab }) {
        case .recommended:
            forYouList.tableView.scroll(to: .upOffset(true, 0))
        case .added:
            goToTopOfAdded()
        }
    }

    private func afterFeedbackDelay(_ timeout: Double, _ action: @escaping () -> Void) {
        feedbackDisposable.add((Signal<Void, NoError>.single(Void()) |> delay(timeout, queue: .mainQueue())).startStrict(next: { _ in
            action()
        }))
    }

    @discardableResult private func updateFeedback(_ f: (inout NewsPostFeedbackState) -> Bool) -> Bool {
        var applied = false
        updateState { current in
            var current = current
            applied = f(&current.feedback)
            return current
        }
        return applied
    }

    private func postSwipeAction(_ action: NewsPostSwipeAction, post: NewsPost) {
        switch action {
        case .interesting:
            castVote(.like, messageId: post.messageId)
            if let window = window {
                showModalText(for: window, text: strings().newsControllerMoreSimilar)
            }
        case .notInterested:
            notInterested(post)
        }
    }

    private func notInterested(_ post: NewsPost) {
        guard updateFeedback({ $0.beginNotInterested(post.identity) }) else {
            return
        }
        dislikedMessageIds[post.identity] = post.messageId
        castVote(.dislike, messageId: post.messageId)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
            let now = CACurrentMediaTime()
            self?.updateState { current in
                var current = current
                if current.feedback.showPanel(post.identity) {
                    current.panelAppearTimes = NewsFeedbackTiming.pruned(current.panelAppearTimes, now: now)
                    current.panelAppearTimes[post.identity] = now
                }
                return current
            }
        })
    }

    private func undoFeedback(_ post: NewsPost) {
        guard updateFeedback({ $0.beginUndo(post.identity) }) else {
            return
        }
        if let messageId = dislikedMessageIds.removeValue(forKey: post.identity) {
            castVote(.like, messageId: messageId)
        }
        afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
            let now = CACurrentMediaTime()
            self?.updateState { current in
                var current = current
                if current.feedback.finishUndo(post.identity, channel: post.peer.id) {
                    current.postAppearTimes = NewsFeedbackTiming.pruned(current.postAppearTimes, now: now)
                    current.postAppearTimes[post.identity] = now
                }
                return current
            }
        })
    }

    private func chooseFeedback(_ post: NewsPost, choice: NewsPostFeedbackChoice) {
        var others: [String] = []
        if choice.hidesChannel {
            let posts = feedbackPosts()
            let visible = visibleFeedbackPosts()
            others = stateValue.with { $0.feedback.others(of: post.identity, channel: post.peer.id, in: posts, visible: visible) }
        }
        guard updateFeedback({ $0.choose(post.identity, channel: post.peer.id, choice: choice, others: others) }) else {
            return
        }
        dislikedMessageIds.removeValue(forKey: post.identity)
        if choice.hidesChannel {
            post.report(.hideChannel, service: self.feedService)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        for (index, other) in others.enumerated() {
            afterFeedbackDelay(NewsFeedbackTiming.othersFadeDelay(index: index), { [weak self] in
                guard let self = self, self.updateFeedback({ $0.beginLingeringFade(other) }) else {
                    return
                }
                self.afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
                    self?.updateFeedback({ $0.finishLingeringFade(other) })
                })
            })
        }
        afterFeedbackDelay(NewsFeedbackTiming.panelLeaveDelay(othersCount: others.count), { [weak self] in
            guard let self = self, self.updateFeedback({ $0.beginPanelLeave(post.identity) }) else {
                return
            }
            self.afterFeedbackDelay(NewsFeedbackTiming.fadeOut, { [weak self] in
                self?.updateFeedback({ $0.finishPanelLeave(post.identity) })
            })
        })
    }

    private func feedbackPosts() -> [(post: String, channel: PeerId)] {
        let items = stateValue.with { $0.forYou?.items } ?? []
        return items.compactMap { item in
            if case let .post(post) = item {
                return (post: post.identity, channel: post.peer.id)
            }
            return nil
        }
    }

    private func visibleFeedbackPosts() -> Set<String> {
        guard isLoaded() else {
            return []
        }
        let tableView = forYouList.tableView
        let topInset = tableView.contentInsets.top
        let viewport = NSMakeRect(0, tableView.documentOffset.y + topInset, tableView.frame.width, tableView.frame.height - topInset)
        var result = Set<String>()
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem, tableView.rectOf(item: item).intersects(viewport) {
                result.insert(item.post.identity)
            }
            return true
        })
        return result
    }

    private func castVote(_ vote: NewsPostVote, messageId: MessageId) {
        if let request = voteQueue.cast(vote, messageId: messageId) {
            sendVote(request)
        }
    }

    private func sendVote(_ request: NewsPostVoteRequest) {
        let signal = self.feedService.vote(request.vote, messageId: request.messageId)
        _ = (signal |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            guard let self = self, let next = self.voteQueue.finished() else {
                return
            }
            self.sendVote(next)
        })
    }

    private func closeRevealedRows(except stableId: AnyHashable? = nil) {
        guard isLoaded() else {
            return
        }
        (search?.genericView.tableView ?? activeTableView).enumerateExistingItemViews { item, view in
            if item.stableId != stableId {
                (view as? NewsPostRowView)?.closeReveal()
            }
        }
    }

    private func handleRevealSwipe(_ direction: SwipeDirection, isActive: Bool) -> SwipeHandlerResult {
        let swipeState: SwipeState
        switch direction {
        case let .left(state), let .right(state):
            swipeState = state
        case .none:
            return .failed
        }
        switch swipeState {
        case .start:
            guard isShown, context.layout != .minimisize, let window = self.window else {
                return .failed
            }
            let tableView = search?.genericView.tableView ?? activeTableView
            let location = window.mouseLocationOutsideOfEventStream
            let row = tableView.row(at: tableView.clipView.convert(location, from: nil))
            guard row != -1, let item = tableView.item(at: row) as? NewsPostRowItem, let view = item.view as? NewsPostRowView, view.consumesHorizontalScroll(atWindowPoint: location) else {
                return .failed
            }
            if view.hasHorizontalGallery(at: location) { return .failed }
            closeRevealedRows(except: item.stableId)
            guard view.handleRevealSwipe(direction, cancelled: false) else {
                return .failed
            }
            return .success(RevealTableItemController(item: item))
        case let .swiping(_, controller), let .success(_, controller), let .failed(_, controller):
            guard let controller = controller as? RevealTableItemController, let view = controller.item.view as? NewsPostRowView else {
                return .nothing
            }
            _ = view.handleRevealSwipe(direction, cancelled: !isActive)
            return .nothing
        }
    }

    private func updateTimeTimer() {
        if isShown && context.window.occlusionState.contains(.visible) {
            if timeTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: { [weak self] in
                    self?.updateVisibleTimes()
                }, queue: Queue.mainQueue())
                timeTimer = timer
                timer.start()
                updateVisibleTimes()
            }
        } else {
            timeTimer?.invalidate()
            timeTimer = nil
        }
    }

    private func updateVisibleTimes() {
        guard isLoaded() else {
            return
        }
        let now = context.timestamp
        activeTableView.enumerateVisibleItems(with: { item in
            (item as? NewsPostRowItem)?.updateTime(now: now)
            return true
        })
    }

    private func updatePill(animated: Bool) {
        guard isLoaded() else {
            return
        }
        addedList.genericView.updatePill(title: pillTitle(), animated: animated)
        forYouList.genericView.updatePill(title: forYouPillTitle(), animated: animated)
    }

    private func forYouPillTitle() -> String? {
        guard !forYouUnseenPosts.isEmpty, search == nil,
              stateValue.with({ $0.reloading }) != .recommended else { return nil }
        let table = forYouList.tableView
        let topInset = table.contentInsets.top
        let viewport = CGRect(x: 0, y: table.documentOffset.y + topInset, width: table.frame.width, height: max(0, table.frame.height - topInset))
        var firstVisible: Int?
        var firstFullyVisible: Int?
        table.enumerateVisibleItems(with: { item in
            let rect = table.rectOf(item: item)
            if firstVisible == nil, rect.maxY > viewport.minY + 1, rect.minY < viewport.maxY {
                firstVisible = item.index
            }
            if firstFullyVisible == nil, viewport.insetBy(dx: -0.5, dy: -0.5).contains(rect) {
                firstFullyVisible = item.index
            }
            return firstFullyVisible == nil
        })
        let show = forYouUnseenPosts.hasPostsAbove(rows: table.allItems.map(\.stableId), firstVisible: firstVisible, firstFullyVisible: firstFullyVisible, atTop: isAtTop(table))
        return show ? newsNewPostsPillTitle() : nil
    }

    private func pillTitle() -> String? {
        let state = stateValue.with { $0 }
        guard search == nil, !addedJumpInFlight, !state.addedJumping, state.reloading != .added, let feed = state.added else {
            return nil
        }
        if feed.state.hasNewer {
            return newsNewPostsPillTitle()
        }
        guard let readMax = feed.state.readMaxPosition else {
            return nil
        }
        let tableView = addedList.tableView
        let viewportMinY = tableView.documentOffset.y + tableView.contentInsets.top
        var firstVisibleIndex: Int?
        tableView.enumerateVisibleItems(with: { item in
            if tableView.rectOf(item: item).maxY > viewportMinY + 1 {
                firstVisibleIndex = item.index
                return false
            }
            return true
        })
        guard let firstVisibleIndex = firstVisibleIndex else {
            return nil
        }
        var unreadAbove = 0
        for index in 0 ..< firstVisibleIndex {
            if let item = tableView.item(at: index) as? NewsPostRowItem, item.post.position > readMax {
                unreadAbove += 1
            }
        }
        if unreadAbove == 0 {
            return nil
        }
        let key = "News.NewPostsCount_other"
        let translation = translate(key: key, [unreadAbove])
        let title = translation == key || translation == "UndefinedKey" ? strings().newsControllerNewCountOther(unreadAbove) : translation
        return "↑ \(title)"
    }

    private func pillTapped() {
        goToTopOfAdded()
    }

    private func toggleInterest(_ id: Int32) {
        let state = stateValue.with { $0 }
        var selection = state.selectedInterestIds
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        let ordered = (state.interests?.categories.map { $0.id } ?? []).filter { selection.contains($0) }
        updateState { current in
            var current = current
            current.pendingInterests = ordered
            current.interestsTouched = true
            return current
        }

        interestsTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: newsInterestsSaveDelay, repeat: false, completion: { [weak self] in
            self?.saveInterests()
        }, queue: Queue.mainQueue())
        interestsTimer = timer
        timer.start()
    }

    private func saveInterests() {
        interestsTimer = nil
        guard let selection = stateValue.with({ $0.pendingInterests }) else {
            return
        }
        saveInterestsDisposable.set((self.feedService.setInterestCategories(ids: selection) |> deliverOnMainQueue).startStrict(completed: { [weak self] in
            guard let self = self, self.stateValue.with({ $0.pendingInterests }) == selection else {
                return
            }
            self.updateState { current in
                var current = current
                current.pendingInterests = nil
                return current
            }
            if self.stateValue.with({ $0.forYou?.hasPosts }) != true {
                self.forYouFeed?.refresh()
            }
        }))
    }

    private func performEmptyAction(_ action: NewsEmptyAction) {
        switch action {
        case .retryForYou:
            forYouFeed?.loadMore()
        case .refreshForYou:
            resetForYouOpeningForManualRefresh()
            forYouFeed?.refresh()
        case .retryAdded:
            addedFeed?.reload()
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.forYouReadTracking = NewsReadTracking(context: self.context, service: self.feedService, surface: .feed)
        self.addedReadTracking = NewsReadTracking(context: self.context, service: self.feedService, surface: .feed)
        let notifications: [(Notification.Name, AnyObject?)] = [
            (NSApplication.didResignActiveNotification, nil),
            (NSWindow.didResignKeyNotification, self.context.window),
            (NSWindow.didBecomeKeyNotification, self.context.window)
        ]
        self.readObservers = notifications.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                self?.trackNewsReading()
            }
        }

        let context = self.context
        let window = context.window
        let initialSize = self.atomicSize
        let forYouPrevious = Atomic<[AppearanceWrapperEntry<NewsEntry>]?>(value: nil)
        let addedPrevious = Atomic<[AppearanceWrapperEntry<NewsEntry>]?>(value: nil)
        let addedPreviousReposition = Atomic<Int?>(value: nil)
        let forYouPreviousSkeleton = Atomic<Bool>(value: false)
        let forYouPreviousOpenBatch = Atomic<Int>(value: 0)
        let addedPreviousSkeleton = Atomic<Bool>(value: false)
        let forYouScrolledToTop = self.forYouScrolledToTop

        let pagesRect = genericView.pagesRect
        for list in [forYouList, addedList] {
            list._frameRect = NSMakeRect(0, 0, pagesRect.width, pagesRect.height)
            list.loadViewIfNeeded()
            list.genericView.topInset = genericView.headerHeight
            list.tableView.contentInsets.bottom = containerContentInsets.bottom
        }
        addedList.genericView.installPill(action: { [weak self] in
            self?.pillTapped()
        })
        forYouList.genericView.installPill(action: { [weak self] in
            self?.forYouList.tableView.scroll(to: .upOffset(true, 0))
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.readyOnce() }
        let pullToRefresh = NewsPullToRefresh(dropView: genericView.refreshDropView)
        pullToRefresh.canPull = { [weak self] tableView in
            return self?.canPullToRefresh(tableView) ?? false
        }
        pullToRefresh.refresh = { [weak self] tableView in
            self?.pullRefresh(tableView)
        }
        pullToRefresh.isRefreshing = { [weak self] tableView in
            return self?.isPullRefreshing(tableView) ?? false
        }
        pullToRefresh.impact = { [weak self] tableView in
            self?.pullImpact(tableView)
        }
        for list in [forYouList, addedList] {
            pullToRefresh.attach(list.genericView, baseInset: genericView.headerHeight)
        }
        self.pullToRefresh = pullToRefresh
        preload()
        let initialPage = stateValue.with { $0.tab == .added ? 1 : 0 }
        let section = SectionViewController(sections: [SectionControllerItem(title: { "" }, controller: forYouList), SectionControllerItem(title: { "" }, controller: addedList)], selected: initialPage, hasBar: false)
        genericView.segmentView.updateSelection(position: CGFloat(initialPage), animated: false)
        section._frameRect = pagesRect
        section.loadViewIfNeeded()
        section.genericView._backgroundColor = .clear
        section.selectionUpdateHandler = { [weak self] index in
            self?.didSelectPage(index)
        }
        section.selectorPositionHandler = { [weak self] position, animated in
            self?.genericView.segmentView.updateSelection(position: position, animated: animated)
        }
        self.section = section
        genericView.set(pagesView: section.genericView)
        genericView.activeTableView = { [weak self] in
            return self?.search?.genericView.tableView ?? self?.activeTableView
        }

        let showJoinError: (JoinChannelError) -> Void = { error in
            switch error {
            case .inviteRequestSent:
                showModalText(for: window, text: strings().chatSendJoinRequestInfo, title: strings().chatSendJoinRequestTitle)
            default:
                showModalText(for: window, text: strings().unknownError)
            }
        }

        let service = self.feedService
        let arguments = NewsArguments(context: context, service: service, open: { [weak self] post in
            self?.updateState { current in
                var current = current
                current.selectedPostId = post.messageId
                return current
            }
            post.report(.openPost, service: service)
            NewsHooks.shared.openMessage(context, post.messageId, post.recommendation(for: post.messageId))
        }, openPeer: { post in
            post.report(.openChannel, service: service)
            NewsHooks.shared.openPeer(context, post.peer.id, post.recommendation(for: post.messageId))
        }, addToChats: { peer in
            _ = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peer.id, hash: nil) |> deliverOnMainQueue, for: window).startStandalone(next: { result in
                if case .joined = result {
                    _ = context.engine.peers.updatePeerMuteSetting(peerId: peer.id, threadId: nil, muteInterval: Int32.max).startStandalone()
                    showModalText(for: window, text: strings().newsControllerAddedToChats(peer.displayTitle))
                }
            }, error: showJoinError)
        }, updateNews: { peer, added in
            if added {
                _ = showModalProgress(signal: context.engine.peers.joinChannel(peerId: peer.id, hash: nil, forNews: true) |> deliverOnMainQueue, for: window).startStandalone(next: { result in
                    if case .joined = result {
                        showModalText(for: window, text: strings().newsControllerAddedToNews(peer.displayTitle))
                    }
                }, error: showJoinError)
            } else {
                _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)) |> deliverOnMainQueue).startStandalone(next: { current in
                    if case let .channel(channel)? = current, case .member = channel.participationStatus {
                        return
                    }
                    confirmLockdownDestructiveAction(for: window, title: strings().confirmDelete, information: peer.displayTitle, action: strings().confirmDelete) { confirmed in
                        if confirmed {
                            _ = context.engine.peers.removePeerChat(peerId: peer.id, reportChatSpam: false).startStandalone()
                            showModalText(for: window, text: strings().newsControllerRemovedFromNews(peer.displayTitle))
                        }
                    }
                })
            }
        }, copyLink: { link in
            copyToClipboard(link)
            showModalText(for: window, text: strings().shareLinkCopied)
        }, toggleInterest: { [weak self] id in
            self?.toggleInterest(id)
        }, performEmptyAction: { [weak self] action in
            self?.performEmptyAction(action)
        }, swipeAction: { [weak self] post, action in
            self?.postSwipeAction(action, post: post)
        }, undoFeedback: { [weak self] post in
            self?.undoFeedback(post)
        }, chooseFeedback: { [weak self] post, choice in
            self?.chooseFeedback(post, choice: choice)
        })
        arguments.recordReadActivity = { [weak self] in self?.trackNewsReading(activity: true) }
        arguments.expandText = { [weak self] post in
            self?.updateState { value in var state = value; state.expandedText.insert(post.identity); return state }
        }
        arguments.toggleDisplayMode = { [weak self] post in
            self?.updateState { value in
                var state = value
                state.rowModes[post.presentationScope, default: [:]][post.identity] = post.displayMode == .compact ? .expanded : .compact
                return state
            }
        }
        self.arguments = arguments

        genericView.segmentView.didSelect = { [weak self] index in
            guard let self = self, let section = self.section else {
                return
            }
            if index == section.selectedIndex {
                self.scrollActiveListToTop()
                return
            }
            section.select(index, true)
        }

        genericView.searchView.searchInteractions = SearchInteractions({ [weak self] state, animated in
            switch state.state {
            case .Focus:
                self?.showSearch(animated: animated)
            case .None:
                self?.hideSearch(animated: animated)
            }
        }, { [weak self] state in
            self?.search?.request(state.request)
        }, responderModified: { [weak self] state in
            self?.context.isInGlobalSearch = state.responder
        })

        genericView.changeNewsMode = { [weak self] mode in
            self?.changeDisplayMode(mode)
        }
        genericView.moreButton.contextMenu = { [weak self] in
            let menu = ContextMenu(betterInside: true)
            menu.addItem(ContextMenuItem(strings().newsControllerReloadFeed, handler: {
                self?.reloadFeed()
            }, itemImage: MenuAnimation.menu_reload.value))
            menu.addItem(ContextMenuItem(strings().newsControllerMarkAllRead, handler: {
                self?.addedFeed?.markAllRead()
            }, itemImage: MenuAnimation.menu_read.value))
            menu.addItem(ContextSeparatorItem())
            for mode in NewsDisplayMode.allCases {
                menu.addItem(newsDisplayModeMenuItem(mode: mode, selected: self?.stateValue.with({ $0.displayMode }), change: { [weak self] mode in
                    self?.changeDisplayMode(mode)
                }))
            }
            return menu
        }

        for list in [forYouList, addedList] {
            list.tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: true, { [weak self] _ in
                self?.updateHistoryPreload()
            }))
        }

        forYouList.tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            guard let self = self else {
                return
            }
            self.trackNewsReading(activity: true)
            _ = self.forYouScrolledToTop.swap(self.isAtTop(self.forYouList.tableView))
            self.updatePill(animated: true)
            let offset = self.forYouList.tableView.documentOffset.y
            if offset != self.forYouRevealScrollOffset {
                self.forYouRevealScrollOffset = offset
                self.closeRevealedRows()
            }
        }))

        addedList.tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.trackAddedReading(activity: true)
            self?.updatePill(animated: true)
        }))

        forYouList.tableView.setScrollHandler { [weak self] position in
            guard let self = self, self.search == nil else {
                return
            }
            if case .bottom = position.direction {
                self.loadMoreForYou()
            }
        }

        addedList.tableView.setScrollHandler { [weak self] position in
            guard let self = self, self.search == nil else {
                return
            }
            switch position.direction {
            case .bottom:
                self.addedFeed?.loadOlder()
            case .top:
                self.addedFeed?.loadNewer()
            case .none:
                break
            }
        }

        actionsDisposable.add((context.globalPeerHandler.get() |> deliverOnMainQueue).startStrict(next: { [weak self] location in
            self?.updateState { current in
                var current = current
                if let selected = current.selectedPostId, location?.peerId != selected.peerId {
                    current.selectedPostId = nil
                }
                return current
            }
        }))

        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil, using: { [weak self] _ in
            guard let self = self, self.isShown else {
                return
            }
            self.addedFeed?.revalidate()
            self.refreshForYouOnOpen()
            self.trackAddedReading()
        })

        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: nil, using: { [weak self] _ in
            self?.updateTimeTimer()
            self?.trackAddedReading()
        })

        let forYouTransition: Signal<(TableUpdateTransition, NewsModeStage?, Int?), NoError> = combineLatest(queue: prepareQueue, statePromise.get(), appearanceSignal)
        |> map { state, appearance -> (TableUpdateTransition, NewsModeStage?, Int?) in
            let entries = newsEntries(state, tab: .recommended).map {
                AppearanceWrapperEntry(entry: $0, appearance: appearance)
            }
            let previous = forYouPrevious.swap(entries)
            let skeleton = state.reloading == .recommended
            let showsSkeleton = skeleton && !forYouPreviousSkeleton.swap(skeleton)
            let scroll: NewsScroll = previous?.isEmpty != false ? .initial : (showsSkeleton ? .top : .keep)
            let openBatchChanged = forYouPreviousOpenBatch.swap(state.forYouOpenBatch) != state.forYouOpenBatch
            return (prepareTransition(left: previous ?? [], right: entries, initialSize: initialSize.with { $0 }, arguments: arguments, scroll: scroll, preservesPrepends: openBatchChanged || !forYouScrolledToTop.with { $0 }), state.modeStage, openBatchChanged ? state.forYouOpenBatch : nil)
        }
        |> deliverOnMainQueue

        let addedTransition: Signal<(TableUpdateTransition, NewsModeStage?), NoError> = combineLatest(queue: prepareQueue, statePromise.get(), appearanceSignal)
        |> map { state, appearance -> (TableUpdateTransition, NewsModeStage?) in
            let entries = newsEntries(state, tab: .added).map {
                AppearanceWrapperEntry(entry: $0, appearance: appearance)
            }
            let previous = addedPrevious.swap(entries)
            let previousReposition = addedPreviousReposition.swap(state.addedReposition)
            let skeleton = state.addedJumping || state.reloading == .added
            let showsSkeleton = skeleton && !addedPreviousSkeleton.swap(skeleton)
            let scroll: NewsScroll
            if previous?.isEmpty != false {
                scroll = newsAddedScroll(state)
            } else if previousReposition != state.addedReposition {
                scroll = newsAddedScroll(state)
            } else if showsSkeleton {
                scroll = .top
            } else {
                scroll = .keep
            }
            return (prepareTransition(left: previous ?? [], right: entries, initialSize: initialSize.with { $0 }, arguments: arguments, scroll: scroll, preservesPrepends: true), state.modeStage)
        }
        |> deliverOnMainQueue

        forYouTransitionDisposable.set(forYouTransition.startStrict(next: { [weak self] transition, stage, openBatch in
            self?.apply(transition, tab: .recommended, stage: stage, openBatch: openBatch)
        }))

        addedTransitionDisposable.set(addedTransition.startStrict(next: { [weak self] transition, stage in
            self?.apply(transition, tab: .added, stage: stage)
        }))
    }

    private func isAtTop(_ tableView: TableView) -> Bool {
        return tableView.documentOffset.y <= -genericView.headerHeight
    }

    private func tab(of tableView: TableView) -> NewsTab {
        return tableView === addedList.tableView ? .added : .recommended
    }

    private func canPullToRefresh(_ tableView: TableView) -> Bool {
        guard isShown, search == nil, tableView === activeTableView else {
            return false
        }
        let state = stateValue.with { $0 }
        switch tab(of: tableView) {
        case .recommended:
            return state.forYou?.hasPosts == true
        case .added:
            return state.added?.posts.isEmpty == false
        }
    }

    private func resetForYouOpeningForManualRefresh() {
        forYouOpening.noteRefresh(now: Date().timeIntervalSince1970)
        forYouOpenRefresh = nil
        forYouUnseenPosts.clear()
        forYouPendingUnseen.removeAll()
    }

    private func pullRefresh(_ tableView: TableView) {
        switch tab(of: tableView) {
        case .recommended:
            resetForYouOpeningForManualRefresh()
            forYouFeed?.refresh()
        case .added:
            addedFeed?.loadNewer(force: true)
        }
    }

    private func isPullRefreshing(_ tableView: TableView) -> Bool {
        let state = stateValue.with { $0 }
        switch tab(of: tableView) {
        case .recommended:
            return state.forYou?.state.isRefreshing == true
        case .added:
            return state.added?.state.isLoadingNewer == true || state.added?.state.isLoadingInitial == true
        }
    }

    private func pullImpact(_ tableView: TableView) {
        let tab = self.tab(of: tableView)
        let transitions = pendingTransitions.removeValue(forKey: tab) ?? []
        var fresh: [AnyHashable] = []
        for (transition, stage) in transitions {
            for (_, item) in transition.inserted where item is NewsPostRowItem {
                fresh.append(item.stableId)
            }
            apply(TableUpdateTransition(deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated, animated: false, state: .none(nil), grouping: transition.grouping), tab: tab, stage: stage)
        }
        newsLensIn(tableView, stableIds: fresh)
    }

    private func apply(_ transition: TableUpdateTransition, tab: NewsTab, stage: NewsModeStage?, openBatch: Int? = nil) {
        let tableView = self.tableView(tab)
        if let pullToRefresh = pullToRefresh, pullToRefresh.holds(tableView) {
            if let openBatch {
                forYouPendingUnseen.removeValue(forKey: openBatch)
            }
            pendingTransitions[tab, default: []].append((transition, stage))
            return
        }
        var previousShimmerFrame: NSRect?
        var previousShimmerFills = false
        if let item = tableView.item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem, item.view != nil {
            previousShimmerFrame = tableView.rectOf(index: item.index)
            previousShimmerFills = item.fills
        }
        let hadContent = tableView.count > 0 && !previousShimmerFills
        let listView = tab == .recommended ? forYouList.genericView : addedList.genericView
        listView.merge(transition)
        if let openBatch, let ids = forYouPendingUnseen.removeValue(forKey: openBatch) {
            forYouUnseenPosts.add(ids)
        }
        var shimmerFrame: NSRect?
        var shimmerFills = false
        if let item = tableView.item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem {
            tableView.noteHeightOfRow(item.index, false)
            shimmerFrame = tableView.rectOf(index: item.index)
            shimmerFills = item.fills
        }
        if let previousShimmerFrame, previousShimmerFrame != shimmerFrame {
            fadeOutShimmer(frame: previousShimmerFrame, in: tableView)
        }
        if tableView.count > 0 {
            let isFirstContent = tabsWithContent.insert(tab).inserted
            if !isFirstContent, !hadContent, !shimmerFills {
                newsCascadeIn(tableView)
            }
        }
        switch tab {
        case .recommended:
            _ = forYouScrolledToTop.swap(isAtTop(tableView))
        case .added:
            switch transition.state {
            case .bottom, .up, .upOffset:
                addedRepositionOffset = tableView.documentOffset.y
                addedAwaitingReposition = false
            default:
                break
            }
        }
        if tab == .added, addedSlideAwaitingSkeleton {
            let showsSkeleton = (tableView.item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem)?.fills == true
            if showsSkeleton || !stateValue.with({ $0.addedJumping }) {
                addedSlideAwaitingSkeleton = false
                addedList.genericView.endJumpSlide()
            }
        }
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(tab, force: false)
        updatePill(animated: true)
        if tableView.count > 0, tab == stateValue.with({ $0.tab }) {
            readyOnce()
        }
        if let stage, tab == stage.tab, stateValue.with({ $0.modeStage == stage }) {
            switch stage.phase {
            case .visible:
                let targetMode = stateValue.with { $0.displayMode }
                let appliedVisibleMode = transition.updated.contains { _, item in
                    guard let post = item as? NewsPostRowItem else { return false }
                    return stage.visiblePostIds.contains(post.post.identity) && post.post.displayMode == targetMode
                }
                if appliedVisibleMode {
                    updateState { value in
                        var state = value
                        if state.modeStage == stage { state.modeStage?.advance() }
                        return state
                    }
                }
            case .remaining:
                updateState { value in
                    var state = value
                    if state.modeStage == stage {
                        if stage.remainingPosts.isEmpty { state.modeStage = nil }
                        else { state.modeStage?.advance() }
                    }
                    return state
                }
            }
        }
    }

    private func didSelectPage(_ index: Int) {
        let tab: NewsTab = index == 0 ? .recommended : .added
        guard tab != stateValue.with({ $0.tab }) else {
            return
        }
        closeRevealedRows()
        updateState { current in
            var current = current
            current.tab = tab
            return current
        }
        if tab == .added {
            if addedRepositionPending {
                requestAddedReposition()
            }
            addedFeed?.revalidate()
        } else {
            refreshForYouOnOpen()
        }
        updateHistoryPreload()
        updateVisibleTimes()
        trackAddedReading()
        checkEdges(tab, force: true)
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        guard isLoaded() else {
            return
        }
        forYouList.tableView.contentInsets.bottom = insets.bottom
        addedList.tableView.contentInsets.bottom = insets.bottom
        search?.genericView.tableView.contentInsets.bottom = insets.bottom
    }

    private func showSearch(animated: Bool) {
        guard search == nil, isLoaded() else {
            return
        }
        guard let arguments = self.arguments else {
            return
        }
        let search = NewsSearchController(context: context, arguments: arguments)
        self.search = search
        self.trackNewsReading()
        updateState { value in var state = value; state.searchVisible = true; return state }
        let presentation = stateValue.with { $0 }
        search.updatePresentation(mode: presentation.displayMode, rowModes: presentation.rowModes[2] ?? [:], expandedText: presentation.expandedText)
        updatePill(animated: animated)

        let controller = search
        controller._frameRect = genericView.searchRect
        controller.navigationController = self.navigationController
        controller.loadViewIfNeeded()
        search.genericView.tableView.contentInsets.bottom = containerContentInsets.bottom
        search.request(genericView.searchView.query)

        searchLoadingDisposable.set(search.isLoading.startStrict(next: { [weak self] isLoading in
            self?.genericView.searchView.isLoading = isLoading
        }))

        searchReadyDisposable.set((controller.ready.get() |> filter { $0 } |> take(1)).startStrict(next: { [weak self, weak controller] _ in
            guard let self = self, let controller = controller, self.search === controller else {
                return
            }
            controller.didSetReady = true
            self.genericView.showSearch(controller.view, animated: animated, completion: { [weak self, weak controller] in
                guard let self = self, let controller = controller, self.search === controller, self.isShown else {
                    return
                }
                controller.viewDidAppear(animated)
                self.trackNewsReading()
            })
        }))
    }

    private func hideSearch(animated: Bool) {
        guard let search = self.search else {
            return
        }
        self.search = nil
        search.updateReadTracking(active: false)
        updateState { value in var state = value; state.searchVisible = false; return state }
        searchReadyDisposable.set(nil)
        searchLoadingDisposable.set(nil)
        genericView.searchView.isLoading = false
        updatePill(animated: animated)

        let controller = search
        let animated = animated && controller.didSetReady
        if isShown {
            controller.viewWillDisappear(animated)
            controller.viewDidDisappear(true)
        }
        genericView.hideSearch(animated: animated)

        refreshForYouOnOpen()
        trackAddedReading()
        checkEdges(force: true)
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        guard context.layout != .minimisize else {
            return .invoked
        }
        let searchView = genericView.searchView
        if searchView.state == .None {
            return searchView.changeResponder() ? .invoked : .rejected
        } else if searchView.state == .Focus && !searchView.query.isEmpty {
            searchView.change(state: .None, true)
            return .invoked
        }
        return .rejected
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        section?.viewWillAppear(animated)
        if let controller = search, controller.didSetReady {
            controller.viewWillAppear(animated)
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isShown = true
        section?.viewDidAppear(animated)
        updateTimeTimer()
        addedFeed?.revalidate()
        refreshForYouOnOpen()
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(force: true)

        context.window.set(handler: { [weak self] _ in
            return self?.escapeKeyAction() ?? .invokeNext
        }, with: self, for: .Escape, priority: .low)

        context.window.add(swipe: { [weak self] direction, isActive -> SwipeHandlerResult in
            return self?.handleRevealSwipe(direction, isActive: isActive) ?? .failed
        }, with: forYouList.tableView, identifier: "news-for-you", priority: .high)

        if let controller = search, controller.didSetReady {
            controller.viewDidAppear(animated)
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.window.removeAllHandlers(for: self)
        context.window.removeAllHandlers(for: forYouList.tableView)
        closeRevealedRows()
        isShown = false
        trackNewsReading()
        section?.viewWillDisappear(animated)
        search?.viewWillDisappear(animated)
    }

    public override func windowDidBecomeKey() {
        super.windowDidBecomeKey()
        trackAddedReading()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isShown = false
        section?.viewDidDisappear(animated)
        updateTimeTimer()
        preloader.clearHistory()
        search?.viewDidDisappear(animated)
    }

    public override func focusSearch(animated: Bool, text: String? = nil) {
        genericView.searchView.change(state: .Focus, animated)
        if let text = text {
            genericView.searchView.setString(text)
        }
    }

    public override func scrollup(force: Bool = false) {
        super.scrollup(force: force)
        scrollActiveListToTop()
    }

    deinit {
        for observer in self.readObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.forYouReadTracking?.finish()
        self.addedReadTracking?.finish()
        forYouTransitionDisposable.dispose()
        addedTransitionDisposable.dispose()
        forYouDisposable.dispose()
        addedDisposable.dispose()
        interestsDisposable.dispose()
        saveInterestsDisposable.dispose()
        searchReadyDisposable.dispose()
        searchLoadingDisposable.dispose()
        actionsDisposable.dispose()
        feedbackDisposable.dispose()
        interestsTimer?.invalidate()
        timeTimer?.invalidate()
        if let activeObserver = activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
        if let occlusionObserver = occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }
}

import Foundation
import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import NewsRules
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

final class NewsFeedModel {
    struct SearchLink {
        let presentation: ([Value]) -> Void
        let tracking: (Bool, Bool) -> Void
        let closeReveal: () -> Void
    }
    var standalone = false
    let context: any AccountContextProtocol
    let surface = NewsLoomSurface()
    let forYouList: NewsFeedPage
    let addedList: NewsFeedPage
    let avatars: any LoomPeerAvatarSource
    let images: NewsRowImages
    let statePromise: ValuePromise<NewsState>
    let stateValue: Atomic<NewsState>
    let preloader: NewsContentPreloader
    let forYouScrolledToTop = Atomic<Bool>(value: true)
    let transitionsDisposable = MetaDisposable()
    let feedsDisposable = MetaDisposable()
    let saveInterestsDisposable = MetaDisposable()
    let modeStageDisposable = MetaDisposable()
    let actionsDisposable = DisposableSet()
    lazy var feedInteraction = NewsFeedInteractionDriver(model: self)
    let translationQueue = Queue(name: "org.telegram.news.translation", qos: .utility)

    var feedSettings: EngineFeedSettings?
    var startTabResolved = false
    var requestedTranslations: [EngineMessage.Id: String] = [:]
    var onStartTab: ((Int) -> Void)?
    var voteQueue = NewsPostVoteQueue<EngineMessage.Id>()
    var dislikedMessageIds: [String: EngineMessage.Id] = [:]
    var forYouRevealScrollOffset: CGFloat = 0
    var offerFresh = false
    var replacing = false
    var forYouVisible = false
    var pendingDislikes = 0
    let replacementTimeout = MetaDisposable()
    var forYouRetryLoadMore = false
    var tabsWithContent: Set<NewsTab> = []
    var addedJumpInFlight = false
    var addedSlideAwaitingSkeleton = false
    var reloadSawRefreshing = false
    var forYouFeed: ForYouFeedContext?
    var addedFeed: AddedFeedContext?
    var appliedAddedGeneration = -1
    var addedRepositionOffset: CGFloat?
    var addedRepositionPending = true
    var addedAwaitingReposition = false
    var previousItemCounts: [NewsTab: Int] = [:]
    var timeTimer: SwiftSignalKit.Timer?
    var lastClockNow: Int32 = 0
    var clockUpdated: ((Int32) -> Void)?
    var observers: [NSObjectProtocol] = []
    let windowActivity: NewsWindowActivity
    var forYouReadTracking: NewsReadTracking?
    var addedReadTracking: NewsReadTracking?
    var arguments: NewsArguments?
    var pullToRefresh: NewsPullToRefresh?
    var pendingTransitions: [NewsTab: [(NewsFeedUpdate, NewsModeStage?)]] = [:]
    var transitionInputs: (initialSize: Atomic<NSSize>, arguments: NewsArguments)?
    private(set) var feedsSuspended = false
    var nextModeStageId = 0
    var isAttached = false
    var isShown = false { didSet { if oldValue != isShown { updateState { $0.shown = isShown } } } }
    var searchLink: SearchLink? { didSet { if searchLink != nil { stopShowingForYou() } } }
    weak var readerPane: NewsFeedPage?
    var readerPage: Int?
    var readerPullImpact: ((NewsFeedList) -> Void)?
    var onContent: (() -> Void)?
    lazy var feedAccess = NewsFeedAccessCoordinator(effects: NewsFeedAccessEffects(
        startFeeds: { [weak self] in self?.startFeeds() },
        retryForYou: { [weak self] in self?.loadMoreForYou() },
        retryAdded: { [weak self] in self?.addedFeed?.reload() }
    ))

    init(context: any AccountContextProtocol) {
        self.context = context
        windowActivity = NewsWindowActivity(context.window)
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: NewsFeedRows.avatarFont)
        avatars.loadsPlaceholdersSynchronously = true
        let images = NewsRowImages(fallback: avatars)
        self.avatars = avatars
        self.images = images
        forYouList = NewsFeedPage(tab: 0, surface: surface)
        addedList = NewsFeedPage(tab: 1, surface: surface)
        for page in [forYouList, addedList] {
            page.feed.rows.share(avatars: avatars, images: images)
            page.feed.rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        }
        let initialState = NewsState()
        statePromise = ValuePromise(initialState, ignoreRepeated: true)
        stateValue = Atomic(value: initialState)
        preloader = NewsContentPreloader(context: context)
    }

    deinit {
        replacementTimeout.dispose()
        observers.forEach(NotificationCenter.default.removeObserver)
        forYouReadTracking?.finish()
        addedReadTracking?.finish()
        transitionsDisposable.dispose()
        feedsDisposable.dispose()
        saveInterestsDisposable.dispose()
        modeStageDisposable.dispose()
        actionsDisposable.dispose()
        timeTimer?.invalidate()
    }

    var currentPage: Int { stateValue.with(\.tab.index) }
    var lists: [NewsFeedPage] { [forYouList, addedList] }
    var activeFeedTable: NewsFeedList { tableView(stateValue.with(\.tab)) }
    var readerList: NewsFeedList? { readerPane?.feed }
    var addedUserScrolled: Bool { isAttached && addedRepositionOffset.map { abs(addedList.feed.documentOffset.y - $0) > 1 } == true }

    func list(_ tab: NewsTab) -> NewsFeedPage { tab == .recommended ? forYouList : addedList }
    func tableView(_ tab: NewsTab) -> NewsFeedList { list(tab).feed }
    func isAtTop(_ tableView: NewsFeedList) -> Bool { tableView.documentOffset.y <= -tableView.contentInsets.top }
    func visibleViewport(of table: NewsFeedList, clampingHeight: Bool = false) -> CGRect {
        let topInset = table.contentInsets.top
        let height = table.frame.height - topInset
        return CGRect(x: 0, y: table.documentOffset.y + topInset, width: table.frame.width, height: clampingHeight ? max(0, height) : height)
    }

    func isActiveSurface(_ scope: Int) -> Bool {
        let state = stateValue.with { $0 }
        return state.searchVisible ? scope == 2 : scope == state.tab.index
    }

    var displayModeState: Signal<Value, NoError> {
        statePromise.get()
        |> map { NewsHomeChrome.record(mode: $0.sidebarMode, hasReader: $0.hasReader, readerMode: $0.readerMode) }
        |> distinctUntilChanged
    }

    func updateState(_ update: (inout NewsState) -> Void) {
        let state = stateValue.modify { var s = $0; update(&s); return s }
        NewsFeedTrace.section("state.promise") { statePromise.set(state) }
        NewsFeedTrace.section("state.search") { searchLink?.presentation(NewsSearchFeed.presentationArguments(state: state)) }
    }

    func setHasReader(_ hasReader: Bool) {
        guard stateValue.with(\.hasReader) != hasReader else { return }
        modeStageDisposable.set(nil)
        clearQuietRows()
        updateState { $0.hasReader = hasReader; $0.modeStage = nil; $0.selectedPostId = nil }
    }

    private func clearQuietRows() { lists.forEach { $0.feed.clearQuietRows() } }

    func setReaderMode(_ mode: NewsDisplayMode) {
        guard stateValue.with(\.readerMode) != mode else { return }
        updateState { $0.readerMode = mode }
    }

    func setBottomInset(_ inset: CGFloat) {
        lists.forEach { $0.feed.contentInsets.bottom = inset }
    }

    func changeDisplayMode(_ mode: NewsDisplayMode) {
        guard !stateValue.with(\.hasReader) else { return setReaderMode(mode) }
        let current = stateValue.with { $0 }
        guard current.displayMode != mode || !current.rowModes.isEmpty else { return }
        mode.save()
        let table = tableView(current.tab)
        let anchor = modeSwitchAnchor(table)
        let reach = mode == .compact ? table.frame.height * 3 : table.frame.height
        let viewport = CGRect(x: 0, y: table.documentOffset.y, width: table.frame.width, height: reach)
        let visiblePosts = table.allItems.compactMap { item -> NewsPostRowItem? in
            guard let post = item as? NewsPostRowItem, table.rectOf(item: item).intersects(viewport) else { return nil }
            return post
        }
        let visible = Set(visiblePosts.map(\.post.identity))
        let visibleChanges = Set(visiblePosts.filter { $0.post.displayMode != mode }.map(\.post.identity))
        let canStage = !current.searchVisible && !visibleChanges.isEmpty && pullToRefresh?.holds(table) != true
        var displayedModes: [Int: [String: NewsDisplayMode]] = [:]
        var remainingPosts: [NewsScopedPost] = []
        let scope = current.tab.index
        if canStage {
            let lists = current.tab == .recommended ? [(0, forYouList.feed), (1, addedList.feed)] : [(1, addedList.feed), (0, forYouList.feed)]
            for (listScope, list) in lists {
                var waiting: [(post: NewsScopedPost, distance: CGFloat, order: Int)] = []
                for case let post as NewsPostRowItem in list.allItems {
                    displayedModes[listScope, default: [:]][post.post.identity] = post.post.displayMode
                    if listScope != scope || !visible.contains(post.post.identity) {
                        let rect = listScope == scope ? list.rectOf(item: post) : viewport
                        waiting.append((NewsScopedPost(scope: listScope, identity: post.post.identity), max(0, viewport.minY - rect.maxY, rect.minY - viewport.maxY), waiting.count))
                    }
                }
                waiting.sort { $0.distance != $1.distance ? $0.distance < $1.distance : $0.order < $1.order }
                remainingPosts.append(contentsOf: waiting.map(\.post))
            }
            nextModeStageId += 1
            let top = table.documentOffset.y + table.contentInsets.top
            let covered = Set(visiblePosts.filter { table.rectOf(item: $0).maxY <= top + 0.5 }.map(\.stableId))
            table.quietRows(adding: covered, removing: Set(visiblePosts.map(\.stableId)))
        } else {
            clearQuietRows()
        }
        let stage = canStage ? NewsModeStage(id: nextModeStageId, tab: current.tab, visiblePostIds: visibleChanges, anchor: anchor, previousMode: current.displayMode, previousOverrides: current.rowModes, displayedModes: displayedModes, readyPostIds: [scope: visible], remainingPosts: remainingPosts) : nil
        updateState { $0.displayMode = mode; $0.rowModes.removeAll(); $0.modeStage = stage }
    }

    private func appliesVisibleModes(_ transition: NewsFeedUpdate, stage: NewsModeStage) -> Bool {
        let targetMode = stateValue.with(\.displayMode)
        return transition.updated.contains { _, item in
            (item as? NewsPostRowItem).map { stage.visiblePostIds.contains($0.post.identity) && $0.post.displayMode == targetMode } ?? false
        }
    }

    private func modeSwitchAnchor(_ table: NewsFeedList) -> AnyHashable? {
        let top = table.documentOffset.y + table.contentInsets.top
        var covered: AnyHashable?
        for item in table.allItems {
            let rect = table.rectOf(item: item)
            guard rect.maxY > top + 0.5 else { continue }
            if covered == nil, rect.maxY - top < min(48, rect.height / 3) { covered = item.stableId; continue }
            return item.stableId
        }
        return covered
    }

    func updateFeedAccess(_ isEnabled: Bool) {
        let state = stateValue.with { $0 }
        feedAccess.update(isEnabled, forYouFailed: state.forYou?.state.hasError == true, addedFailed: state.added?.state.hasError == true)
    }

    func preload() {
        let context = self.context
        feedAccess.preload { isNewsFeedEnabled(context: context) }
    }

    func startFeeds() {
        forYouFeed = context.engine.feed.forYouFeedContext(requestsHeld: false)
        addedFeed = context.engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
        subscribeFeeds()
        startSettings()
        actionsDisposable.add((context.engine.feed.interestCategories() |> deliverOnMainQueue).startStrict(next: { [weak self] interests in
            self?.updateState { $0.interests = interests }
        }))
        let preloadPosts = statePromise.get()
        |> deliverOn(translationQueue)
        |> map { $0.leadingPosts(newsPreloadPostsLimit) }
        |> distinctUntilChanged
        |> deliverOnMainQueue
        actionsDisposable.add(preloadPosts.startStrict(next: { [weak self] posts in
            NewsFeedTrace.section("state.preload") { self?.preloader.update(posts: posts) }
        }))
    }

    private func subscribeFeeds() {
        guard let forYou = forYouFeed, let added = addedFeed else { return }
        feedsSuspended = false
        let set = DisposableSet()
        set.add((newsForYouFeed(context: context, feed: forYou, firstRead: stateValue.with { $0.forYou == nil }) |> deliverOnMainQueue).startStrict(next: { [weak self] in self?.applyForYouFeed($0) }))
        set.add((newsAddedFeed(context: context, feed: added) |> deliverOnMainQueue).startStrict(next: { [weak self] in self?.applyAddedFeed($0) }))
        feedsDisposable.set(set)
    }

    func suspendFeeds(_ lists: [NewsFeedList], snapshots: [NewsFeedListSnapshot?]) {
        if !lists.isEmpty { stopTransitions() }
        if forYouFeed != nil, !feedsSuspended {
            feedsSuspended = true
            feedsDisposable.set(nil)
        }
        for (list, snapshot) in zip(lists, snapshots) {
            list.unload(retaining: snapshot?.retained ?? [:])
            list.restore(snapshot)
        }
        images.purge()
    }

    func resumeFeeds() { if feedsSuspended { subscribeFeeds() } }

    func stopShowingForYou() {
        guard forYouVisible else { return }
        forYouVisible = false
        forYouFeed?.noteShown(at: Date().timeIntervalSince1970)
    }

    func refreshForYouOnOpen(returning: Bool = false, snapshot: NewsForYouFeed? = nil) {
        let state = stateValue.with { $0 }
        guard isShown, Platform.current.application.isActive, !forYouVisible, searchLink == nil, state.tab == .recommended,
              let source = forYouFeed, source.currentState.didLoadSnapshot, let feed = snapshot ?? state.forYou, feed.state.didLoadSnapshot else { return }
        forYouVisible = true
        guard feed.hasPosts, state.reloading != .recommended, !pullHolds(.recommended) else { return }
        switch NewsForYouOpening.action(lastShown: source.currentState.lastShownTime, now: Date().timeIntervalSince1970, returning: returning) {
        case .keep: break
        case .offer: offerFresh = true; updatePill(animated: true)
        case .replace: replaceForYou()
        }
    }

    func replaceForYou() {
        guard !replacing, !pullHolds(.recommended), let source = forYouFeed else { return }
        replacing = true
        reloadSawRefreshing = false
        setReloading(.recommended)
        updatePill(animated: true)
        replacementTimeout.set((context.account.network.connectionStatus |> map { status -> Bool in
            if case .online = status { return true }
            return false
        } |> distinctUntilChanged |> mapToSignal { online in
            Signal<Void, NoError>.single(()) |> delay(online ? 30 : 5, queue: .mainQueue())
        } |> take(1)).start(next: { [weak source] in source?.cancelReplacingRefresh() }))
        source.refreshReplacing { [weak self] result in
            guard let self else { return }
            self.replacementTimeout.set(nil)
            self.replacing = false
            self.offerFresh = result == .kept
            if result == .kept {
                if self.stateValue.with(\.reloading) == .recommended { self.setReloading(nil) }
            } else {
                self.reloadSawRefreshing = true
                self.forYouList.feed.scrollToTop(animated: false)
                if self.readerPage == 0 { self.readerList?.scrollToTop(animated: false) }
            }
            self.updatePill(animated: true)
            self.loadMoreForYou(retrying: true)
        }
    }

    func loadMoreForYou(retrying: Bool = false) {
        if retrying && !forYouRetryLoadMore { return }
        guard pendingDislikes == 0, !replacing, stateValue.with({ $0.forYou?.readingHead }) != true, forYouFeed?.currentState.isRefreshing != true else { forYouRetryLoadMore = true; return }
        guard let source = forYouFeed, !retrying || source.currentState.acceptsLoadMoreBesidesRefresh else { return }
        if retrying { forYouRetryLoadMore = false }
        source.loadMore()
    }

    func shownForYouRows() -> [NewsRow] {
        Array(forYouList.feed.visibleItems()) + (readerPage == 0 ? readerList.map { Array($0.visibleItems()) } ?? [] : [])
    }

    func applyForYouFeed(_ feed: NewsForYouFeed) {
        let firstSnapshot = feed.state.didLoadSnapshot && stateValue.with { $0.forYou?.state.didLoadSnapshot } != true
        if firstSnapshot { refreshForYouOnOpen(snapshot: feed) }
        let loadsAfterRefresh = newsForYouLoadsAfterRefresh(wasRefreshing: stateValue.with { $0.forYou?.state.isRefreshing == true }, isRefreshing: feed.state.isRefreshing, isLoadingMore: feed.state.isLoadingMore, hasPosts: feed.hasPosts, hasError: feed.state.hasError, isExhausted: feed.state.isExhausted)
        var endsReload = false
        if !replacing, stateValue.with(\.reloading) == .recommended {
            if feed.state.isRefreshing { reloadSawRefreshing = true }
            else if reloadSawRefreshing || feed.state.hasError { endsReload = true }
        }
        updateState { current in
            current.forYou = feed
            if endsReload { current.reloading = nil }
        }
        if loadsAfterRefresh { DispatchQueue.main.async { [weak self] in self?.loadMoreForYou() } }
        loadMoreForYou(retrying: true)
    }

    func applyAddedFeed(_ feed: NewsAddedFeed) {
        let replaced = feed.isResolved && feed.state.windowGeneration != appliedAddedGeneration
        var reposition = false
        if replaced {
            appliedAddedGeneration = feed.state.windowGeneration
            reposition = feed.state.windowAnchor == .top || !addedUserScrolled
            addedJumpInFlight = false
        }
        let endsReload = replaced || feed.state.hasError
        updateState { current in
            var displayedFeed = feed
            if !feed.isResolved, let previous = current.added, !previous.posts.isEmpty { displayedFeed.posts = previous.posts }
            current.added = displayedFeed
            if replaced { current.addedReadMark = feed.state.windowReadMarkPosition; current.addedJumping = false }
            if endsReload, current.reloading == .added { current.reloading = nil }
        }
        if reposition { requestAddedReposition() }
    }

    func requestAddedReposition() {
        let state = stateValue.with { $0 }
        guard state.tab == .added, state.added != nil else { addedRepositionPending = true; return }
        addedRepositionPending = false
        addedAwaitingReposition = true
        updateState { $0.addedReposition += 1 }
    }

    func checkEdges(force: Bool) {
        checkEdges(.recommended, force: force)
        checkEdges(.added, force: force)
    }

    func checkEdges(_ tab: NewsTab, force: Bool) {
        guard isAttached else { return }
        let tableView = tableView(tab)
        guard !tableView.isRestoring, !tableView.isUnloaded else { return }
        let count = tableView.count
        let grew = count > (previousItemCounts[tab] ?? 0)
        previousItemCounts[tab] = count
        guard isShown, grew || force, searchLink == nil else { return }
        let atBottom = tableView.documentOffset.y + tableView.frame.height >= tableView.documentSize.height - 1
        switch tab {
        case .recommended: if atBottom { loadMoreForYou() }
        case .added:
            if atBottom { addedFeed?.loadOlder() }
            if isAtTop(tableView) { addedFeed?.loadNewer() }
        }
    }

    func reloadFeed() {
        guard isAttached else { return }
        let state = stateValue.with { $0 }
        let tab = state.tab
        guard !replacing || tab != .recommended else { return }
        switch tab {
        case .recommended:
            guard state.forYou?.state.didLoadSnapshot == true, let forYouFeed else { return }
            reloadSawRefreshing = state.forYou?.state.isRefreshing == true
            resetForYouOpeningForManualRefresh()
            setReloading(tab)
            forYouFeed.refresh()
        case .added:
            guard state.added != nil, let addedFeed else { return }
            if addedJumpInFlight { endAddedJump() }
            addedRepositionOffset = nil
            setReloading(tab)
            addedFeed.reload()
        }
        activeFeedTable.scrollToTop(animated: false)
        feedInteraction?.reloadStarted()
    }

    func setReloading(_ tab: NewsTab?) {
        if stateValue.with(\.reloading) != tab { updateState { $0.reloading = tab } }
    }

    func addedJumpCut() -> CGFloat {
        let tableView = addedList.feed
        let topInset = tableView.contentInsets.top
        let offset = tableView.documentOffset.y
        let first = tableView.visibleItems().first { tableView.rectOf(item: $0).maxY > offset + topInset + 1 }
        let cut = first.map { max(topInset, tableView.rectOf(item: $0).minY - offset) } ?? topInset
        return min(cut, tableView.frame.height)
    }

    @discardableResult func beginAddedJump() -> Bool {
        let state = stateValue.with { $0 }
        guard !addedJumpInFlight, state.reloading != .added, let feed = state.added, feed.state.hasNewer, !feed.state.isLoadingInitial, let addedFeed else { return false }
        addedJumpInFlight = true
        updatePill(animated: true)
        if isAttached, isShown, state.tab == .added, !feed.posts.isEmpty {
            addedList.slideForJump(cut: addedJumpCut()) { [weak self] in
                guard let self else { return }
                if self.addedJumpInFlight {
                    self.addedSlideAwaitingSkeleton = true
                    self.updateState { $0.addedJumping = true }
                } else {
                    self.addedList.endJumpSlide()
                }
            }
        } else {
            updateState { $0.addedJumping = true }
        }
        addedFeed.jumpToNewest { [weak self] success in
            guard let self, !success, self.addedJumpInFlight else { return }
            self.endAddedJump()
            if self.isAttached { self.addedList.feed.scrollToTop(animated: true) }
        }
        return true
    }

    func endAddedJump() {
        addedJumpInFlight = false
        if stateValue.with(\.addedJumping) { updateState { $0.addedJumping = false } }
        updatePill(animated: true)
    }

    func goToTopOfAdded() {
        guard !addedJumpInFlight, !beginAddedJump(), isAttached else { return }
        addedList.feed.scrollToTop(animated: true)
    }

    func scrollActiveListToTop() {
        guard isAttached else { return }
        if stateValue.with(\.tab) == .recommended { forYouList.feed.scrollToTop(animated: true) } else { goToTopOfAdded() }
    }

    func tab(of tableView: NewsFeedList) -> NewsTab {
        if let readerList, tableView === readerList { return readerPage == 1 ? .added : .recommended }
        return tableView === addedList.feed ? .added : .recommended
    }

    func pullHolds(_ tab: NewsTab) -> Bool {
        guard let pullToRefresh else { return false }
        if pullToRefresh.holds(tableView(tab)) { return true }
        if let readerList, readerPage == tab.index { return pullToRefresh.holds(readerList) }
        return false
    }

    func canPullToRefresh(_ tableView: NewsFeedList) -> Bool {
        guard isShown, !replacing, searchLink == nil, tableView === activeFeedTable || (tableView === readerList && readerPage == currentPage) else { return false }
        let state = stateValue.with { $0 }
        return tab(of: tableView) == .recommended ? state.forYou?.hasPosts == true : state.added?.posts.isEmpty == false
    }

    func resetForYouOpeningForManualRefresh() {
        offerFresh = false
        updatePill(animated: true)
    }

    func pullRefresh(_ tableView: NewsFeedList) {
        if tab(of: tableView) == .recommended { resetForYouOpeningForManualRefresh(); forYouFeed?.refresh() }
        else { addedFeed?.loadNewer(force: true) }
    }

    func pullRefreshing(_ tableView: NewsFeedList) -> Signal<Bool, NoError> {
        let tab = tab(of: tableView)
        return statePromise.get()
        |> map { tab == .recommended ? $0.forYou?.state.isRefreshing == true : ($0.added?.state.isLoadingNewer == true || $0.added?.state.isLoadingInitial == true) }
        |> distinctUntilChanged
    }

    func pullImpact(_ tableView: NewsFeedList) {
        defer {
            if self.tab(of: tableView) == .recommended {
                forYouFeed?.replaceWithLastRefresh(shownMessageIds: Set(shownForYouRows().compactMap { $0.feedPost?.messageId }))
            }
        }
        if let readerList, tableView === readerList { readerPullImpact?(tableView); return }
        let tab = self.tab(of: tableView)
        let transitions = pendingTransitions.removeValue(forKey: tab) ?? []
        var fresh: [AnyHashable] = []
        for (transition, stage) in transitions {
            fresh.append(contentsOf: transition.inserted.compactMap { $0.1 is NewsPostRowItem ? $0.1.stableId : nil })
            apply(transition.keepingScroll(), tab: tab, stage: stage)
        }
        newsLensIn(tableView, stableIds: fresh)
    }

    func apply(_ transition: NewsFeedUpdate, tab: NewsTab, stage: NewsModeStage?) {
        NewsFeedTrace.section("apply") { applyNow(transition, tab: tab, stage: stage) }
    }

    private func applyNow(_ transition: NewsFeedUpdate, tab: NewsTab, stage: NewsModeStage?) {
        let tableView = tableView(tab)
        if let pullToRefresh, pullToRefresh.holds(tableView) {
            pendingTransitions[tab, default: []].append((transition, stage))
            return
        }
        let previousShimmer = tableView.shimmer.flatMap { tableView.isVisible($0) ? (frame: tableView.rectOf(index: $0.index), fills: $0.fills) : nil }
        let hadContent = (tableView.count > 0 || tableView.isRestoring) && previousShimmer?.fills != true
        let mergeStarted = ProcessInfo.processInfo.systemUptime
        let revealed = stage.flatMap { s in
            tab == s.tab && s.phase == .visible && stateValue.with({ $0.modeStage == s }) && appliesVisibleModes(transition, stage: s) ? s.anchor : nil
        }
        if stage?.phase == .remaining, !transition.updated.isEmpty {
            tableView.quietRows(adding: Set(transition.updated.map(\.1.stableId)), removing: [])
        }
        list(tab).merge(transition, revealing: revealed)
        NewsFeedTrace.log("apply \(tab) stage \(stage.map { "\($0.phase) left \($0.remainingPosts.count)" } ?? "none") updated \(transition.updated.count) inserted \(transition.inserted.count) deleted \(transition.deleted.count) \(NewsFeedTrace.ms(from: mergeStarted, digits: 2)) ms")
        let shimmer = tableView.shimmer
        if let shimmer, shimmer.fills { tableView.noteHeightOfRow(shimmer.index) }
        if let previousShimmer, previousShimmer.frame != shimmer.map({ tableView.rectOf(index: $0.index) }) {
            list(tab).fadeOutSkeleton(frame: previousShimmer.frame)
        }
        if tableView.count > 0, !tabsWithContent.insert(tab).inserted, !hadContent, shimmer?.fills != true { newsCascadeIn(tableView) }
        if tab == .recommended {
            _ = forYouScrolledToTop.swap(isAtTop(tableView))
        } else if !transition.scroll.keepsPosition {
            addedRepositionOffset = tableView.documentOffset.y
            addedAwaitingReposition = false
        }
        if tab == .added, addedSlideAwaitingSkeleton, tableView.shimmer?.fills == true || !stateValue.with(\.addedJumping) {
            addedSlideAwaitingSkeleton = false
            addedList.endJumpSlide()
        }
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(tab, force: false)
        updatePill(animated: true)
        if tableView.count > 0, tab == stateValue.with(\.tab) { onContent?() }
        if let stage, tab == stage.tab, stateValue.with({ $0.modeStage == stage }) {
            switch stage.phase {
            case .visible:
                if appliesVisibleModes(transition, stage: stage) {
                    let morph = NewsMorphMotion.reducesMotion ? 0 : NewsMorphMotion.duration + 0.15
                    modeStageDisposable.set(newsAfter(morph) { [weak self] in
                        self?.updateState { if $0.modeStage == stage { $0.modeStage?.advance() } }
                    })
                }
            case .remaining:
                var finished = false
                updateState { state in
                    guard state.modeStage == stage else { return }
                    if stage.remainingPosts.isEmpty { state.modeStage = nil; finished = true } else { state.modeStage?.advance() }
                }
                if finished { clearQuietRows() }
            }
        }
    }

    func attach(atomicSize initialSize: Atomic<NSSize>, bottomInset: CGFloat, onContent: @escaping () -> Void) {
        isAttached = true
        self.onContent = onContent
        let report: (EnginePeer.Id, [TelegramMessageReadMetric]) -> Void = { [context] in _ = context.engine.messages.reportPeerReadMetrics(peerId: $0, metrics: $1).startStandalone() }
        forYouReadTracking = NewsReadTracking(window: windowActivity, surface: .feed, report: report)
        addedReadTracking = NewsReadTracking(window: windowActivity, surface: .feed, report: report)
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: Platform.current.application.notification(.didResignActive), object: nil, queue: .main) { [weak self] _ in self?.trackNewsReading() }]
        observers.append(center.addObserver(forName: Platform.current.application.notification(.didResignActive), object: nil, queue: nil) { [weak self] _ in self?.stopShowingForYou() })
        observers.append(center.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: nil) { [weak self] _ in
            guard let self, self.isShown else { return }
            self.addedFeed?.revalidate()
            self.refreshForYouOnOpen()
            self.trackAddedReading()
        })
        windowActivity.observe(focus: { [weak self] in self?.trackNewsReading() }, occlusion: { [weak self] in
            self?.updateTimeTimer()
            self?.trackAddedReading()
        })

        let pullToRefresh = NewsPullToRefresh()
        pullToRefresh?.canPull = { [weak self] in self?.canPullToRefresh($0) ?? false }
        pullToRefresh?.refresh = { [weak self] in self?.pullRefresh($0) }
        pullToRefresh?.refreshing = { [weak self] in self?.pullRefreshing($0) ?? .single(false) }
        pullToRefresh?.impact = { [weak self] in self?.pullImpact($0) }
        self.pullToRefresh = pullToRefresh
        for list in lists {
            list.topInset = NewsHomeChrome.headerHeight(standalone)
            list.feed.contentInsets.bottom = bottomInset
            pullToRefresh?.attach(list, baseInset: list.topInset)
            list.feed.addVisibleRangeListener { [weak self] in self?.updateHistoryPreload() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.onContent?() }
        preload()
        let arguments = makeArguments()

        forYouList.feed.addScroll { [weak self] in
            guard let self else { return }
            self.trackNewsReading(activity: true)
            _ = self.forYouScrolledToTop.swap(self.isAtTop(self.forYouList.feed))
            self.updatePill(animated: true)
            let offset = self.forYouList.feed.documentOffset.y
            if offset != self.forYouRevealScrollOffset {
                self.forYouRevealScrollOffset = offset
                self.closeRevealedRows()
            }
        }
        addedList.feed.addScroll { [weak self] in
            self?.trackAddedReading(activity: true)
            self?.updatePill(animated: true)
        }
        forYouList.feed.setEdgeHandler { [weak self] edge in
            if self?.searchLink == nil, edge == .bottom { self?.loadMoreForYou() }
        }
        addedList.feed.setEdgeHandler { [weak self] edge in
            guard let self, self.searchLink == nil else { return }
            if edge == .bottom { self.addedFeed?.loadOlder() } else { self.addedFeed?.loadNewer() }
        }
        actionsDisposable.add((context.globalPeerHandler.get() |> deliverOnMainQueue).startStrict(next: { [weak self] location in
            self?.updateState { if let selected = $0.selectedPostId, location?.peerId != selected.peerId { $0.selectedPostId = nil } }
        }))
        transitionInputs = (initialSize, arguments)
        startTransitions(restoring: false)
    }

    func stopTransitions() {
        transitionsDisposable.set(nil)
        pendingTransitions.removeAll()
    }

    private func makeTransition(tab: NewsTab, initialSize: Atomic<NSSize>, arguments: NewsArguments, restoring: Bool, releasesFar: Bool,
                                plan: @escaping (NewsState, [AppearanceWrapperEntry<NewsEntry>]?, Bool) -> (scroll: NewsScroll, preservesPrepends: Bool)) -> Signal<(NewsFeedUpdate, NewsModeStage?), NoError> {
        let previous = Atomic<[AppearanceWrapperEntry<NewsEntry>]?>(value: nil)
        let isRestoring = Atomic<Bool>(value: restoring)
        return combineLatest(queue: prepareQueue, statePromise.get(), appearanceSignal)
        |> map { [standalone] state, appearance in
            let entries = newsEntries(state, tab: tab, sidebar: standalone).map { AppearanceWrapperEntry(entry: $0, appearance: appearance) }
            let left = previous.swap(entries)
            let p = plan(state, left, isRestoring.swap(false))
            let update = prepareTransition(left: left ?? [], right: entries, initialSize: initialSize.with { $0 }, arguments: arguments, scroll: p.scroll, preservesPrepends: p.preservesPrepends, releasesFar: releasesFar)
            return (update, state.modeStage)
        }
        |> deliverOnMainQueue
    }

    func startTransitions(restoring: Bool) {
        guard let (initialSize, arguments) = transitionInputs else { return }
        let current = stateValue.with { $0 }
        let forYouPreviousSkeleton = Atomic<Bool>(value: restoring && current.reloading == .recommended)
        let addedPreviousReposition = Atomic<Int?>(value: restoring ? current.addedReposition : nil)
        let addedPreviousSkeleton = Atomic<Bool>(value: restoring && (current.addedJumping || current.reloading == .added))
        let forYouScrolledToTop = self.forYouScrolledToTop

        let forYou = makeTransition(tab: .recommended, initialSize: initialSize, arguments: arguments, restoring: restoring, releasesFar: true) { state, left, restores in
            let showsSkeleton = (state.reloading == .recommended) && !forYouPreviousSkeleton.swap(state.reloading == .recommended)
            let scroll: NewsScroll = restores ? .keep : (left?.isEmpty != false ? .initial : (showsSkeleton ? .top : .keep))
            return (scroll, !forYouScrolledToTop.with { $0 })
        }
        let added = makeTransition(tab: .added, initialSize: initialSize, arguments: arguments, restoring: restoring, releasesFar: false) { state, left, restores in
            let prevReposition = addedPreviousReposition.swap(state.addedReposition)
            let skeleton = state.addedJumping || state.reloading == .added
            let showsSkeleton = skeleton && !addedPreviousSkeleton.swap(skeleton)
            let scroll: NewsScroll = restores ? .keep : (left?.isEmpty != false || prevReposition != state.addedReposition ? newsAddedScroll(state) : (showsSkeleton ? .top : .keep))
            return (scroll, true)
        }
        let set = DisposableSet()
        set.add(forYou.startStrict(next: { [weak self] transition, stage in self?.apply(transition, tab: .recommended, stage: stage) }))
        set.add(added.startStrict(next: { [weak self] transition, stage in self?.apply(transition, tab: .added, stage: stage) }))
        transitionsDisposable.set(set)
    }

    func selectPage(_ index: Int) {
        let tab: NewsTab = index == 0 ? .recommended : .added
        guard tab != stateValue.with(\.tab) else { return }
        stopShowingForYou()
        closeRevealedRows()
        NewsFeedTrace.section("tab.state") { updateState { $0.tab = tab } }
        NewsFeedTrace.section("tab.feed") {
            if tab == .added {
                if addedRepositionPending { requestAddedReposition() }
                addedFeed?.revalidate()
            } else {
                refreshForYouOnOpen()
            }
        }
        NewsFeedTrace.section("tab.preload") { updateHistoryPreload() }
        NewsFeedTrace.section("tab.times") { updateVisibleTimes() }
        DispatchQueue.main.async { [weak self] in NewsFeedTrace.section("tab.reading") { self?.trackAddedReading() } }
        NewsFeedTrace.section("tab.edges") { checkEdges(tab, force: true) }
    }

    func didAppear() {
        _ = context.engine.feed.refreshSettings().startStandalone()
        updateTimeTimer()
        addedFeed?.revalidate()
        refreshForYouOnOpen()
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(force: true)
    }

    func willDisappear() {
        closeRevealedRows()
        stopShowingForYou()
        isShown = false
        trackNewsReading()
    }

    func didDisappear() {
        updateTimeTimer()
        preloader.clearHistory()
    }

    func readerSearch(_ query: String, update: @escaping (Value) -> Void, receive: @escaping ([NewsPost]) -> Void) -> () -> Void {
        update(.null)
        guard !query.isEmpty else { return {} }
        let search = newsSearchResults(context: context, query: query, limit: 50, delay: 0.3)
        let disposable = (search |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            switch result {
            case let .posts(term, posts):
                self?.setSearchVisible(true)
                receive(posts.map { var post = $0; post.searchQuery = term; return post })
                update(.list([.string(term), .int(posts.count)]))
            case let .failed(term):
                update(.list([.string(term), .null]))
            }
        })
        return { disposable.dispose() }
    }

    func setSearchVisible(_ visible: Bool) { updateState { $0.searchVisible = visible } }
    func markAllRead() { addedFeed?.markAllRead() }

    func searchDidClose() {
        refreshForYouOnOpen(returning: true)
        trackAddedReading()
        checkEdges(force: true)
    }
}

import Cocoa
import FoundationUtils
import AlertsUI
import ShortPeerRow
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InAppSettings

final class NewsFeedModel {
    struct SearchLink {
        let presentation: ([Value]) -> Void
        let tracking: (Bool, Bool) -> Void
        let closeReveal: () -> Void
    }

    let context: any AccountContextProtocol
    let feedService: any NewsFeedService
    let surface = NewsLoomSurface()
    let forYouList: NewsListLoomLibrary.Page
    let addedList: NewsListLoomLibrary.Page
    let avatars: LoomPeerAvatars
    let images: NewsRowImages
    let statePromise: ValuePromise<NewsState>
    let stateValue: Atomic<NewsState>
    let preloader: NewsContentPreloader
    let forYouScrolledToTop = Atomic<Bool>(value: true)
    let forYouTransitionDisposable = MetaDisposable()
    let addedTransitionDisposable = MetaDisposable()
    let forYouDisposable = MetaDisposable()
    let addedDisposable = MetaDisposable()
    let interestsDisposable = MetaDisposable()
    let settingsDisposable = MetaDisposable()
    let translationDisposable = MetaDisposable()
    var feedSettings: EngineFeedSettings?
    var startTabResolved = false
    var requestedTranslations: [MessageId: String] = [:]
    let translationQueue = Queue(name: "org.telegram.news.translation", qos: .utility)
    var onStartTab: ((Int) -> Void)?
    let saveInterestsDisposable = MetaDisposable()
    let modeStageDisposable = MetaDisposable()
    let actionsDisposable = DisposableSet()
    let feedbackDisposable = DisposableSet()
    var voteQueue = NewsPostVoteQueue()
    var dislikedMessageIds: [String: MessageId] = [:]
    var forYouRevealScrollOffset: CGFloat = 0
    var forYouOpening = NewsForYouOpening()
    var forYouOpenRefresh: (knownPosts: Set<AnyHashable>, sawRefreshing: Bool)?
    var forYouUnseenPosts = NewsForYouUnseenPosts()
    var readerForYouUnseenPosts = NewsForYouUnseenPosts()
    var forYouPendingUnseen: [Int: Set<AnyHashable>] = [:]
    var forYouRetryLoadMore = false
    var tabsWithContent: Set<NewsTab> = []
    var addedJumpInFlight = false
    var addedSlideAwaitingSkeleton = false
    var reloadGeneration = 0
    var reloadSawRefreshing = false
    var forYouFeed: (any NewsForYouFeedSource)?
    var addedFeed: (any NewsAddedFeedSource)?
    var appliedAddedGeneration: Int = -1
    var addedRepositionOffset: CGFloat?
    var addedRepositionPending: Bool = true
    var addedAwaitingReposition: Bool = false
    var previousItemCounts: [NewsTab: Int] = [:]
    var interestsTimer: SwiftSignalKit.Timer?
    var timeTimer: SwiftSignalKit.Timer?
    var activeObserver: NSObjectProtocol?
    var occlusionObserver: NSObjectProtocol?
    var forYouReadTracking: NewsReadTracking?
    var addedReadTracking: NewsReadTracking?
    var readObservers: [NSObjectProtocol] = []
    var arguments: NewsArguments?
    var pullToRefresh: NewsPullToRefresh?
    var pendingTransitions: [NewsTab: [(NewsFeedUpdate, NewsModeStage?)]] = [:]
    var transitionInputs: (initialSize: Atomic<NSSize>, arguments: NewsArguments)?
    private(set) var transitionsStopped = false
    private(set) var feedsSuspended = false
    var nextModeStageId = 0
    var isAttached = false
    var isShown = false
    var searchLink: SearchLink?
    weak var readerPane: NewsListLoomLibrary.Page?
    weak var readerBackPane: NewsListLoomLibrary.Page?
    var readerPage: Int?
    var readerPullImpact: ((NewsFeedList) -> Void)?
    var onContent: (() -> Void)?
    lazy var feedAccess = NewsFeedAccessCoordinator(effects: NewsFeedAccessEffects(startFeeds: { [weak self] in
        self?.startFeeds()
    }, retryForYou: { [weak self] in
        self?.forYouFeed?.loadMore()
    }, retryAdded: { [weak self] in
        self?.addedFeed?.reload()
    }))

    init(context: any AccountContextProtocol, service: any NewsFeedService) {
        self.context = context
        self.feedService = service
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: NewsFeedRows.avatarFont)
        avatars.loadsPlaceholdersSynchronously = true
        let images = NewsRowImages(fallback: avatars)
        self.avatars = avatars
        self.images = images
        self.forYouList = NewsListLoomLibrary.Page(tab: 0, surface: surface)
        self.addedList = NewsListLoomLibrary.Page(tab: 1, surface: surface)
        for page in [forYouList, addedList] {
            page.feed.rows.share(avatars: avatars, images: images)
            page.feed.rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        }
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
    }

    deinit {
        for observer in readObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        forYouReadTracking?.finish()
        addedReadTracking?.finish()
        forYouTransitionDisposable.dispose()
        addedTransitionDisposable.dispose()
        forYouDisposable.dispose()
        addedDisposable.dispose()
        interestsDisposable.dispose()
        settingsDisposable.dispose()
        translationDisposable.dispose()
        saveInterestsDisposable.dispose()
        modeStageDisposable.dispose()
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

    var currentPage: Int {
        return stateValue.with { $0.tab == .added ? 1 : 0 }
    }

    func isActiveSurface(_ scope: Int) -> Bool {
        let state = stateValue.with { $0 }
        if state.searchVisible {
            return scope == 2
        }
        return scope == (state.tab == .added ? 1 : 0)
    }

    var displayModeState: Signal<Value, NoError> {
        return statePromise.get()
        |> map { NewsHomeLoomLibrary.record(mode: $0.sidebarMode, hasReader: $0.hasReader, readerMode: $0.readerMode) }
        |> distinctUntilChanged
    }

    func updateState(_ f: (NewsState) -> NewsState) {
        let state = stateValue.modify(f)
        NewsFeedTrace.section("state.promise") { statePromise.set(state) }
        NewsFeedTrace.section("state.search") { searchLink?.presentation(NewsSearchLoomLibrary.presentationArguments(state: state)) }
    }

    func setHasReader(_ hasReader: Bool) {
        guard stateValue.with({ $0.hasReader }) != hasReader else { return }
        modeStageDisposable.set(nil)
        forYouList.feed.clearQuietRows()
        addedList.feed.clearQuietRows()
        updateState { current in
            var state = current
            state.hasReader = hasReader
            state.modeStage = nil
            state.selectedPostId = nil
            return state
        }
    }

    func setReaderMode(_ mode: NewsDisplayMode) {
        guard stateValue.with({ $0.readerMode }) != mode else { return }
        updateState { current in
            var state = current
            state.readerMode = mode
            return state
        }
    }

    func setBottomInset(_ inset: CGFloat) {
        forYouList.feed.contentInsets.bottom = inset
        addedList.feed.contentInsets.bottom = inset
    }

    func changeDisplayMode(_ mode: NewsDisplayMode) {
        guard !stateValue.with({ $0.hasReader }) else { return }
        let current = stateValue.with { $0 }
        guard current.displayMode != mode || !current.rowModes.isEmpty else { return }
        mode.save()
        let table = tableView(current.tab)
        let anchor = modeSwitchAnchor(table)
        let reach = mode == .compact ? table.frame.height * 3 : table.frame.height
        let viewport = CGRect(x: 0, y: table.liveDocumentOffset.y, width: table.frame.width, height: reach)
        let visiblePosts = table.allItems.compactMap { item -> NewsPostRowItem? in
            guard let post = item as? NewsPostRowItem, table.rectOf(item: item).intersects(viewport) else { return nil }
            return post
        }
        let visible = Set(visiblePosts.map { $0.post.identity })
        let visibleChanges = Set(visiblePosts.filter { $0.post.displayMode != mode }.map { $0.post.identity })
        let canStage = !current.searchVisible && !visibleChanges.isEmpty && pullToRefresh?.holds(table) != true
        var displayedModes: [Int: [String: NewsDisplayMode]] = [:]
        var remainingPosts: [NewsScopedPost] = []
        if canStage {
            let activeScope = current.tab == .recommended ? 0 : 1
            let lists = current.tab == .recommended ? [(0, forYouList.feed), (1, addedList.feed)] : [(1, addedList.feed), (0, forYouList.feed)]
            for (scope, list) in lists {
                var waiting: [(post: NewsScopedPost, distance: CGFloat, order: Int)] = []
                for item in list.allItems {
                    if let post = item as? NewsPostRowItem {
                        displayedModes[scope, default: [:]][post.post.identity] = post.post.displayMode
                        if scope != activeScope || !visible.contains(post.post.identity) {
                            let rect = scope == activeScope ? list.rectOf(item: post) : viewport
                            let distance = max(0, viewport.minY - rect.maxY, rect.minY - viewport.maxY)
                            waiting.append((NewsScopedPost(scope: scope, identity: post.post.identity), distance, waiting.count))
                        }
                    }
                }
                waiting.sort { $0.distance != $1.distance ? $0.distance < $1.distance : $0.order < $1.order }
                remainingPosts.append(contentsOf: waiting.map(\.post))
            }
            nextModeStageId += 1
        }
        if canStage {
            let top = table.liveDocumentOffset.y + table.contentInsets.top
            let covered = Set(visiblePosts.filter { table.rectOf(item: $0).maxY <= top + 0.5 }.map(\.stableId))
            table.quietRows(adding: covered, removing: Set(visiblePosts.map(\.stableId)))
        } else {
            forYouList.feed.clearQuietRows()
            addedList.feed.clearQuietRows()
        }
        let scope = current.tab == .recommended ? 0 : 1
        let stage = canStage ? NewsModeStage(id: nextModeStageId, tab: current.tab, visiblePostIds: visibleChanges, anchor: anchor, previousMode: current.displayMode, previousOverrides: current.rowModes, displayedModes: displayedModes, readyPostIds: [scope: visible], remainingPosts: remainingPosts) : nil
        updateState { value in
            var state = value
            state.displayMode = mode
            state.rowModes.removeAll()
            state.modeStage = stage
            return state
        }
    }

    private func appliesVisibleModes(_ transition: NewsFeedUpdate, stage: NewsModeStage) -> Bool {
        let targetMode = stateValue.with { $0.displayMode }
        return transition.updated.contains { _, item in
            guard let post = item as? NewsPostRowItem else { return false }
            return stage.visiblePostIds.contains(post.post.identity) && post.post.displayMode == targetMode
        }
    }

    private func modeSwitchAnchor(_ table: NewsFeedList) -> AnyHashable? {
        let top = table.liveDocumentOffset.y + table.contentInsets.top
        var covered: AnyHashable?
        for item in table.allItems {
            let rect = table.rectOf(item: item)
            guard rect.maxY > top + 0.5 else { continue }
            if covered == nil, rect.maxY - top < min(48, rect.height / 3) {
                covered = item.stableId
                continue
            }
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
        feedAccess.preload(fallback: { isNewsFeedEnabled(context: context) })
    }

    func startFeeds() {
        let forYou = self.feedService.makeForYouFeed()
        let added = self.feedService.makeAddedFeed()
        self.forYouFeed = forYou
        self.addedFeed = added
        subscribeFeeds()

        startSettings()

        interestsDisposable.set((self.feedService.interestCategories() |> deliverOnMainQueue).startStrict(next: { [weak self] interests in
            self?.updateState { current in
                var current = current
                current.interests = interests
                return current
            }
        }))

        let preloadPosts = statePromise.get()
        |> deliverOn(translationQueue)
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
            NewsFeedTrace.section("state.preload") { self?.preloader.update(posts: posts) }
        }))
    }

    private func subscribeFeeds() {
        guard let forYou = forYouFeed, let added = addedFeed else { return }
        feedsSuspended = false
        forYouDisposable.set((newsForYouFeed(service: self.feedService, feed: forYou) |> deliverOnMainQueue).startStrict(next: { [weak self] feed in
            self?.applyForYouFeed(feed)
        }))

        addedDisposable.set((newsAddedFeed(service: self.feedService, feed: added) |> deliverOnMainQueue).startStrict(next: { [weak self] feed in
            self?.applyAddedFeed(feed)
        }))
    }

    func suspendFeeds() {
        guard forYouFeed != nil, !feedsSuspended else { return }
        feedsSuspended = true
        forYouDisposable.set(nil)
        addedDisposable.set(nil)
    }

    func resumeFeeds() {
        guard feedsSuspended else { return }
        subscribeFeeds()
    }

    func refreshForYouOnOpen() {
        let state = stateValue.with { $0 }
        guard isShown, searchLink == nil, state.tab == .recommended, state.reloading != .recommended,
              let feed = state.forYou, feed.state.didLoadSnapshot, let source = forYouFeed,
              forYouOpenRefresh == nil, !pullHolds(.recommended) else { return }
        guard forYouOpening.shouldRefresh(hasPosts: feed.hasPosts, isRefreshing: feed.state.isRefreshing, now: Date().timeIntervalSince1970) else { return }
        forYouOpenRefresh = (Set(forYouPostIds(feed)), false)
        source.refresh()
    }

    func forYouPostIds(_ feed: NewsForYouFeed) -> [AnyHashable] {
        feed.items.compactMap { item -> AnyHashable? in
            if case let .post(post) = item { return post.identity }
            return nil
        }
    }

    func loadMoreForYou() {
        if forYouOpenRefresh != nil {
            forYouRetryLoadMore = true
        } else {
            forYouFeed?.loadMore()
        }
    }

    func applyForYouFeed(_ feed: NewsForYouFeed) {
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

        let loadsAfterRefresh = newsForYouLoadsAfterRefresh(wasRefreshing: stateValue.with { $0.forYou?.state.isRefreshing == true }, isRefreshing: feed.state.isRefreshing, isLoadingMore: feed.state.isLoadingMore, hasPosts: feed.hasPosts, hasError: feed.state.hasError, isExhausted: feed.state.isExhausted)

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
        if loadsAfterRefresh {
            DispatchQueue.main.async { [weak self] in self?.forYouFeed?.loadMore() }
        }
        if forYouRetryLoadMore, forYouOpenRefresh == nil, !feed.state.isRefreshing {
            forYouRetryLoadMore = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isShown, self.searchLink == nil,
                      self.stateValue.with({ $0.tab }) == .recommended else { return }
                self.checkEdges(.recommended, force: true)
            }
        }
    }

    var addedUserScrolled: Bool {
        guard isAttached, let offset = addedRepositionOffset else {
            return false
        }
        return abs(addedList.feed.documentOffset.y - offset) > 1
    }

    func tableView(_ tab: NewsTab) -> NewsFeedList {
        switch tab {
        case .recommended:
            return forYouList.feed
        case .added:
            return addedList.feed
        }
    }

    var activeFeedTable: NewsFeedList {
        return tableView(stateValue.with { $0.tab })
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

    func requestAddedReposition() {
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

    func checkEdges(force: Bool) {
        checkEdges(.recommended, force: force)
        checkEdges(.added, force: force)
    }

    func checkEdges(_ tab: NewsTab, force: Bool) {
        guard isAttached else {
            return
        }
        let tableView = self.tableView(tab)
        guard !tableView.isRestoring, !tableView.isUnloaded else {
            return
        }
        let count = tableView.count
        let grew = count > (previousItemCounts[tab] ?? 0)
        previousItemCounts[tab] = count
        guard isShown, grew || force, searchLink == nil else {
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

    func fadeOutShimmer(frame: NSRect, in tableView: NewsFeedList) {
        (tableView === addedList.feed ? addedList : forYouList).fadeOutSkeleton(frame: frame)
    }

    func reloadFeed() {
        guard isAttached else {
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
        activeFeedTable.scrollToTop(animated: false)
        reloadGeneration += 1
        let generation = reloadGeneration
        afterFeedbackDelay(newsReloadTimeout, { [weak self] in
            guard let self = self, self.reloadGeneration == generation else {
                return
            }
            self.setReloading(nil)
        })
    }

    func setReloading(_ tab: NewsTab?) {
        guard stateValue.with({ $0.reloading }) != tab else {
            return
        }
        updateState { current in
            var current = current
            current.reloading = tab
            return current
        }
    }

    func addedJumpCut() -> CGFloat {
        let tableView = addedList.feed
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

    @discardableResult func beginAddedJump() -> Bool {
        let state = stateValue.with { $0 }
        guard !addedJumpInFlight, state.reloading != .added, let feed = state.added, feed.state.hasNewer, !feed.state.isLoadingInitial, let addedFeed = addedFeed else {
            return false
        }
        addedJumpInFlight = true
        updatePill(animated: true)
        if isAttached, isShown, state.tab == .added, !feed.posts.isEmpty {
            addedList.slideForJump(cut: addedJumpCut(), completion: { [weak self] in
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
                    self.addedList.endJumpSlide()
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
            if self.isAttached {
                self.addedList.feed.scrollToTop(animated: true)
            }
        })
        return true
    }

    func endAddedJump() {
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

    func goToTopOfAdded() {
        guard !addedJumpInFlight, !beginAddedJump(), isAttached else {
            return
        }
        addedList.feed.scrollToTop(animated: true)
    }

    func scrollActiveListToTop() {
        guard isAttached else {
            return
        }
        switch stateValue.with({ $0.tab }) {
        case .recommended:
            forYouList.feed.scrollToTop(animated: true)
        case .added:
            goToTopOfAdded()
        }
    }

    var readerList: NewsFeedList? {
        return readerPane?.feed
    }

    func isAtTop(_ tableView: NewsFeedList) -> Bool {
        return tableView.documentOffset.y <= -tableView.contentInsets.top
    }

    func tab(of tableView: NewsFeedList) -> NewsTab {
        if let readerList, tableView === readerList {
            return readerPage == 1 ? .added : .recommended
        }
        return tableView === addedList.feed ? .added : .recommended
    }

    func pullHolds(_ tab: NewsTab) -> Bool {
        guard let pullToRefresh else {
            return false
        }
        if pullToRefresh.holds(tableView(tab)) {
            return true
        }
        if let readerList, readerPage == (tab == .added ? 1 : 0) {
            return pullToRefresh.holds(readerList)
        }
        return false
    }

    func canPullToRefresh(_ tableView: NewsFeedList) -> Bool {
        let showsCurrentFeed = tableView === activeFeedTable || (tableView === readerList && readerPage == currentPage)
        guard isShown, searchLink == nil, showsCurrentFeed else {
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

    func resetForYouOpeningForManualRefresh() {
        forYouOpening.noteRefresh(now: Date().timeIntervalSince1970)
        forYouOpenRefresh = nil
        forYouUnseenPosts.clear()
        readerForYouUnseenPosts.clear()
        forYouPendingUnseen.removeAll()
    }

    func pullRefresh(_ tableView: NewsFeedList) {
        switch tab(of: tableView) {
        case .recommended:
            resetForYouOpeningForManualRefresh()
            forYouFeed?.refresh()
        case .added:
            addedFeed?.loadNewer(force: true)
        }
    }

    func pullRefreshing(_ tableView: NewsFeedList) -> Signal<Bool, NoError> {
        let tab = self.tab(of: tableView)
        return statePromise.get()
        |> map { state -> Bool in
            switch tab {
            case .recommended:
                return state.forYou?.state.isRefreshing == true
            case .added:
                return state.added?.state.isLoadingNewer == true || state.added?.state.isLoadingInitial == true
            }
        }
        |> distinctUntilChanged
    }

    func pullImpact(_ tableView: NewsFeedList) {
        if let readerList, tableView === readerList {
            readerPullImpact?(tableView)
            return
        }
        let tab = self.tab(of: tableView)
        let transitions = pendingTransitions.removeValue(forKey: tab) ?? []
        var fresh: [AnyHashable] = []
        for (transition, stage) in transitions {
            for (_, item) in transition.inserted where item is NewsPostRowItem {
                fresh.append(item.stableId)
            }
            apply(NewsFeedUpdate(deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated, scroll: .keep), tab: tab, stage: stage)
        }
        newsLensIn(tableView, stableIds: fresh)
    }

    func apply(_ transition: NewsFeedUpdate, tab: NewsTab, stage: NewsModeStage?, openBatch: Int? = nil) {
        NewsFeedTrace.section("apply") { applyNow(transition, tab: tab, stage: stage, openBatch: openBatch) }
    }

    private func applyNow(_ transition: NewsFeedUpdate, tab: NewsTab, stage: NewsModeStage?, openBatch: Int?) {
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
        if let item = tableView.item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem, tableView.isVisible(item) {
            previousShimmerFrame = tableView.rectOf(index: item.index)
            previousShimmerFills = item.fills
        }
        let hadContent = (tableView.count > 0 || tableView.isRestoring) && !previousShimmerFills
        let mergeStarted = CACurrentMediaTime()
        let revealed = stage.flatMap { stage in
            tab == stage.tab && stage.phase == .visible && stateValue.with({ $0.modeStage == stage }) && appliesVisibleModes(transition, stage: stage) ? stage.anchor : nil
        }
        if stage?.phase == .remaining, !transition.updated.isEmpty {
            tableView.quietRows(adding: Set(transition.updated.map { $0.1.stableId }), removing: [])
        }
        (tab == .recommended ? forYouList : addedList).merge(transition, revealing: revealed)
        NewsFeedTrace.log("apply \(tab) stage \(stage.map { "\($0.phase) left \($0.remainingPosts.count)" } ?? "none") updated \(transition.updated.count) inserted \(transition.inserted.count) deleted \(transition.deleted.count) \(String(format: "%.2f", (CACurrentMediaTime() - mergeStarted) * 1000)) ms")
        if let openBatch, let ids = forYouPendingUnseen.removeValue(forKey: openBatch) {
            forYouUnseenPosts.add(ids)
            readerForYouUnseenPosts.add(ids)
        }
        var shimmerFrame: NSRect?
        var shimmerFills = false
        if let item = tableView.item(stableId: NewsEntry.loadingStableId) as? NewsShimmerRowItem {
            if item.fills {
                tableView.noteHeightOfRow(item.index, false)
            }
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
            switch transition.scroll {
            case .bottom, .top:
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
                addedList.endJumpSlide()
            }
        }
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(tab, force: false)
        updatePill(animated: true)
        if tableView.count > 0, tab == stateValue.with({ $0.tab }) {
            onContent?()
        }
        if let stage, tab == stage.tab, stateValue.with({ $0.modeStage == stage }) {
            switch stage.phase {
            case .visible:
                if appliesVisibleModes(transition, stage: stage) {
                    let morph = NewsMorphMotion.reducesMotion ? 0 : NewsMorphMotion.duration + 0.15
                    modeStageDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(morph, queue: .mainQueue())).startStrict(next: { [weak self] _ in
                        self?.updateState { value in
                            var state = value
                            if state.modeStage == stage { state.modeStage?.advance() }
                            return state
                        }
                    }))
                }
            case .remaining:
                var finished = false
                updateState { value in
                    var state = value
                    if state.modeStage == stage {
                        if stage.remainingPosts.isEmpty {
                            state.modeStage = nil
                            finished = true
                        } else {
                            state.modeStage?.advance()
                        }
                    }
                    return state
                }
                if finished {
                    forYouList.feed.clearQuietRows()
                    addedList.feed.clearQuietRows()
                }
            }
        }
    }

    func attach(atomicSize initialSize: Atomic<NSSize>, bottomInset: CGFloat, onContent: @escaping () -> Void) {
        isAttached = true
        self.onContent = onContent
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

        for list in [forYouList, addedList] {
            list.topInset = NewsHomeLoomLibrary.headerHeight
            list.feed.contentInsets.bottom = bottomInset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.onContent?() }
        let pullToRefresh = NewsPullToRefresh()
        pullToRefresh.canPull = { [weak self] tableView in
            return self?.canPullToRefresh(tableView) ?? false
        }
        pullToRefresh.refresh = { [weak self] tableView in
            self?.pullRefresh(tableView)
        }
        pullToRefresh.refreshing = { [weak self] tableView in
            return self?.pullRefreshing(tableView) ?? .single(false)
        }
        pullToRefresh.impact = { [weak self] tableView in
            self?.pullImpact(tableView)
        }
        for list in [forYouList, addedList] {
            pullToRefresh.attach(list, baseInset: NewsHomeLoomLibrary.headerHeight)
        }
        self.pullToRefresh = pullToRefresh
        preload()
        let arguments = makeArguments()

        for list in [forYouList, addedList] {
            list.feed.addVisibleRangeListener { [weak self] in
                self?.updateHistoryPreload()
            }
        }

        forYouList.feed.addScroll { [weak self] in
            guard let self = self else {
                return
            }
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
            guard let self = self, self.searchLink == nil else {
                return
            }
            if edge == .bottom {
                self.loadMoreForYou()
            }
        }

        addedList.feed.setEdgeHandler { [weak self] edge in
            guard let self = self, self.searchLink == nil else {
                return
            }
            switch edge {
            case .bottom:
                self.addedFeed?.loadOlder()
            case .top:
                self.addedFeed?.loadNewer()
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

        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: context.window, queue: nil, using: { [weak self] _ in
            self?.updateTimeTimer()
            self?.trackAddedReading()
        })

        transitionInputs = (initialSize, arguments)
        startTransitions(restoring: false)
    }

    func stopTransitions() {
        forYouTransitionDisposable.set(nil)
        addedTransitionDisposable.set(nil)
        pendingTransitions.removeAll()
        transitionsStopped = true
    }

    func startTransitions(restoring: Bool) {
        guard let (initialSize, arguments) = transitionInputs else { return }
        transitionsStopped = false
        let current = stateValue.with { $0 }
        let forYouPrevious = Atomic<[AppearanceWrapperEntry<NewsEntry>]?>(value: nil)
        let addedPrevious = Atomic<[AppearanceWrapperEntry<NewsEntry>]?>(value: nil)
        let addedPreviousReposition = Atomic<Int?>(value: restoring ? current.addedReposition : nil)
        let forYouPreviousSkeleton = Atomic<Bool>(value: restoring && current.reloading == .recommended)
        let forYouPreviousOpenBatch = Atomic<Int>(value: restoring ? current.forYouOpenBatch : 0)
        let addedPreviousSkeleton = Atomic<Bool>(value: restoring && (current.addedJumping || current.reloading == .added))
        let forYouRestoring = Atomic<Bool>(value: restoring)
        let addedRestoring = Atomic<Bool>(value: restoring)
        let forYouScrolledToTop = self.forYouScrolledToTop

        let forYouTransition: Signal<(NewsFeedUpdate, NewsModeStage?, Int?), NoError> = combineLatest(queue: prepareQueue, statePromise.get(), appearanceSignal)
        |> map { state, appearance -> (NewsFeedUpdate, NewsModeStage?, Int?) in
            let entries = newsEntries(state, tab: .recommended).map {
                AppearanceWrapperEntry(entry: $0, appearance: appearance)
            }
            let previous = forYouPrevious.swap(entries)
            let skeleton = state.reloading == .recommended
            let showsSkeleton = skeleton && !forYouPreviousSkeleton.swap(skeleton)
            let restores = forYouRestoring.swap(false)
            let scroll: NewsScroll = restores ? .keep : (previous?.isEmpty != false ? .initial : (showsSkeleton ? .top : .keep))
            let openBatchChanged = forYouPreviousOpenBatch.swap(state.forYouOpenBatch) != state.forYouOpenBatch
            return (prepareTransition(left: previous ?? [], right: entries, initialSize: initialSize.with { $0 }, arguments: arguments, scroll: scroll, preservesPrepends: openBatchChanged || !forYouScrolledToTop.with { $0 }), state.modeStage, openBatchChanged ? state.forYouOpenBatch : nil)
        }
        |> deliverOnMainQueue

        let addedTransition: Signal<(NewsFeedUpdate, NewsModeStage?), NoError> = combineLatest(queue: prepareQueue, statePromise.get(), appearanceSignal)
        |> map { state, appearance -> (NewsFeedUpdate, NewsModeStage?) in
            let entries = newsEntries(state, tab: .added).map {
                AppearanceWrapperEntry(entry: $0, appearance: appearance)
            }
            let previous = addedPrevious.swap(entries)
            let previousReposition = addedPreviousReposition.swap(state.addedReposition)
            let skeleton = state.addedJumping || state.reloading == .added
            let showsSkeleton = skeleton && !addedPreviousSkeleton.swap(skeleton)
            let scroll: NewsScroll
            if addedRestoring.swap(false) {
                scroll = .keep
            } else if previous?.isEmpty != false {
                scroll = newsAddedScroll(state)
            } else if previousReposition != state.addedReposition {
                scroll = newsAddedScroll(state)
            } else if showsSkeleton {
                scroll = .top
            } else {
                scroll = .keep
            }
            return (prepareTransition(left: previous ?? [], right: entries, initialSize: initialSize.with { $0 }, arguments: arguments, scroll: scroll, preservesPrepends: true, releasesFar: false), state.modeStage)
        }
        |> deliverOnMainQueue

        forYouTransitionDisposable.set(forYouTransition.startStrict(next: { [weak self] transition, stage, openBatch in
            self?.apply(transition, tab: .recommended, stage: stage, openBatch: openBatch)
        }))

        addedTransitionDisposable.set(addedTransition.startStrict(next: { [weak self] transition, stage in
            self?.apply(transition, tab: .added, stage: stage)
        }))
    }

    func selectPage(_ index: Int, pageChanged: (_ previous: Int, _ next: Int) -> Void) {
        let tab: NewsTab = index == 0 ? .recommended : .added
        guard tab != stateValue.with({ $0.tab }) else {
            return
        }
        closeRevealedRows()
        let previousPage = currentPage
        NewsFeedTrace.section("tab.state") {
            updateState { current in
                var current = current
                current.tab = tab
                return current
            }
        }
        if isShown {
            pageChanged(previousPage, index)
        }
        NewsFeedTrace.section("tab.feed") {
            if tab == .added {
                if addedRepositionPending {
                    requestAddedReposition()
                }
                addedFeed?.revalidate()
            } else {
                refreshForYouOnOpen()
            }
        }
        NewsFeedTrace.section("tab.preload") { updateHistoryPreload() }
        NewsFeedTrace.section("tab.times") { updateVisibleTimes() }
        DispatchQueue.main.async { [weak self] in
            NewsFeedTrace.section("tab.reading") { self?.trackAddedReading() }
        }
        NewsFeedTrace.section("tab.edges") { checkEdges(tab, force: true) }
    }

    func didAppear() {
        feedService.refreshFeedSettings()
        updateTimeTimer()
        addedFeed?.revalidate()
        refreshForYouOnOpen()
        updateHistoryPreload()
        trackAddedReading()
        checkEdges(force: true)
    }

    func willDisappear() {
        closeRevealedRows()
        isShown = false
        trackNewsReading()
    }

    func didDisappear() {
        updateTimeTimer()
        preloader.clearHistory()
    }

    func setSearchVisible(_ visible: Bool) {
        updateState { value in var state = value; state.searchVisible = visible; return state }
    }

    func searchDidClose() {
        refreshForYouOnOpen()
        trackAddedReading()
        checkEdges(force: true)
    }

    func markAllRead() {
        addedFeed?.markAllRead()
    }
}

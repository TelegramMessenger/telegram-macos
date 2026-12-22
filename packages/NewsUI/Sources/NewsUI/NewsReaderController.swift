import Cocoa; import PlatformServices
import PlatformMac
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme

final class NewsReaderController {
    private static let maximumWidth: CGFloat = 600
    private static let contentInset: CGFloat = 2
    private static let cacheLimitPerPage = 400
    private static let jumpGuard: CFTimeInterval = 0.05
    private static let landingHoldDuration: Double = 1.5
    private static let bandMargin: CGFloat = 60
    private static let landingInset: CGFloat = 12
    private static let latestDuration: Double = 0.4
    private static let presentationLead: Double = 0.5
    private static let shadowBudget: CFTimeInterval = 0.006
    private static let shadowPause: Double = 0.03
    private static let shadowBackoff: Double = 1
    private static let shadowSettle: Double = 0.25
    private static let restoreLandingWait: Double = 0.04
    private static let readingFlushOrder: CFIndex = 900_000
    private static let focusWindow: CFTimeInterval = 2
    private static let switchReturnReach: CGFloat = 0.25
    private static let followsGlidePath = ProcessInfo.processInfo.environment["NEWS_READING_GLIDE"] != "0"

    private struct Selection: Equatable {
        let sequence: Int
        let identity: String
        let searchPosts: [NewsPost]?
    }

    private struct Prepared {
        let prepared: NewsReaderPrepared
        let page: Int
        let warm: Bool
        let selection: Selection?
        let mode: NewsDisplayMode
        var reason = ""
    }

    private struct Warm { let page: Int; let anchor: String? }
    private struct Landing { let target: NewsRow; let top: CGFloat }
    private struct JumpMotion { let target: NewsRow; let from: CGFloat; let to: CGFloat; let start: CFTimeInterval; let duration: Double }
    private final class Front { var page = 0 }
    private struct WarmBasis { let mode: NewsDisplayMode; let appearance: Appearance; let pending: Int }
    private struct SwitchReturn { let page: Int; let mode: NewsDisplayMode; let anchor: NewsFeedModeAnchor?; let top: CGFloat?; let jump: Int }

    private let surface = NewsLoomSurface(maximumWidth: maximumWidth + 40 - contentInset * 2, contentInset: contentInset)
    private let pages: [NewsFeedPage]
    private let front: Front
    private let feeds: NewsHomeFeeds
    private let updates = MetaDisposable()
    private let preparedInbox = Atomic<[[Prepared]]>(value: [])
    private let firstPrepared = DispatchSemaphore(value: 0)
    private let firstPreparedSignalled = Atomic<Bool>(value: false)
    private let selection = ValuePromise<Selection?>(nil, ignoreRepeated: true)
    private var readingValue: Value = .null
    private var pendingReading: Value?
    private var swallowsMomentum = false
    private var momentumActive = false
    private var readingFlush: CFRunLoopObserver?
    private var publishedOffset: CGFloat?
    var reading: NewsReadingChannel?
    private let prepareRequests = ValuePromise<Int>(0, ignoreRepeated: true)
    private var prepareRequestCount = 0
    private let generation: Atomic<Int>
    private let visibleIdentities = Atomic<Set<String>>(value: [])
    private let firstVisible = Atomic<String?>(value: nil)
    private let readingIdentity = Atomic<String?>(value: nil)
    private var shadowDue: CFTimeInterval = .infinity
    private var shadowRunning = false
    private(set) var lastShadow: NewsReaderShadow?
    private var modeTapAt: CFTimeInterval?
    private let modeTapTime = Atomic<CFTimeInterval>(value: 0)
    private var switchReturn: SwitchReturn?
    private let warm = Atomic<Warm?>(value: nil)
    private let pageAnchors = Atomic<[Int: String]>(value: [:])
    private let readingTicker = NewsDisplayLink()
    private var visualSample: (offset: CGFloat, time: CFTimeInterval)?
    private let preparers: [NewsReaderPreparer]
    private var jumpUntil: CFTimeInterval = 0
    private var pendingJump: String?
    private var landing: Landing?
    private var jumpSerial = 0
    private var jumpMotion: JumpMotion?
    private var jumpGestureBegan = false
    private let jumpTicker = NewsDisplayLink()
    private var pageHolds: [Int: (anchor: CGFloat, shift: CGFloat)] = [:]
    private var readingHold: (anchor: CGFloat, shift: CGFloat)? {
        get { pageHolds[front.page] }
        set { pageHolds[front.page] = newValue }
    }
    private var warmRequested = false
    private var warmResults: [Prepared] = []
    private var warmDrainScheduled = false
    private var warming = false
    private var pendingRows = 0
    private var continues = false
    private var slideUntil: CFTimeInterval = 0
    private var publishedPage = 0
    private let size = Atomic(value: NSSize(width: maximumWidth, height: 0))
    private var sequence = 0
    private var pendingFocus: Int?
    private var pendingFocusUntil: CFTimeInterval = 0
    private var shownFeed: Int?
    private var deferred: [[NewsFeedUpdate]] = [[], []]
    var headerActions: NewsHomeActions?
    private let createdAt = ProcessInfo.processInfo.systemUptime
    private var tracedFirstRows = false
    private var latestSelection: Selection?
    private weak var model: NewsFeedModel?
    private(set) var screen: LoomScreenController?
    private var frameObserver: NSObjectProtocol?
    private var restoredState: [String: Value] = [:]
    private var restoredReading: Value = .null

    private lazy var shadowTimer = NewsDeadlineTimer { [weak self] in
        self?.shadowDue = .infinity
        self?.runShadow()
    }
    private lazy var slideTimer = NewsDeadlineTimer { [weak self] in self?.slideEnded() }
    private let jumpTimer = NewsDeadlineTimer()
    private let landingTimer = NewsDeadlineTimer()

    private var frontPage: NewsFeedPage { pages[front.page] }
    private var isSliding: Bool { ProcessInfo.processInfo.systemUptime < slideUntil }
    private var isJumping: Bool { ProcessInfo.processInfo.systemUptime < jumpUntil }
    var rowsWidth: CGFloat { frontPage.feed.frame.width }
    var hasQuery: Bool { screen?.currentState["query"]?.text.isEmpty == false }

    static func rowWidth(paneWidth: CGFloat) -> CGFloat { max(0, min(paneWidth, maximumWidth + 40) - 4) }
    private static func isPostRow(_ row: NewsRow) -> Bool { row is NewsPostRowItem }
    private static func scrollOffset(of feed: NewsFeedList) -> CGFloat { feed.documentOffset.y + feed.contentInsets.top }
    private static func scrollView(of feed: NewsFeedList) -> (view: LoomView, scroll: Element)? {
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId) else { return nil }
        return (view, scroll)
    }

    init(model: NewsFeedModel, arguments: NewsArguments, rowWidth: CGFloat? = nil, restoring: NewsReaderSnapshot? = nil) {
        let context = model.context
        let pages = [NewsFeedPage(tab: 0, surface: surface, keyOffset: 1 << 22), NewsFeedPage(tab: 1, surface: surface, keyOffset: 1 << 22)]
        let front = Front()
        let generation = restoring?.rows?.generation ?? Atomic<Int>(value: 0)
        let makeRow: (NewsEntry, NSSize) -> NewsRow = { entry, size in entry.row(arguments, initialSize: size) }
        let preparers = restoring?.rows?.preparers ?? [NewsReaderPreparer(generation: generation, cacheLimit: Self.cacheLimitPerPage, makeRow: makeRow), NewsReaderPreparer(generation: generation, cacheLimit: Self.cacheLimitPerPage, makeRow: makeRow)]
        if restoring?.rows != nil {
            newsReaderQueue.async { preparers.forEach { $0.forgetShown() } }
        }
        self.pages = pages
        self.front = front
        self.generation = generation
        self.preparers = preparers
        self.model = model
        let images = NewsRowImages(fallback: model.avatars)
        feeds = NewsHomeFeeds(context: context, arguments: arguments, surface: surface, pages: pages, avatars: model.avatars, images: images, isActive: { [front] tab in front.page == tab })
        for (index, page) in pages.enumerated() {
            page.feed.rows.share(avatars: model.avatars, images: images)
            page.feed.rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
            model.pullToRefresh?.attach(page, baseInset: 0)
            page.feed.setEdgeHandler { [weak self, weak model, weak page] edge in
                guard let self, let page, page === self.frontPage, self.surface.view?.window != nil, let model, self.shownFeed == model.currentPage else { return }
                if self.pendingRows > 0, edge == .bottom { return }
                switch (model.currentPage, edge) {
                case (0, .bottom): model.loadMoreForYou()
                case (1, .bottom): model.addedFeed?.loadOlder()
                case (1, .top): model.addedFeed?.loadNewer()
                default: break
                }
            }
            page.feed.addLiveScroll(started: { [weak self] in self?.pendingFocus = nil }, ended: { [weak self, weak page] in
                guard let self, let page, page === self.frontPage, !self.isJumping, !page.feed.isRestoring else { return }
                self.noteReading()
                self.scheduleShadow(after: Self.shadowSettle)
            })
            page.feed.addScroll { [weak self, weak model, weak page] in
                guard let self, let page, page === self.frontPage, !self.isJumping, !page.feed.isRestoring else { return }
                self.noteVisible()
                self.noteReading()
                guard self.surface.view?.window != nil, let model, self.shownFeed == model.currentPage else { return }
                model.trackAddedReading(activity: true)
                model.updatePill(animated: true)
            }
            page.feed.onTeardown = { [preparers] in newsReaderQueue.async { preparers[index].dropCachedRows() } }
        }
        feeds.openPost = { [weak self] scope, item in
            guard let self else { return true }
            let rows = self.pages.indices.contains(scope) ? self.pages[scope].feed.rows : self.frontPage.feed.rows
            if rows.suppressesOpenAfterMenu { return true }
            if item.isExpanded, item.expandedLayout?.hasMore == true { item.open() }
            else if let event = Platform.current.input.nativeEvent, let window = event.window, event.type == .leftMouseUp || event.type == .leftMouseDown,
                    rows.openLink(atWindowPoint: event.locationInWindow, in: window) { return true }
            else { item.arguments.open(item.post) }
            return true
        }
        feeds.onNewPosts = { [weak self, weak model] tab in
            guard let self else { return }
            if tab == 0 { model?.replaceForYou(); return }
            if self.shownFeed == 1 { model?.beginAddedJump() }
            let page = self.pages.indices.contains(tab) ? self.pages[tab] : self.frontPage
            if page === self.frontPage { self.scrollToLatest(page) } else { page.feed.scrollToTop(animated: true) }
        }

        var pendingRestore: [Int: String] = [:]
        if let restoring {
            front.page = restoring.front
            restoredReading = restoring.reading
            publishedPage = restoring.front
            shownFeed = restoring.feed
            restoredState = ["feed": .int(restoring.feed), "feedPage": .int(restoring.front), "shownPage": .int(restoring.front)]
            if let mode = restoring.mode { restoredState["mode"] = mode }
            for (index, page) in pages.enumerated() where index < restoring.pages.count {
                guard let snapshot = restoring.pages[index] else { continue }
                page.feed.restore(snapshot)
                if index == restoring.front { page.feed.restoreReading = restoring.readingAnchor }
                if index < restoring.pills.count, let pill = restoring.pills[index] { page.updatePill(unreadAbove: pill, animated: false) }
                pendingRestore[index] = snapshot.topIdentity ?? ""
            }
            model.readerPane = pages[restoring.front]
            model.readerPage = restoring.feed
        }
        let restores = Atomic<[Int: String]>(value: pendingRestore)
        if let rowWidth { _ = size.swap(NSSize(width: rowWidth, height: 0)) }
        if let restoring, restoring.size.width > 0 { _ = size.swap(restoring.size) }

        let size = self.size
        let visibleIdentities = self.visibleIdentities
        let firstVisible = self.firstVisible
        let readingIdentity = self.readingIdentity
        let warm = self.warm
        let pageAnchors = self.pageAnchors
        var basis: [Int: WarmBasis] = [:]
        let inbox = preparedInbox
        let modeTapTime = self.modeTapTime
        let firstPrepared = self.firstPrepared
        let firstPreparedSignalled = self.firstPreparedSignalled

        func preparePage(_ page: Int, entries: [NewsEntry], feed: Int, appearance: Appearance, mode: NewsDisplayMode,
                         anchor: String?, near: String?, visible: Set<String>, bandAnchor: String?, restoreEnabled: Bool) -> (prepared: NewsReaderPrepared, elapsed: Double)? {
            let started = ProcessInfo.processInfo.systemUptime
            let restoreAnchor = restoreEnabled ? restores.with { $0[page] } : nil
            var priority = NewsReaderPriority()
            priority.anchor = restoreAnchor.flatMap { $0.isEmpty ? nil : $0 } ?? anchor
            priority.restoresAll = restoreAnchor != nil
            priority.near = near
            priority.identities = visible
            let currentSize = size.with { $0 }
            let band = NewsReaderBand(anchor: bandAnchor, visible: visible, screen: currentSize.height)
            guard let prepared = preparers[page].prepare(entries, appearance: appearance, feed: feed, priority: priority, band: band, initialSize: currentSize) else {
                return nil
            }
            if restoreAnchor != nil { _ = restores.modify { var p = $0; p[page] = nil; return p } }
            basis[page] = WarmBasis(mode: mode, appearance: appearance, pending: prepared.pending)
            return (prepared, (ProcessInfo.processInfo.systemUptime - started) * 1000)
        }

        let signal = combineLatest(queue: newsReaderQueue, model.statePromise.get(), selection.get(), appearanceSignal, prepareRequests.get())
        |> map { state, selection, appearance, _ -> [Prepared] in
            let prepareStarted = ProcessInfo.processInfo.systemUptime
            let current = state.tab.index
            let entries: [NewsEntry]
            let feed: Int
            if state.searchVisible, let posts = selection?.searchPosts {
                feed = 2
                entries = posts.enumerated().map { index, source in
                    var post = source
                    post.displayMode = state.readerMode
                    post.locksDisplayMode = true
                    post.isTextExpanded = state.expandedText.contains(post.identity)
                    post.animatesPresentation = false
                    return NewsEntry(index: index, content: .post(post: post, isActive: false, hidesSeparator: false, feedback: nil))
                }
            } else {
                feed = current
                entries = newsEntries(state, tab: state.tab, reader: true)
            }
            let near = firstVisible.with { $0 }
            let visible = visibleIdentities.with { $0 }
            guard let primary = preparePage(current, entries: entries, feed: feed, appearance: appearance, mode: state.readerMode,
                                            anchor: selection?.identity, near: near, visible: visible, bandAnchor: readingIdentity.with { $0 } ?? near, restoreEnabled: feed == current) else {
                NewsFeedTrace.log(String(format: "reader prepare mode \(state.readerMode) superseded after %.1f ms", (ProcessInfo.processInfo.systemUptime - prepareStarted) * 1000))
                return []
            }
            let prepared = primary.prepared
            NewsFeedTrace.log("reader prepare page \(current) mode \(state.readerMode)\(prepared.switchesMode ? String(format: " switch waited %.1f ms", (prepareStarted - modeTapTime.with { $0 }) * 1000) : "") updated \(prepared.update.updated.count) inserted \(prepared.update.inserted.count) deleted \(prepared.update.deleted.count) created \(prepared.created) reused \(prepared.reused) pending \(prepared.pending)\(prepared.windowed ? " window" : "")\(prepared.background.isEmpty ? "" : " background \(prepared.background.count)") \(String(format: "%.1f", primary.elapsed)) ms")
            var results = [Prepared(prepared: prepared, page: current, warm: false, selection: selection, mode: state.readerMode)]
            let other = 1 - current
            let requested = warm.with { $0 }.flatMap { $0.page == other ? $0 : nil }
            let staleMode = basis[other].map { $0.mode != state.readerMode } == true
            let staleAppearance = basis[other].map { !$0.appearance.isValueEqual(to: appearance) } == true
            let unfinished = (basis[other]?.pending ?? 0) > 0
            guard !prepared.switchesMode, requested != nil || staleMode || staleAppearance || unfinished else { return results }
            let warmReason = requested != nil ? "requested" : staleMode ? "mode" : staleAppearance ? "appearance" : "unfinished"
            let saved = pageAnchors.with { $0[other] }
            let warmNear = saved ?? requested?.anchor
            if let secondary = preparePage(other, entries: newsEntries(state, tab: other == 1 ? .added : .recommended, reader: true), feed: other, appearance: appearance, mode: state.readerMode,
                                           anchor: requested?.anchor ?? saved, near: warmNear, visible: [], bandAnchor: warmNear, restoreEnabled: true) {
                let w = secondary.prepared
                NewsFeedTrace.log("reader warm page \(other) for \(warmReason) updated \(w.update.updated.count) inserted \(w.update.inserted.count) deleted \(w.update.deleted.count) created \(w.created) pending \(w.pending) \(String(format: "%.1f", secondary.elapsed)) ms")
                results.append(Prepared(prepared: w, page: other, warm: true, selection: nil, mode: state.readerMode, reason: warmReason))
            }
            return results
        }
        |> map { results -> Void in
            _ = inbox.modify { $0 + [results] }
            if !results.isEmpty, !firstPreparedSignalled.swap(true) { firstPrepared.signal() }
        }
        |> deliverOnMainQueue
        updates.set(signal.startStrict(next: { [weak self] _ in self?.drainPrepared() }))
        model.readerPullImpact = { [weak self, weak model] _ in
            guard let self else { return }
            newsLensIn(self.frontPage.feed, stableIds: self.mergeDeferred(self.front.page))
            model?.updatePill(animated: true)
            self.focusPendingSelection()
        }
    }

    deinit {
        if let readingFlush { CFRunLoopObserverInvalidate(readingFlush) }
        updates.dispose()
        readingTicker.stop()
        jumpTicker.stop()
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
    }

    private func switchFrontPage(to index: Int) {
        if !deferred[index].isEmpty { _ = mergeDeferred(index) }
        noteHidden(front.page)
        front.page = index
        noteVisible()
        announceFront()
    }

    private func drainPrepared() {
        for results in preparedInbox.swap([]) {
            let currentPage = model?.currentPage
            for result in results {
                let stale = !result.warm && result.prepared.feed != 2 && currentPage.map { result.page != $0 } == true
                if stale { NewsFeedTrace.log("reader prepare page \(result.page) landed after the tab moved to \(currentPage ?? -1), merged in the background") }
                if result.warm || stale {
                    warmResults.append(result)
                    scheduleWarmDrain()
                } else {
                    applyFront(result)
                }
            }
        }
    }

    private func noteMerged(_ result: Prepared) {
        let preparer = preparers[result.page]
        let mode = result.mode
        newsReaderQueue.async { preparer.noteMerged(mode) }
    }

    private func applyFront(_ result: Prepared) {
        let index = result.page
        drainWarm(page: index)
        let page = pages[index]
        let prepared = result.prepared
        let transition = prepared.update
        let feed = prepared.feed
        let mergeStarted = ProcessInfo.processInfo.systemUptime
        let wasRestoring = page.feed.isRestoring
        pendingRows = prepared.pending
        defer {
            if index == front.page, !page.feed.isRestoring {
                if wasRestoring { publishCurrentReading() } else { republishMovedReading() }
            }
            NewsFeedTrace.log("reader merge page \(index) mode \(result.mode)\(prepared.switchesMode ? " switch" : "") pending \(prepared.pending) \(NewsFeedTrace.ms(from: mergeStarted)) ms\(modeTapAt.map { String(format: " since tap %.1f ms", (ProcessInfo.processInfo.systemUptime - $0) * 1000) } ?? "")")
            if prepared.switchesMode {
                modeTapAt = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + NewsMorphMotion.modeDuration + Self.shadowSettle) { [weak self] in self?.requestFullPrepare() }
            }
            noteMerged(result)
            if index == front.page, !isSliding, !prepared.switchesMode { noteVisible() }
            if prepared.pending > 0 { continuePreparing() }
            scheduleShadow(after: Self.shadowSettle)
        }
        screen?.set("mode", .int(result.mode.rawValue))
        latestSelection = result.selection
        if index == front.page, feed == shownFeed, model?.pullToRefresh?.holds(page.feed) == true {
            deferred[index].append(transition)
            return
        }
        let wasEmpty = page.feed.count == 0
        let switching = index != front.page
        let slides = switching && !wasEmpty && frontPage.feed.count > 0
        if switching { switchFrontPage(to: index) }
        shownFeed = feed
        screen?.set("feed", .int(feed))
        if slides { beginSlide() }
        if isSliding, !wasEmpty {
            if transition.changesRows { deferred[index].append(transition) }
        } else {
            _ = mergeDeferred(index)
            if !prepared.background.isEmpty { page.feed.rows.quietRows.formUnion(prepared.background) }
            if prepared.switchesMode, !switching, page.feed.count > 0 {
                switchMode(page, transition: transition, to: result.mode)
            } else if transition.changesRows {
                page.merge(transition)
            }
            syncPrepareSize()
        }
        if index != publishedPage {
            if switching, wasEmpty, page.feed.count > 0, pages[1 - index].feed.count > 0 {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.front.page == index else { return }
                    self.beginSlide()
                    self.publish(index, animated: true)
                }
            } else {
                publish(index, animated: slides || isSliding)
            }
        }
        if !tracedFirstRows, page.feed.count > 0 {
            tracedFirstRows = true
            NewsFeedTrace.log("reader first rows \(page.feed.count) after \(NewsFeedTrace.ms(from: createdAt)) ms")
        }
        if let model {
            model.readerPane = page
            model.readerPage = feed
            let syncModel: () -> Void = { [weak model] in
                guard let model else { return }
                if feed == model.currentPage { model.trackAddedReading() }
                model.updatePill(animated: true)
            }
            if prepared.switchesMode { DispatchQueue.main.async(execute: syncModel) } else { syncModel() }
        }
        if !isSliding { focusPendingSelection() }
        requestWarmIfNeeded(after: index)
    }

    private func publish(_ index: Int, animated: Bool) {
        publishedPage = index
        _ = screen?.handle("showFeedPage", [.int(index), .bool(animated)])
    }

    private func requestWarmIfNeeded(after index: Int) {
        guard !warmRequested, pages[index].feed.count > 0, let model else { return }
        warmRequested = true
        let other = 1 - index
        _ = warm.swap(Warm(page: other, anchor: firstPostIdentity(model.tableView(other == 1 ? .added : .recommended))))
        requestFullPrepare()
    }

    private func scheduleWarmDrain() {
        guard !warmDrainScheduled else { return }
        warmDrainScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.warmDrainScheduled = false
            self?.drainWarm(page: nil)
        }
    }

    private func drainWarm(page index: Int?) {
        guard !warmResults.isEmpty else { return }
        let ready = warmResults.filter { index == nil || $0.page == index }
        warmResults.removeAll { index == nil || $0.page == index }
        ready.forEach(applyWarm)
    }

    private func applyWarm(_ result: Prepared) {
        let index = result.page
        noteMerged(result)
        let page = pages[index]
        let prepared = result.prepared
        let transition = prepared.update
        let wasEmpty = page.feed.count == 0 && !page.feed.isRestoring
        let started = ProcessInfo.processInfo.systemUptime
        if isSliding, !wasEmpty {
            if transition.changesRows { deferred[index].append(transition) }
        } else if index != front.page, !wasEmpty {
            if transition.changesRows {
                page.feed.rows.quietRows.formUnion(prepared.background)
                deferHidden(transition, page: index)
                NewsFeedTrace.log("reader deferred page \(index) for \(result.reason) updated \(transition.updated.count) inserted \(transition.inserted.count) deleted \(transition.deleted.count)")
            }
        } else {
            _ = mergeDeferred(index)
            if transition.changesRows {
                if !prepared.background.isEmpty { page.feed.rows.quietRows.formUnion(prepared.background) }
                page.merge(transition)
            }
        }
        NewsFeedTrace.log("reader warm merge page \(index) pending \(prepared.pending) \(NewsFeedTrace.ms(from: started)) ms")
        let request = warm.with { $0 }
        if wasEmpty, request?.page == index, let anchor = request?.anchor, let item = page.feed.item(stableId: anchor), let key = page.feed.rows.key(of: item) {
            page.feed.noteProgrammaticScroll("warm focus")
            _ = screen?.handle("focusPost", [.int(key)])
        }
        if prepared.pending > 0 {
            guard !warming else { return }
            warming = true
            DispatchQueue.main.async { [weak self] in
                self?.warming = false
                self?.requestFullPrepare()
            }
        } else {
            _ = warm.modify { $0?.page == index ? nil : $0 }
        }
    }

    private func beginSlide() {
        guard let runtime = screen?.loomView?.runtime, runtime.value(of: "reduceMotion")?.isTruthy == false,
              let duration = runtime.value(of: "slideDuration")?.asDouble, duration > 0 else { return }
        let hold = duration + (runtime.value(of: "motionSettle")?.asDouble ?? 0)
        slideUntil = ProcessInfo.processInfo.systemUptime + hold
        slideTimer.schedule(after: hold)
    }

    private func slideEnded() {
        guard !isSliding else { return }
        if !deferred[front.page].isEmpty { _ = mergeDeferred(front.page) }
        syncPrepareSize()
        noteVisible()
        noteReading()
        if let model, shownFeed == model.currentPage { model.trackAddedReading() }
        model?.updatePill(animated: false)
        focusPendingSelection()
    }

    private func deferHidden(_ transition: NewsFeedUpdate, page index: Int) {
        guard transition.onlyUpdates, let last = deferred[index].last, last.onlyUpdates else {
            deferred[index].append(transition)
            return
        }
        var updated = Dictionary(last.updated, uniquingKeysWith: { $1 })
        for (position, row) in transition.updated { updated[position] = row }
        deferred[index][deferred[index].count - 1] = NewsFeedUpdate(deleted: [], inserted: [], updated: updated.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }, scroll: last.scroll)
    }

    private func mergeDeferred(_ index: Int) -> [AnyHashable] {
        let transitions = deferred[index]
        deferred[index] = []
        let fresh = transitions.flatMap { $0.inserted.compactMap { $0.1 is NewsPostRowItem ? $0.1.stableId : nil } }
        let feed = pages[index].feed
        let held = pageHolds[index] != nil
        let line = held ? nil : feed.contentInsets.top + max(0, feed.frame.height - feed.contentInsets.top) / 3
        feed.mergeKeepingTop(transitions.map { $0.keepingScroll() }, line: line)
        return fresh
    }

    private func focusPendingSelection() {
        let page = frontPage
        if pendingFocus != nil, ProcessInfo.processInfo.systemUptime > pendingFocusUntil {
            NewsFeedTrace.log("reader selection focus expired")
            pendingFocus = nil
        }
        guard let selection = latestSelection, pendingFocus == selection.sequence, let item = page.feed.item(stableId: selection.identity) else { return }
        page.feed.noteProgrammaticScroll("selection focus")
        if let key = page.feed.rows.key(of: item), screen?.handle("focusPost", [.int(key)]) == true {
            NewsFeedTrace.log("reader focus selection key \(key) after \(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - (pendingFocusUntil - Self.focusWindow))) s")
            pendingFocus = nil
            page.feed.republishRows()
        }
    }

    private func firstPostIdentity(_ feed: NewsFeedList) -> String? {
        for item in feed.visibleItems() {
            if let identity = item.feedPost?.identity { return identity }
        }
        return nil
    }

    private func noteHidden(_ index: Int) {
        let identity = firstPostIdentity(pages[index].feed)
        _ = pageAnchors.modify { var a = $0; a[index] = identity; return a }
    }

    private func noteVisible() {
        let feed = frontPage.feed
        var identities = Set<String>()
        for item in feed.visibleItems(inset: feed.frame.height / 2) {
            if let id = item.feedPost?.identity { identities.insert(id) }
        }
        _ = visibleIdentities.swap(identities)
        _ = firstVisible.swap(firstPostIdentity(feed))
        _ = readingIdentity.swap(readingPostRow(probe: readingProbe())?.feedPost?.identity)
    }

    private func continuePreparing() {
        guard !continues else { return }
        continues = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.continues = false
            if self.pendingRows > 0 { self.requestFullPrepare() }
        }
    }

    private func requestFullPrepare() {
        prepareRequestCount += 1
        prepareRequests.set(prepareRequestCount)
    }

    private func swallowsWheel(_ event: PlatformInputEvent) -> Bool {
        if event.scrollPhase == .began || event.scrollPhase == .mayBegin {
            swallowsMomentum = false
            momentumActive = false
            return false
        }
        let momentum = event.momentumScrollPhase != .none
        let ending = event.momentumScrollPhase == .ended || event.momentumScrollPhase == .cancelled
        momentumActive = momentum && !ending
        guard momentum, swallowsMomentum else { return false }
        if ending { swallowsMomentum = false }
        return true
    }

    private func stopMomentum(_ feed: NewsFeedList) {
        watchReaderWheel()
        swallowsMomentum = momentumActive
        if let (view, scroll) = Self.scrollView(of: feed) { view.scrollByUser(scroll, by: 0) }
    }

    private func switchMode(_ page: NewsFeedPage, transition: NewsFeedUpdate, to mode: NewsDisplayMode) {
        let feed = page.feed
        var anchor: NewsFeedModeAnchor?
        pendingFocus = nil
        stopMomentum(feed)
        let model = Self.scrollOffset(of: feed)
        if let back = switchReturn, back.page == front.page, back.mode == mode, back.jump == jumpSerial, let original = back.anchor, let top = back.top,
           let now = feed.screenTop(stableId: original.stableId), abs(now - top) < feed.frame.height * Self.switchReturnReach {
            anchor = original.moved(by: now - top)
        } else if isJumping, let landing {
            jumpTimer.cancel()
            jumpUntil = 0
            self.landing = nil
            stopJumpMotion()
            anchor = NewsFeedModeAnchor(stableId: landing.target.stableId, screenTop: landing.top, line: landing.top, fraction: 0)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.frontPage === page else { return }
                newsLandingMark(feed, stableId: landing.target.stableId)
            }
        } else {
            let shown = readingScrollOffset(feed, at: nil).offset
            let shift = readingHoldShift(at: shown)
            if model > 0.5, let row = readingPostRow(probe: shown + readingLine(at: shown) + shift),
               let found = feed.modeAnchor(stableId: row.stableId, line: feed.contentInsets.top + readingLine(at: shown) + shift, shown: shown - model, keepsTop: true), let top = found.screenTop {
                anchor = NewsFeedModeAnchor(stableId: found.stableId, screenTop: max(top, feed.contentInsets.top), line: found.line, fraction: found.fraction)
            }
        }
        readingTicker.stop()
        let returnTop = anchor.flatMap { feed.screenTop(stableId: $0.stableId) }
        feed.switchMode(transition, anchor: anchor)
        let back = anchor.map { NewsFeedModeAnchor(stableId: $0.stableId, screenTop: returnTop ?? $0.screenTop, line: $0.line, fraction: $0.fraction) }
        switchReturn = SwitchReturn(page: front.page, mode: mode.other, anchor: back, top: anchor.flatMap { feed.screenTop(stableId: $0.stableId) }, jump: jumpSerial)
        if let anchor, let row = feed.item(stableId: anchor.stableId) {
            holdReading(on: feed.rectOf(item: row), at: Self.scrollOffset(of: feed))
        } else {
            readingHold = nil
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.frontPage === page else { return }
            self.noteVisible()
            self.publishCurrentReading()
        }
    }

    private func scheduleShadow(after wait: Double) {
        let due = ProcessInfo.processInfo.systemUptime + wait
        guard due < shadowDue else { return }
        shadowDue = due
        shadowTimer.schedule(after: wait)
    }

    private func runShadow() {
        guard !shadowRunning, surface.view?.window != nil, !isJumping else { return }
        let feed = frontPage.feed
        guard feed.count > 0, !feed.isDormant, feed.frame.height > 0 else { return }
        shadowRunning = true
        let band = NewsReaderBand(anchor: readingIdentity.with { $0 } ?? firstVisible.with { $0 }, visible: visibleIdentities.with { $0 }, screen: feed.frame.height)
        let page = front.page
        let preparer = preparers[page]
        let size = self.size.with { $0 }
        newsReaderQueue.async { [weak self] in
            let shadow = preparer.prepareOtherMode(band: band, budget: Self.shadowBudget, initialSize: size)
            DispatchQueue.main.async {
                guard let self else { return }
                self.shadowRunning = false
                self.lastShadow = shadow
                if shadow.measured > 0 || shadow.pending > 0 {
                    NewsFeedTrace.log(String(format: "reader shadow measured %d pending %d rows %d payloads %d %.1f ms", shadow.measured, shadow.pending, shadow.rows, shadow.payloads, shadow.ms))
                }
                if shadow.pending > 0 { self.scheduleShadow(after: shadow.measured > 0 ? Self.shadowPause : Self.shadowBackoff) }
            }
        }
    }

    func attachScreen(context: any AccountContextProtocol) -> Bool {
        let actions = NewsHomeActions(
            selectTab: { [weak self] index in
                guard let self else { return }
                if index != self.front.page, self.shownFeed != 2, self.pages[index].feed.count > 0 {
                    self.switchFrontPage(to: index)
                    self.beginSlide()
                }
                _ = self.generation.modify { $0 + 1 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { [weak self] in self?.headerActions?.selectTab(index) }
            },
            setMode: { [weak self] mode in
                guard let self else { return }
                self.modeTapAt = ProcessInfo.processInfo.systemUptime
                _ = self.modeTapTime.swap(ProcessInfo.processInfo.systemUptime)
                NewsFeedTrace.log("reader mode tap \(mode) rows \(self.frontPage.feed.count) shadow \(self.lastShadow.map { "\($0.rows) rows \($0.pending) pending" } ?? "none")")
                self.headerActions?.setMode(mode)
            },
            search: { [weak self] in self?.headerActions?.search($0) }
        )
        let host = NewsFeedHost(feeds: feeds, actions: actions, prepareMode: { [weak self] in self?.scheduleShadow(after: 0) }, readerMatches: { [weak self] query, update in
            self?.model?.readerSearch(query, update: update) { [weak self] posts in
                self?.requestSelection(posts.first?.identity ?? "", searchPosts: posts, focuses: !posts.isEmpty)
            } ?? {}
        })
        var state = restoredState
        state["now"] = .int(Int(context.timestamp))
        guard let screen = LoomScreens.controller("news.reader", context: context, state: state, native: ["host": host]) as? LoomScreenController else { return false }
        screen.barHeight = 0
        self.screen = screen
        return true
    }

    func clearQuery() { _ = screen?.handle("clearReaderQuery") }

    func prewarmView() {
        screen?.loomView?.updateNow()
        attach()
    }

    func snapshot() -> NewsReaderSnapshot? {
        guard shownFeed != 2, !isSliding else { return nil }
        let feed = frontPage.feed
        let offset = Self.scrollOffset(of: feed)
        let shift = readingHoldShift(at: offset)
        let anchor = readingPostRow(probe: offset + readingLine(at: offset) + shift).flatMap { row in
            feed.modeAnchor(stableId: row.stableId, line: feed.contentInsets.top + readingLine(at: offset) + shift, keepsTop: readingHold != nil)
        }
        let snapshots = pages.map { $0.feed.takeSnapshot(headers: false) }
        let kept = Set(snapshots.compactMap { $0 }.flatMap { $0.retained.values.map(\.stableId) })
        let preparers = self.preparers
        newsReaderQueue.async {
            let released = preparers.reduce(0) { $0 + $1.releasePayloads(keeping: kept) }
            let dropped = preparers.reduce(0) { $0 + $1.dropOtherMode() }
            NewsFeedTrace.log("reader unload released \(released) cached payloads, kept \(kept.count) rows, dropped \(dropped) other-mode rows")
        }
        return NewsReaderSnapshot(pages: snapshots, pills: pages.map(\.unreadAbove), size: size.with { $0 }, front: front.page, feed: shownFeed ?? front.page, mode: screen?.currentState["mode"], reading: readingValue, readingAnchor: anchor, rows: NewsReaderRows(preparers: preparers, generation: generation))
    }

    func setShown(_ shown: Bool) {
        guard shown else {
            pages.forEach { $0.feed.setDormant(true) }
            frontPage.feed.rows.images.purge()
            return
        }
        let front = frontPage
        front.feed.setDormant(false)
        focusPendingSelection()
        scheduleShadow(after: Self.shadowSettle)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
            guard let self, !front.feed.isDormant else { return }
            for page in self.pages where page !== front { page.feed.setDormant(false) }
        }
    }

    func attach() {
        guard frameObserver == nil, let view = screen?.loomView else { return }
        view.imageReleaseDelay = NewsRowImages.hiddenReleaseDelay
        view.updatesNativeContentOnScroll = false
        feeds.attach(view: view)
        pages.forEach { $0.feed.placeRestored() }
        viewResized()
        if pages.contains(where: { $0.feed.isRestoring }), preparedInbox.with({ $0.isEmpty }) {
            let waited = ProcessInfo.processInfo.systemUptime
            let landed = firstPrepared.wait(timeout: .now() + Self.restoreLandingWait) == .success
            NewsFeedTrace.log("reader restore waited \(NewsFeedTrace.ms(from: waited)) ms for the first rows, \(landed ? "landed" : "timed out")")
        }
        drainPrepared()
        pages.forEach { $0.feed.republishRows() }
        syncPrepareSize()
        publishCurrentReading()
        view.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: LoomView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in self?.viewResized() }
    }

    private func viewResized() {
        syncPrepareSize()
        feeds.viewResized()
    }

    private func syncPrepareSize() {
        let current = frontPage.feed.frame.size
        if current.width > 0, size.with({ $0 }) != current { _ = size.swap(current) }
    }

    func select(_ post: NewsPost, searchPosts: [NewsPost]?) {
        requestSelection(post.identity, searchPosts: searchPosts, focuses: true)
    }

    private func requestSelection(_ identity: String, searchPosts: [NewsPost]?, focuses: Bool) {
        readingHold = nil
        sequence += 1
        pendingFocus = focuses ? sequence : nil
        pendingFocusUntil = ProcessInfo.processInfo.systemUptime + Self.focusWindow
        selection.set(Selection(sequence: sequence, identity: identity, searchPosts: searchPosts))
    }

    private func readingScrollOffset(_ feed: NewsFeedList, at target: CFTimeInterval?) -> (offset: CGFloat, residual: Bool) {
        let model = Self.scrollOffset(of: feed)
        guard let (view, scroll) = Self.scrollView(of: feed), let content = view.scrollContentLayers(of: scroll).first,
              content.animationKeys()?.isEmpty == false, let presented = content.presentation() else {
            visualSample = (model, ProcessInfo.processInfo.systemUptime)
            return (model, false)
        }
        let visual = model + (-presented.position.y - scroll.scrollOffset.y)
        guard let target else { return (visual, true) }
        let now = ProcessInfo.processInfo.systemUptime
        var offset = visual
        if target > now, let last = visualSample, now - last.time > 0.002, now - last.time < 0.05 {
            let velocity = (visual - last.offset) / CGFloat(now - last.time)
            offset = visual + velocity * CGFloat((target - now) * Self.presentationLead)
            if (model - visual) * (model - offset) < 0 { offset = model }
        }
        visualSample = (visual, now)
        return (offset, true)
    }

    private func readingProbe(scrollOffset: CGFloat? = nil) -> CGFloat {
        let offset = scrollOffset ?? Self.scrollOffset(of: frontPage.feed)
        return offset + readingLine(at: offset) + readingHoldShift(at: offset)
    }

    private func readingLine(at offset: CGFloat) -> CGFloat {
        let feed = frontPage.feed
        return min(max(0, feed.frame.height - feed.contentInsets.top) / 3, max(0, offset))
    }

    private func holdReading(on rect: NSRect, at offset: CGFloat) {
        let natural = offset + readingLine(at: offset)
        readingHold = rect.height > 0 && (natural < rect.minY || natural >= rect.maxY) ? (offset, rect.minY + 1 - natural) : nil
    }

    private func readingHoldShift(at offset: CGFloat) -> CGFloat {
        guard let hold = readingHold else { return 0 }
        let span = abs(hold.shift)
        let travelled = abs(offset - hold.anchor)
        return span > 0 && travelled < span ? hold.shift * (1 - travelled / span) : 0
    }

    private func releaseReadingHoldIfPassed() {
        guard let hold = readingHold, abs(Self.scrollOffset(of: frontPage.feed) - hold.anchor) >= abs(hold.shift) else { return }
        readingHold = nil
    }

    private func readingIndex(probe: CGFloat? = nil) -> Int? {
        let feed = frontPage.feed
        let index = feed.firstRow(endingAfter: probe ?? readingProbe())
        return index < feed.count ? index : nil
    }

    private func announceFront() {
        flushReading()
        reading?.willSwitchTab(to: front.page)
        publishCurrentReading()
    }

    private func publishCurrentReading() {
        let feed = frontPage.feed
        if feed.isRestoring, restoredReading != .null {
            publishReading(restoredReading)
            return
        }
        guard !isJumping, !feed.isRestoring else { return }
        readingTicker.stop()
        readingValue = .null
        publishReading(readingAt(scrollOffset: Self.scrollOffset(of: feed), jump: false))
    }

    private func republishMovedReading() {
        let feed = frontPage.feed
        guard !isJumping, !feed.isRestoring, !readingTicker.isRunning,
              case var .record(record) = readingAt(scrollOffset: Self.scrollOffset(of: feed), jump: false) else { return }
        if case let .record(current) = readingValue, current["identity"] == record["identity"] { return }
        record["snap"] = .bool(true)
        publishReading(.record(record))
    }

    private func publishReading(_ value: Value) {
        guard value != readingValue else { return }
        let offset = frontPage.feed.documentOffset.y
        let previous = readingValue
        let previousOffset = publishedOffset
        publishedOffset = offset
        var value = value
        if let previousOffset, abs(previousOffset - offset) < 0.5, case var .record(record) = value, record["jump"]?.isTruthy != true,
           case let .record(current) = previous, current["identity"] != record["identity"] {
            record["snap"] = .bool(true)
            value = .record(record)
        }
        readingValue = value
        pendingReading = value
        guard readingFlush == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, Self.readingFlushOrder) { [weak self] _, _ in
            self?.readingFlush = nil
            self?.flushReading()
        }
        readingFlush = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func flushReading() {
        guard let value = pendingReading else { return }
        pendingReading = nil
        NewsViewUpdates.joinRunLoopCommit()
        NewsFeedTrace.section("reading") {
            reading?.publish(value)
            reading?.shown(fullyShownPosts())
        }
    }

    private func fullyShownPosts() -> [String] {
        let feed = frontPage.feed
        let top = Self.scrollOffset(of: feed)
        let bottom = top + max(0, feed.frame.height - feed.contentInsets.top)
        guard bottom > top, var index = readingIndex(probe: top) else { return [] }
        var identities: [String] = []
        while index < feed.allItems.count {
            let item = feed.allItems[index]
            let rect = feed.rectOf(index: index)
            if rect.minY >= bottom { break }
            if rect.minY >= top, rect.maxY <= bottom, Self.isPostRow(item), let identity = item.feedPost?.identity {
                identities.append(identity)
            }
            index += 1
        }
        return identities
    }

    private func readingAt(scrollOffset: CGFloat, jump: Bool) -> Value {
        let feed = frontPage.feed
        let probe = readingProbe(scrollOffset: scrollOffset)
        guard let row = readingPostRow(probe: probe), let post = row.feedPost else { return .null }
        let rect = feed.rectOf(item: row)
        let fraction = rect.height > 0 ? Double(min(1, max(0, (probe - rect.minY) / rect.height))) : 0
        return .record(["identity": .string(post.identity), "avatar": .string(LoomPeerAvatars.name(post.peer.id)), "fraction": .double(fraction), "jump": .bool(jump), "page": .int(front.page)])
    }

    private func attachGlide(_ view: LoomView) {
        guard Self.followsGlidePath, view.onGlidePath == nil else { return }
        view.onGlidePath = { [weak self, weak view] element in
            guard let self, let view, self.frontPage.feed.rows.view === view, !self.isJumping,
                  view.scrollElement(id: self.frontPage.feed.scrollId) === element else { return }
            self.resetReadingFramesForGlide()
            self.noteReading()
        }
    }

    private func resetReadingFramesForGlide() {
        let feed = frontPage.feed
        guard let (view, scroll) = Self.scrollView(of: feed), let content = view.scrollContentLayers(of: scroll).first,
              let glide = content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation, glide.calculationMode == .discrete,
              let values = glide.values, let keyTimes = glide.keyTimes, !values.isEmpty, keyTimes.count >= values.count, reading != nil else { return }
        let begin = content.convertTime(glide.beginTime, to: nil)
        readingTicker.stop()
        newsJumpNote("\(feed.scrollId) reading glide false keys \(values.count)")
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("reading glide false keys \(values.count) begin \(String(format: "%.4f", begin - ProcessInfo.processInfo.systemUptime)) duration \(String(format: "%.3f", glide.duration))")
        }
    }

    private func noteReading() {
        releaseReadingHoldIfPassed()
        if let view = frontPage.feed.rows.view { attachGlide(view) }
        let starting = !readingTicker.isRunning
        let reading = readingScrollOffset(frontPage.feed, at: starting ? ProcessInfo.processInfo.systemUptime + frameInterval() : nil)
        if reading.residual, !isJumping, let view = frontPage.feed.rows.view {
            if starting { publishReading(readingAt(scrollOffset: reading.offset, jump: false)) }
            readingTicker.start(on: view) { [weak self] target in
                self?.readingFrame(target)
                return true
            }
            return
        }
        readingTicker.stop()
        publishReading(readingAt(scrollOffset: reading.offset, jump: false))
    }

    private func frameInterval() -> CFTimeInterval {
        if #available(macOS 12.0, *), let rate = frontPage.feed.rows.view?.window?.screen?.maximumFramesPerSecond, rate > 0 {
            return 1.0 / Double(rate)
        }
        return 1.0 / 60.0
    }

    private func readingFrame(_ target: CFTimeInterval) {
        guard !isJumping else { readingTicker.stop(); return }
        let reading = readingScrollOffset(frontPage.feed, at: target)
        publishReading(readingAt(scrollOffset: reading.offset, jump: false))
        if !reading.residual { readingTicker.stop() }
    }

    func jumpToPost(identity: String) {
        let feed = frontPage.feed
        guard let target = feed.allItems.first(where: { Self.isPostRow($0) && $0.feedPost?.identity == identity }) else { return }
        if isJumping { pendingJump = identity; return }
        if let current = readingPostRow(probe: readingProbe()), current === target, isLanded(target, in: feed) {
            newsLandingMark(feed, stableId: current.stableId)
            return
        }
        jump(to: target)
    }

    private func isLanded(_ target: NewsRow, in feed: NewsFeedList) -> Bool {
        guard let index = feed.index(of: target) else { return true }
        return abs(feed.rectOf(index: index).minY - Self.scrollOffset(of: feed) - landingInset(feed, at: index)) <= 1
    }

    private func runPendingJump() {
        guard let identity = pendingJump else { return }
        pendingJump = nil
        jumpToPost(identity: identity)
    }

    func prepareChannelJump(identity: String) {
        let feed = frontPage.feed
        guard !isJumping, let (_, scroll) = Self.scrollView(of: feed), scroll.frame.height > 0,
              let target = feed.allItems.first(where: { Self.isPostRow($0) && $0.feedPost?.identity == identity }),
              let targetIndex = feed.index(of: target) else { return }
        let viewport = scroll.frame.height
        let finalTop = max(0, feed.rectOf(index: targetIndex).minY - landingInset(feed, at: targetIndex)) - feed.contentInsets.top
        feed.prefetchPayloads(documentRange: (finalTop - viewport) ..< (finalTop + viewport * 2))
    }

    private func landingInset(_ feed: NewsFeedList, at index: Int) -> CGFloat {
        guard let target = feed.item(at: index) as? NewsPostRowItem, target.isExpanded,
              let previous = feed.item(at: index - 1) as? NewsPostRowItem, previous.isExpanded else { return Self.landingInset }
        return previous.post.peer.id == target.post.peer.id ? 0 : Self.landingInset
    }

    private func readingPostRow(probe: CGFloat) -> NewsRow? {
        let feed = frontPage.feed
        guard let index = readingIndex(probe: probe), feed.allItems.indices.contains(index) else { return nil }
        return feed.allItems[index...].first(where: Self.isPostRow)
    }

    @discardableResult
    private func jump(to target: NewsRow) -> Bool {
        Platform.current.compositor.begin(animated: nil)
        defer { Platform.current.compositor.commit() }
        let feed = frontPage.feed
        guard let (view, scroll) = Self.scrollView(of: feed), let targetIndex = feed.index(of: target), scroll.frame.height > 0 else { return false }
        let started = ProcessInfo.processInfo.systemUptime
        let viewport = scroll.frame.height
        pendingJump = nil
        landing = nil
        let inset = landingInset(feed, at: targetIndex)
        func finalOffset(top: CGFloat) -> CGFloat { min(max(0, top - inset), max(0, scroll.contentSize.height - viewport)) }
        jumpSerial += 1
        let serial = jumpSerial
        let currentScroll = view.visualScrollOffset(of: scroll).y
        let modelTop = feed.rectOf(index: targetIndex).minY
        let modelFinal = finalOffset(top: modelTop)
        let modelTravel = modelFinal - currentScroll
        let jumpDuration = view.runtime.value(of: "jumpDuration")?.asDouble ?? 0
        let animates = jumpDuration > 0 && view.runtime.value(of: "reduceMotion")?.isTruthy == false && abs(modelTravel) > 0.5
        if animates { feed.holdAvatarsWithRows(until: ProcessInfo.processInfo.systemUptime + jumpDuration) }
        let margin = Self.bandMargin
        let finalBand = (modelFinal - margin) ..< (modelFinal + viewport + margin)
        var restBand: Range<CGFloat>?
        if !animates || abs(modelTravel) <= viewport {
            feed.realize(documentRange: (min(currentScroll, modelFinal) - margin) ..< (max(currentScroll, modelFinal) + viewport + margin))
        } else {
            let start = modelTravel > 0 ? modelFinal - viewport : modelFinal + viewport
            feed.prefetchPayloads(documentRange: finalBand)
            feed.realize(documentRange: (start - margin) ..< (start + viewport + margin))
            restBand = finalBand
        }
        let firstMs = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let laidTop = feed.laidOutTop(index: targetIndex)
        let targetTop = laidTop ?? modelTop
        let finalScroll = finalOffset(top: targetTop)
        if let laidTop, abs(laidTop - modelTop) > 0.5 { NewsFeedTrace.log("jump target laid out \(Int(laidTop - modelTop)) pt from the model") }
        let travel = finalScroll - currentScroll
        let stretch = animates && abs(travel) > 0.5 ? min(abs(travel), viewport) : 0
        NewsFeedTrace.log("jump build 0 rows \(String(format: "%.1f", firstMs)) ms travel \(Int(travel)) stretch \(Int(stretch))")
        let duration = stretch > 0.5 ? jumpDuration : 0
        let hold = duration > 0 ? duration + (view.runtime.value(of: "motionSettle")?.asDouble ?? 0) : 0
        jumpUntil = ProcessInfo.processInfo.systemUptime + max(hold, Self.jumpGuard)
        feed.holdWork(until: ProcessInfo.processInfo.systemUptime + hold)
        stopJumpMotion()
        watchReaderWheel()
        jumpGestureBegan = false
        feed.noteProgrammaticScroll("jump")
        view.scrollByUser(scroll, by: 0)
        let from = duration > 0 && abs(travel) > viewport ? (travel > 0 ? finalScroll - viewport : finalScroll + viewport) : (duration > 0 ? scroll.scrollOffset.y : finalScroll)
        view.scroll(scroll, toOffset: from, animated: false)
        if duration > 0 {
            jumpMotion = JumpMotion(target: target, from: targetTop - scroll.scrollOffset.y, to: targetTop - finalScroll, start: ProcessInfo.processInfo.systemUptime, duration: duration)
            jumpTicker.start(on: view) { [weak self] time in self?.jumpFrame(time); return true }
        }
        landing = Landing(target: target, top: targetTop - finalScroll)
        readingTicker.stop()
        holdReading(on: feed.rectOf(index: targetIndex), at: finalScroll)
        let landingReading = readingAt(scrollOffset: finalScroll, jump: true)
        NewsFeedTrace.log("jump reading \(landingReading) final \(finalScroll) model \(scroll.scrollOffset.y)")
        NewsFeedTrace.log("jump pass \(NewsFeedTrace.ms(from: started)) ms")
        DispatchQueue.main.async { [weak self, weak feed] in
            guard let self, let feed, self.jumpSerial == serial else { return }
            let restStarted = ProcessInfo.processInfo.systemUptime
            Platform.current.compositor.begin(animated: nil)
            if let restBand { feed.realize(documentRange: restBand) }
            if self.isJumping { self.publishReading(landingReading) }
            Platform.current.compositor.commit()
            NewsFeedTrace.log("jump rest \(NewsFeedTrace.ms(from: restStarted)) ms")
        }
        let stableId = target.stableId
        jumpTimer.schedule(after: hold) { [weak self] in self?.jumpEnded(stableId) }
        return true
    }

    private func scrollToLatest(_ page: NewsFeedPage) {
        let feed = page.feed
        jumpSerial += 1
        let serial = jumpSerial
        landing = nil
        stopJumpMotion()
        readingTicker.stop()
        readingHold = nil
        jumpUntil = ProcessInfo.processInfo.systemUptime + Self.latestDuration
        feed.scrollToTop(animated: true)
        feed.noteProgrammaticScroll("latest")
        let reading = readingAt(scrollOffset: Self.scrollOffset(of: feed), jump: true)
        if case let .record(record) = reading {
            NewsFeedTrace.log("latest scroll, reading \(record["identity"]?.asString ?? "-") published as a jump")
        }
        publishReading(reading)
        jumpTimer.schedule(after: Self.latestDuration) { [weak self] in
            guard let self, self.jumpSerial == serial else { return }
            self.jumpUntil = 0
            self.noteVisible()
            self.noteReading()
            self.runPendingJump()
        }
    }

    private func jumpFrame(_ time: CFTimeInterval) {
        guard let motion = jumpMotion else { jumpTicker.stop(); return }
        let feed = frontPage.feed
        guard let (view, scroll) = Self.scrollView(of: feed), let index = feed.index(of: motion.target) else {
            stopJumpMotion()
            return
        }
        let laid = feed.laidOutTop(index: index) ?? feed.rectOf(index: index).minY
        let maxScroll = max(0, scroll.contentSize.height - scroll.frame.height)
        let progress = min(1, max(0, (time - motion.start) / motion.duration))
        let eased = CGFloat(1 - pow(1 - progress, 3))
        let next = min(max(0, laid - (motion.from + (motion.to - motion.from) * eased)), maxScroll)
        if abs(next - scroll.scrollOffset.y) > 0.01 { view.scroll(scroll, toOffset: next, animated: false) }
        if progress >= 1 { stopJumpMotion() }
    }

    private func watchReaderWheel() {
        guard let screen, screen.pageExternalScroll == nil else { return }
        screen.pageExternalScroll = { [weak self] event in
            self?.noteReaderWheel(event)
            return self?.swallowsWheel(event) ?? false
        }
    }

    private func noteReaderWheel(_ event: PlatformInputEvent) {
        guard jumpMotion != nil else { return }
        if event.scrollPhase == .began || event.scrollPhase == .mayBegin { jumpGestureBegan = true }
        guard (event.scrollPhase == .none && event.momentumScrollPhase == .none) || (jumpGestureBegan && event.scrollPhase == .active && (event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0)) else { return }
        stopJumpMotion()
        NewsFeedTrace.log("jump motion stopped by the user")
    }

    private func stopJumpMotion() {
        jumpMotion = nil
        jumpTicker.stop()
    }

    private func jumpEnded(_ stableId: AnyHashable) {
        jumpUntil = 0
        let feed = frontPage.feed
        if jumpMotion != nil { jumpFrame(.greatestFiniteMagnitude); stopJumpMotion() }
        holdLanding()
        noteVisible()
        noteReading()
        NewsFeedTrace.log("jump ended reading \(readingValue) model \(Self.scrollOffset(of: feed))")
        newsLandingMark(feed, stableId: stableId)
        ensureLandedRows(attempt: 0)
        runPendingJump()
    }

    private func holdLanding() {
        guard let landing else { return }
        self.landing = nil
        let feed = frontPage.feed
        guard let (view, scroll) = Self.scrollView(of: feed), let key = feed.rows.key(of: landing.target),
              let index = feed.index(of: landing.target), let laid = feed.laidOutTop(index: index) else { return }
        let error = laid - scroll.scrollOffset.y - landing.top
        guard abs(error) < scroll.frame.height / 2 else { return }
        if abs(error) > 0.5 { NewsFeedTrace.log("jump corrected \(String(format: "%.1f", error)) pt") }
        feed.noteProgrammaticScroll("landing hold")
        view.setScrollPosition(LoomView.LoomScrollPosition(key: .int(key), offset: landing.top), in: scroll, updateImmediately: true)
        landingTimer.schedule(after: Self.landingHoldDuration) { [weak self, weak view, weak scroll] in
            guard let self, let view, let scroll, !self.isJumping else { return }
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
        }
    }

    private func ensureLandedRows(attempt: Int) {
        let feed = frontPage.feed
        guard let (view, scroll) = Self.scrollView(of: feed), scroll.frame.height > 0 else { return }
        let top = feed.documentOffset.y
        feed.realize(documentRange: top ..< top + feed.frame.height)
        let landed = feed.realizeLandedStubs()
        if landed.stubs + landed.stale > 0 { NewsFeedTrace.log("jump landed on \(landed.stubs) stub rows and \(landed.stale) stale rows, attempt \(attempt)") }
        let unrendered = feed.renderUnrenderedVisibleRows()
        if unrendered > 0 { NewsFeedTrace.log("jump landed on \(unrendered) unrendered rows, attempt \(attempt)") }
        let missing = feed.unrealizedVisibleRows()
        guard missing > 0 else { return }
        NewsFeedTrace.log("jump landed on \(missing) unrealized rows, attempt \(attempt)")
        feed.republishRows()
        view.updateNow()
        guard attempt < 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.ensureLandedRows(attempt: attempt + 1) }
    }


    func clearSearch() {
        selection.set(nil)
        pendingFocus = nil
    }
}

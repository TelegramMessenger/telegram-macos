import Cocoa
import FoundationUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TGUIKit

private final class NewsReadingTicker: NSObject {
    var tick: ((CFTimeInterval) -> Void)?
    private var link: AnyObject?
    private var frames: (() -> Void)?

    var isRunning: Bool {
        link != nil || frames != nil
    }

    func start(on view: LoomView) {
        guard !isRunning else { return }
        if #available(macOS 14.0, *) {
            let created = view.displayLink(target: self, selector: #selector(fire(_:)))
            created.add(to: .main, forMode: .common)
            link = created
        } else {
            frames = view.loomFrames(maxFps: 0) { [weak self] _ in
                self?.tick?(CACurrentMediaTime() + 1.0 / 60.0)
            }
        }
    }

    @available(macOS 14.0, *)
    @objc private func fire(_ link: CADisplayLink) {
        tick?(link.targetTimestamp)
    }

    func stop() {
        if #available(macOS 14.0, *), let created = link as? CADisplayLink {
            created.invalidate()
        }
        link = nil
        frames?()
        frames = nil
    }
}

final class NewsReaderLoomLibrary {
    private static let maximumWidth: CGFloat = 600
    private static let slideDuration: CFTimeInterval = 0.37
    private static let cacheLimitPerPage = 400
    private static let jumpDuration: Double = 0.22
    private static let jumpHold: Double = 0.24
    private static let jumpGuard: CFTimeInterval = 0.05
    private static let landingHoldDuration: Double = 1.5
    private static let bandMargin: CGFloat = 60
    private static let landingInset: CGFloat = 12
    private static let latestDuration: Double = 0.4
    private static let presentationLead: Double = 0.5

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

    private struct Warm {
        let page: Int
        let anchor: String?
    }

    private enum PendingJump {
        case channel(PeerId)
        case post(String)
    }

    private struct Landing {
        let target: NewsRow
        let top: CGFloat
    }

    private struct JumpMotion {
        let target: NewsRow
        let from: CGFloat
        let to: CGFloat
        let start: CFTimeInterval
        let duration: Double
    }

    private final class Front {
        var page = 0
    }

    private final class WarmBasis {
        var mode: [Int: NewsDisplayMode] = [:]
        var appearance: [Int: Appearance] = [:]
        var pending: [Int: Int] = [:]
    }

    private static let shadowBudget: CFTimeInterval = 0.006
    private static let shadowPause: Double = 0.03
    private static let shadowBackoff: Double = 1
    private static let shadowSettle: Double = 0.25

    private static let contentInset: CGFloat = 2
    private let surface = NewsLoomSurface(maximumWidth: NewsReaderLoomLibrary.maximumWidth + 40 - NewsReaderLoomLibrary.contentInset * 2, contentInset: NewsReaderLoomLibrary.contentInset)
    private let pages: [NewsListLoomLibrary.Page]
    private let front: Front
    private let feeds: NewsHomeFeeds
    private let updates = MetaDisposable()
    private let preparedInbox = Atomic<[[Prepared]]>(value: [])
    private let firstPrepared = DispatchSemaphore(value: 0)
    private let firstPreparedSignalled = Atomic<Bool>(value: false)
    private static let restoreLandingWait: Double = 0.04
    private let selection = ValuePromise<Selection?>(nil, ignoreRepeated: true)
    private var readingValue: Value = .null
    private var pendingReading: Value?
    private var swallowsMomentum = false
    private var momentumActive = false
    private var readingFlush: CFRunLoopObserver?
    private static let readingFlushOrder: CFIndex = 900_000
    private var publishedOffset: CGFloat?
    var reading: NewsReadingChannel?
    private let prepareRequests = ValuePromise<Int>(0, ignoreRepeated: true)
    private var prepareRequestCount = 0
    private let generation: Atomic<Int>
    private let visibleIdentities = Atomic<Set<String>>(value: [])
    private let firstVisible = Atomic<String?>(value: nil)
    private let readingIdentity = Atomic<String?>(value: nil)
    private let shadowTimer = MetaDisposable()
    private var shadowDue: CFTimeInterval = .infinity
    private var shadowRunning = false
    private(set) var lastShadow: NewsReaderShadow?
    private var modeTapAt: CFTimeInterval?
    private let modeTapTime = Atomic<CFTimeInterval>(value: 0)
    private var switchReturn: SwitchReturn?
    private let warm = Atomic<Warm?>(value: nil)
    private let pageAnchors = Atomic<[Int: String]>(value: [:])
    private let readingTicker = NewsReadingTicker()
    private var visualSample: (offset: CGFloat, time: CFTimeInterval)?
    private var glideFollowing = false
    private let preparers: [NewsReaderPreparer]
    private var jumpUntil: CFTimeInterval = 0
    private var channelJumpPeer: PeerId?
    private var pendingJump: PendingJump?
    private var landing: Landing?
    private var jumpSerial = 0
    private var jumpMotion: JumpMotion?
    private var jumpGestureBegan = false
    private let jumpTicker = NewsReadingTicker()
    private var readingHold: (anchor: CGFloat, shift: CGFloat)?
    private var pageHolds: [Int: (anchor: CGFloat, shift: CGFloat)] = [:]
    private let jumpTimer = MetaDisposable()
    private let landingRelease = MetaDisposable()
    private(set) var lastJumpBuild: (rows: Int, ms: Double)?
    private var warmRequested = false
    private var warmResults: [Prepared] = []
    private var warmDrainScheduled = false
    private var warming = false
    private var pendingRows = 0
    private var continues = false
    private let slideTimer = MetaDisposable()
    private var slideUntil: CFTimeInterval = 0
    private var publishedPage = 0
    private let size = Atomic(value: NSSize(width: NewsReaderLoomLibrary.maximumWidth, height: 0))
    private var sequence = 0
    private var pendingFocus: Int?
    private var pendingFocusUntil: CFTimeInterval = 0
    private static let focusWindow: CFTimeInterval = 2
    private static let switchReturnReach: CGFloat = 0.25
    private var shownFeed: Int?
    private var deferred: [[NewsFeedUpdate]] = [[], []]
    var headerActions: NewsHomeLoomLibrary.Actions?
    private let createdAt = CACurrentMediaTime()
    private var tracedFirstRows = false
    private var latestSelection: Selection?
    private weak var model: NewsFeedModel?
    private weak var screen: LoomScreenController?
    private var frameObserver: NSObjectProtocol?

    private var frontPage: NewsListLoomLibrary.Page {
        pages[front.page]
    }

    private var isSliding: Bool {
        CACurrentMediaTime() < slideUntil
    }

    static func rowWidth(paneWidth: CGFloat) -> CGFloat {
        return max(0, min(paneWidth, maximumWidth + 40) - 4)
    }

    private var restoredState: [String: Value] = [:]
    private var restoredReading: Value = .null

    init(model: NewsFeedModel, arguments: NewsArguments, rowWidth: CGFloat? = nil, restoring: NewsReaderSnapshot? = nil) {
        let context = model.context
        let pages = [NewsListLoomLibrary.Page(tab: 0, surface: surface), NewsListLoomLibrary.Page(tab: 1, surface: surface)]
        let front = Front()
        let generation = restoring?.rows?.generation ?? Atomic<Int>(value: 0)
        let makeRow: (NewsEntry, NSSize) -> NewsRow = { entry, size in entry.row(arguments, initialSize: size) }
        let preparers = restoring?.rows?.preparers ?? [NewsReaderPreparer(generation: generation, cacheLimit: NewsReaderLoomLibrary.cacheLimitPerPage, makeRow: makeRow), NewsReaderPreparer(generation: generation, cacheLimit: NewsReaderLoomLibrary.cacheLimitPerPage, makeRow: makeRow)]
        if restoring?.rows != nil {
            newsReaderQueue.async {
                for preparer in preparers {
                    preparer.forgetShown()
                }
            }
        }
        self.pages = pages
        self.front = front
        self.generation = generation
        self.preparers = preparers
        self.model = model
        let images = NewsRowImages(fallback: model.avatars)
        self.feeds = NewsHomeFeeds(context: context, arguments: arguments, surface: surface, pages: pages, avatars: model.avatars, images: images, isActive: { [front] tab in front.page == tab })
        for page in pages {
            page.feed.rows.share(avatars: model.avatars, images: images)
            page.feed.rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        }
        feeds.openPost = { [weak self] scope, item in
            guard let self else { return true }
            let rows = self.pages.indices.contains(scope) ? self.pages[scope].feed.rows : self.frontPage.feed.rows
            if rows.suppressesOpenAfterMenu {
                return true
            }
            if item.isExpanded, item.expandedLayout?.hasMore == true {
                item.open()
            } else if let event = NSApp.currentEvent, let window = event.window, event.type == .leftMouseUp || event.type == .leftMouseDown,
                      rows.openLink(atWindowPoint: event.locationInWindow, in: window) {
                return true
            } else {
                item.arguments.open(item.post)
            }
            return true
        }
        feeds.onNewPosts = { [weak self, weak model] tab in
            guard let self else { return }
            if self.shownFeed == 1 {
                model?.beginAddedJump()
            }
            let page = self.pages.indices.contains(tab) ? self.pages[tab] : self.frontPage
            if page === self.frontPage {
                self.scrollToLatest(page)
            } else {
                page.feed.scrollToTop(animated: true)
            }
        }
        for page in pages {
            model.pullToRefresh?.attach(page, baseInset: 0)
            page.feed.setEdgeHandler { [weak self, weak model, weak page] edge in
                guard let self, let page, page === self.frontPage, self.surface.view?.window != nil, let model, self.shownFeed == model.currentPage else { return }
                if self.pendingRows > 0, edge == .bottom {
                    return
                }
                switch (model.currentPage, edge) {
                case (0, .bottom):
                    model.loadMoreForYou()
                case (1, .bottom):
                    model.addedFeed?.loadOlder()
                case (1, .top):
                    model.addedFeed?.loadNewer()
                default:
                    break
                }
            }
            page.feed.addLiveScroll(started: { [weak self] in
                self?.pendingFocus = nil
            }, ended: { [weak self, weak page] in
                guard let self, let page, page === self.frontPage, !self.isJumping, !page.feed.isRestoring else { return }
                self.noteReading()
                self.scheduleShadow(after: NewsReaderLoomLibrary.shadowSettle)
            })
            page.feed.addScroll { [weak self, weak model, weak page] in
                guard let self, let page, page === self.frontPage, !self.isJumping, !page.feed.isRestoring else { return }
                self.noteVisible()
                self.noteReading()
                guard self.surface.view?.window != nil, let model, self.shownFeed == model.currentPage else { return }
                model.trackAddedReading(activity: true)
                model.updatePill(animated: true)
            }
        }
        model.readerBackPane = pages[1]
        for (index, page) in pages.enumerated() {
            page.feed.onTeardown = { [preparers] in
                newsReaderQueue.async {
                    preparers[index].dropCachedRows()
                }
            }
        }

        var pendingRestore: [Int: String] = [:]
        if let restoring {
            front.page = restoring.front
            restoredReading = restoring.reading
            publishedPage = restoring.front
            shownFeed = restoring.feed
            restoredState = ["feed": .int(restoring.feed), "feedPage": .int(restoring.front), "shownPage": .int(restoring.front)]
            if let mode = restoring.mode {
                restoredState["mode"] = mode
            }
            for (index, page) in pages.enumerated() where index < restoring.pages.count {
                guard let snapshot = restoring.pages[index] else { continue }
                page.feed.restore(snapshot)
                if index == restoring.front {
                    page.feed.restoreReading = restoring.readingAnchor
                }
                if index < restoring.pills.count, let pill = restoring.pills[index] {
                    page.updatePill(unreadAbove: pill, animated: false)
                }
                pendingRestore[index] = snapshot.topIdentity ?? ""
            }
            model.readerPane = pages[restoring.front]
            model.readerBackPane = pages[1 - restoring.front]
            model.readerPage = restoring.feed
        }
        let restores = Atomic<[Int: String]>(value: pendingRestore)

        if let rowWidth {
            _ = self.size.swap(NSSize(width: rowWidth, height: 0))
        }
        if let restoring, restoring.size.width > 0 {
            _ = self.size.swap(restoring.size)
        }
        let size = self.size
        let visibleIdentities = self.visibleIdentities
        let firstVisible = self.firstVisible
        let readingIdentity = self.readingIdentity
        let warm = self.warm
        let pageAnchors = self.pageAnchors
        let basis = WarmBasis()
        let inbox = preparedInbox
        let modeTapTime = self.modeTapTime
        let firstPrepared = self.firstPrepared
        let firstPreparedSignalled = self.firstPreparedSignalled
        let signal = combineLatest(queue: newsReaderQueue, model.statePromise.get(), selection.get(), appearanceSignal, prepareRequests.get())
        |> map { state, selection, appearance, _ -> [Prepared] in
            let prepareStarted = CACurrentMediaTime()
            let entries: [NewsEntry]
            let feed: Int
            let current = state.tab == .added ? 1 : 0
            if state.searchVisible, let posts = selection?.searchPosts {
                feed = 2
                entries = posts.enumerated().map { index, source in
                    var post = source
                    post.displayMode = state.readerMode
                    post.locksDisplayMode = true
                    post.isTextExpanded = state.expandedText.contains(post.identity)
                    post.animatesPresentation = false
                    return .post(index: index, post: post, isActive: false, hidesSeparator: false, feedback: nil)
                }
            } else {
                feed = current
                entries = newsEntries(state, tab: state.tab, reader: true)
            }
            var priority = NewsReaderPriority()
            let restoreAnchor = feed == current ? restores.with { $0[current] } : nil
            priority.anchor = restoreAnchor.flatMap { $0.isEmpty ? nil : $0 } ?? selection?.identity
            priority.restoresAll = restoreAnchor != nil
            priority.near = firstVisible.with { $0 }
            priority.identities = visibleIdentities.with { $0 }
            let band = NewsReaderBand(anchor: readingIdentity.with { $0 } ?? priority.near, visible: priority.identities, screen: size.with { $0 }.height)
            let elapsed = { String(format: "%.1f", (CACurrentMediaTime() - prepareStarted) * 1000) }
            guard let prepared = preparers[current].prepare(entries, appearance: appearance, feed: feed, priority: priority, band: band, initialSize: size.with { $0 }) else {
                NewsFeedTrace.log("reader prepare mode \(state.readerMode) superseded after \(elapsed()) ms")
                return []
            }
            if restoreAnchor != nil {
                _ = restores.modify { var pending = $0; pending[current] = nil; return pending }
            }
            basis.mode[current] = state.readerMode
            basis.appearance[current] = appearance
            basis.pending[current] = prepared.pending
            NewsFeedTrace.log("reader prepare page \(current) mode \(state.readerMode)\(prepared.switchesMode ? String(format: " switch waited %.1f ms", (prepareStarted - modeTapTime.with { $0 }) * 1000) : "") updated \(prepared.update.updated.count) inserted \(prepared.update.inserted.count) deleted \(prepared.update.deleted.count) created \(prepared.created) reused \(prepared.reused) pending \(prepared.pending)\(prepared.windowed ? " window" : "")\(prepared.background.isEmpty ? "" : " background \(prepared.background.count)") \(elapsed()) ms")
            var results = [Prepared(prepared: prepared, page: current, warm: false, selection: selection, mode: state.readerMode)]
            let other = 1 - current
            let requested = warm.with { $0 }.flatMap { $0.page == other ? $0 : nil }
            let staleMode = basis.mode[other].map { $0 != state.readerMode } == true
            let staleAppearance = basis.appearance[other].map { !$0.isValueEqual(to: appearance) } == true
            let unfinished = (basis.pending[other] ?? 0) > 0
            guard !prepared.switchesMode, requested != nil || staleMode || staleAppearance || unfinished else {
                return results
            }
            let warmReason = requested != nil ? "requested" : staleMode ? "mode" : staleAppearance ? "appearance" : "unfinished"
            var warmPriority = NewsReaderPriority()
            let saved = pageAnchors.with { $0[other] }
            let warmRestore = restores.with { $0[other] }
            warmPriority.anchor = warmRestore.flatMap { $0.isEmpty ? nil : $0 } ?? requested?.anchor ?? saved
            warmPriority.restoresAll = warmRestore != nil
            warmPriority.near = saved ?? requested?.anchor
            let warmStarted = CACurrentMediaTime()
            let otherEntries = newsEntries(state, tab: other == 1 ? .added : .recommended, reader: true)
            let warmBand = NewsReaderBand(anchor: warmPriority.near, visible: [], screen: size.with { $0 }.height)
            guard let warmed = preparers[other].prepare(otherEntries, appearance: appearance, feed: other, priority: warmPriority, band: warmBand, initialSize: size.with { $0 }) else {
                return results
            }
            if warmRestore != nil {
                _ = restores.modify { var pending = $0; pending[other] = nil; return pending }
            }
            basis.mode[other] = state.readerMode
            basis.appearance[other] = appearance
            basis.pending[other] = warmed.pending
            NewsFeedTrace.log("reader warm page \(other) for \(warmReason) updated \(warmed.update.updated.count) inserted \(warmed.update.inserted.count) deleted \(warmed.update.deleted.count) created \(warmed.created) pending \(warmed.pending) \(String(format: "%.1f", (CACurrentMediaTime() - warmStarted) * 1000)) ms")
            results.append(Prepared(prepared: warmed, page: other, warm: true, selection: nil, mode: state.readerMode, reason: warmReason))
            return results
        }
        |> map { results -> Void in
            _ = inbox.modify { $0 + [results] }
            if !results.isEmpty, !firstPreparedSignalled.swap(true) {
                firstPrepared.signal()
            }
        }
        |> deliverOnMainQueue
        updates.set(signal.startStrict(next: { [weak self] _ in
            self?.drainPrepared()
        }))
        model.readerPullImpact = { [weak self, weak model] _ in
            guard let self else { return }
            newsLensIn(self.frontPage.feed, stableIds: self.mergeDeferred(self.front.page))
            model?.updatePill(animated: true)
            self.focusPendingSelection()
        }
    }

    private func drainPrepared() {
        for results in preparedInbox.swap([]) {
            let currentPage = model?.currentPage
            for result in results {
                let stale = !result.warm && result.prepared.feed != 2 && currentPage.map { result.page != $0 } == true
                if stale {
                    NewsFeedTrace.log("reader prepare page \(result.page) landed after the tab moved to \(currentPage ?? -1), merged in the background")
                }
                if result.warm || stale {
                    warmResults.append(result)
                    scheduleWarmDrain()
                } else {
                    applyFront(result)
                }
            }
        }
    }

    private static func hasChanges(_ transition: NewsFeedUpdate) -> Bool {
        return !(transition.deleted.isEmpty && transition.inserted.isEmpty && transition.updated.isEmpty)
    }

    private func noteMerged(_ result: Prepared) {
        let preparer = preparers[result.page]
        let mode = result.mode
        newsReaderQueue.async {
            preparer.noteMerged(mode)
        }
    }

    private func applyFront(_ result: Prepared) {
        let index = result.page
        drainWarm(page: index)
        let page = pages[index]
        let prepared = result.prepared
        let transition = prepared.update
        let feed = prepared.feed
        let mergeStarted = CACurrentMediaTime()
        let wasRestoring = page.feed.isRestoring
        pendingRows = prepared.pending
        defer {
            if index == self.front.page, !page.feed.isRestoring {
                if wasRestoring {
                    self.publishCurrentReading()
                } else {
                    self.republishMovedReading()
                }
            }
            NewsFeedTrace.log("reader merge page \(index) mode \(result.mode)\(prepared.switchesMode ? " switch" : "") pending \(prepared.pending) \(String(format: "%.1f", (CACurrentMediaTime() - mergeStarted) * 1000)) ms\(self.modeTapAt.map { String(format: " since tap %.1f ms", (CACurrentMediaTime() - $0) * 1000) } ?? "")")
            if prepared.switchesMode {
                self.modeTapAt = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + NewsMorphMotion.modeDuration + NewsReaderLoomLibrary.shadowSettle) { [weak self] in
                    self?.requestFullPrepare()
                }
            }
            self.noteMerged(result)
            if index == self.front.page, !self.isSliding, !prepared.switchesMode {
                self.noteVisible()
            }
            if prepared.pending > 0 {
                self.continuePreparing()
            }
            self.scheduleShadow(after: NewsReaderLoomLibrary.shadowSettle)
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
        if switching {
            if !deferred[index].isEmpty {
                _ = mergeDeferred(index)
            }
            swapReadingHold(to: index)
            noteHidden(front.page)
            front.page = index
            noteVisible()
            announceFront()
        }
        shownFeed = feed
        screen?.set("feed", .int(feed))
        if slides {
            beginSlide()
        }
        if isSliding, !wasEmpty {
            if NewsReaderLoomLibrary.hasChanges(transition) {
                deferred[index].append(transition)
            }
        } else {
            _ = mergeDeferred(index)
            let rows = page.feed.rows
            if !prepared.background.isEmpty {
                rows.quietRows.formUnion(prepared.background)
            }
            if prepared.switchesMode, !switching, page.feed.count > 0 {
                switchMode(page, transition: transition, to: result.mode)
            } else if NewsReaderLoomLibrary.hasChanges(transition) {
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
            NewsFeedTrace.log("reader first rows \(page.feed.count) after \(String(format: "%.1f", (CACurrentMediaTime() - createdAt) * 1000)) ms")
        }
        if let model {
            model.readerPane = page
            model.readerBackPane = pages[1 - index]
            model.readerPage = feed
            if prepared.switchesMode {
                DispatchQueue.main.async { [weak model] in
                    guard let model else { return }
                    if feed == model.currentPage {
                        model.trackAddedReading()
                    }
                    model.updatePill(animated: true)
                }
            } else {
                if feed == model.currentPage {
                    model.trackAddedReading()
                }
                model.updatePill(animated: true)
            }
        }
        if !isSliding {
            focusPendingSelection()
        }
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
            guard let self else { return }
            self.warmDrainScheduled = false
            self.drainWarm(page: nil)
        }
    }

    private func drainWarm(page index: Int?) {
        guard !warmResults.isEmpty else { return }
        let ready = warmResults.filter { index == nil || $0.page == index }
        warmResults.removeAll { index == nil || $0.page == index }
        for result in ready {
            applyWarm(result)
        }
    }

    private func applyWarm(_ result: Prepared) {
        let index = result.page
        noteMerged(result)
        let page = pages[index]
        let prepared = result.prepared
        let transition = prepared.update
        let wasEmpty = page.feed.count == 0 && !page.feed.isRestoring
        let started = CACurrentMediaTime()
        if isSliding, !wasEmpty {
            if NewsReaderLoomLibrary.hasChanges(transition) {
                deferred[index].append(transition)
            }
        } else if index != front.page, !wasEmpty {
            if NewsReaderLoomLibrary.hasChanges(transition) {
                page.feed.rows.quietRows.formUnion(prepared.background)
                deferHidden(transition, page: index)
                NewsFeedTrace.log("reader deferred page \(index) for \(result.reason) updated \(transition.updated.count) inserted \(transition.inserted.count) deleted \(transition.deleted.count)")
            }
        } else {
            _ = mergeDeferred(index)
            if NewsReaderLoomLibrary.hasChanges(transition) {
                if !prepared.background.isEmpty {
                    page.feed.rows.quietRows.formUnion(prepared.background)
                }
                page.merge(transition)
            }
        }
        NewsFeedTrace.log("reader warm merge page \(index) pending \(prepared.pending) \(String(format: "%.1f", (CACurrentMediaTime() - started) * 1000)) ms")
        let request = warm.with { $0 }
        if wasEmpty, request?.page == index, let anchor = request?.anchor, let item = page.feed.item(stableId: anchor), let key = page.feed.rows.key(of: item) {
            page.feed.noteProgrammaticScroll("warm focus")
            _ = screen?.handle("focusPost", [.int(key)])
        }
        if prepared.pending > 0 {
            continueWarming()
        } else {
            _ = warm.modify { $0?.page == index ? nil : $0 }
        }
    }

    private func continueWarming() {
        guard !warming else { return }
        warming = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.warming = false
            self.requestFullPrepare()
        }
    }

    private func beginSlide() {
        guard !NewsMorphMotion.reducesMotion else { return }
        slideUntil = CACurrentMediaTime() + NewsReaderLoomLibrary.slideDuration
        slideTimer.set((Signal<Void, NoError>.single(Void()) |> delay(NewsReaderLoomLibrary.slideDuration, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.slideEnded()
        }))
    }

    private func slideEnded() {
        guard !isSliding else { return }
        if !deferred[front.page].isEmpty {
            _ = mergeDeferred(front.page)
        }
        syncPrepareSize()
        noteVisible()
        noteReading()
        if let model, shownFeed == model.currentPage {
            model.trackAddedReading()
        }
        model?.updatePill(animated: false)
        focusPendingSelection()
    }

    private func deferHidden(_ transition: NewsFeedUpdate, page index: Int) {
        guard transition.deleted.isEmpty, transition.inserted.isEmpty, let last = deferred[index].last, last.deleted.isEmpty, last.inserted.isEmpty else {
            deferred[index].append(transition)
            return
        }
        var updated: [Int: NewsRow] = [:]
        for (position, row) in last.updated {
            updated[position] = row
        }
        for (position, row) in transition.updated {
            updated[position] = row
        }
        deferred[index][deferred[index].count - 1] = NewsFeedUpdate(deleted: [], inserted: [], updated: updated.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }, scroll: last.scroll)
    }

    private func mergeDeferred(_ index: Int) -> [AnyHashable] {
        let transitions = deferred[index]
        deferred[index] = []
        var fresh: [AnyHashable] = []
        for transition in transitions {
            for (_, item) in transition.inserted where item is NewsPostRowItem {
                fresh.append(item.stableId)
            }
        }
        let feed = pages[index].feed
        let held = index == front.page ? readingHold != nil : pageHolds[index] != nil
        let line = held ? nil : feed.contentInsets.top + max(0, feed.frame.height - feed.contentInsets.top) / 3
        feed.mergeKeepingTop(transitions.map { NewsFeedUpdate(deleted: $0.deleted, inserted: $0.inserted, updated: $0.updated, scroll: .keep) }, line: line)
        return fresh
    }

    private func focusPendingSelection() {
        let page = frontPage
        if pendingFocus != nil, CACurrentMediaTime() > pendingFocusUntil {
            NewsFeedTrace.log("reader selection focus expired")
            pendingFocus = nil
        }
        guard let selection = latestSelection, pendingFocus == selection.sequence, let item = page.feed.item(stableId: selection.identity) else { return }
        page.feed.noteProgrammaticScroll("selection focus")
        if let key = page.feed.rows.key(of: item), screen?.handle("focusPost", [.int(key)]) == true {
            NewsFeedTrace.log("reader focus selection key \(key) after \(String(format: "%.2f", CACurrentMediaTime() - (pendingFocusUntil - NewsReaderLoomLibrary.focusWindow))) s")
            pendingFocus = nil
            page.feed.republishRows()
        }
    }

    private var isJumping: Bool {
        CACurrentMediaTime() < jumpUntil
    }

    private func firstPostIdentity(_ feed: NewsFeedList) -> String? {
        var first: String?
        feed.enumerateVisibleItems(with: { item in
            if let post = item as? NewsPostRowItem {
                first = post.post.identity
            } else if let panel = item as? NewsPostFeedbackRowItem {
                first = panel.post.identity
            }
            return first == nil
        })
        return first
    }

    private func noteHidden(_ index: Int) {
        let identity = firstPostIdentity(pages[index].feed)
        _ = pageAnchors.modify { current in
            var anchors = current
            anchors[index] = identity
            return anchors
        }
    }

    private func noteVisible() {
        let feed = frontPage.feed
        var identities = Set<String>()
        feed.enumerateVisibleItems(inset: feed.frame.height / 2, with: { item in
            if let post = item as? NewsPostRowItem {
                identities.insert(post.post.identity)
            } else if let panel = item as? NewsPostFeedbackRowItem {
                identities.insert(panel.post.identity)
            }
            return true
        })
        _ = visibleIdentities.swap(identities)
        _ = firstVisible.swap(firstPostIdentity(feed))
        _ = readingIdentity.swap(readingPostRow(probe: readingProbe())?.feedPost?.identity)
    }

    private func supersedePrepares() {
        _ = generation.modify { $0 + 1 }
    }

    private func continuePreparing() {
        guard !continues else { return }
        continues = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.continues = false
            guard self.pendingRows > 0 else { return }
            self.requestFullPrepare()
        }
    }

    private func requestFullPrepare() {
        prepareRequestCount += 1
        prepareRequests.set(prepareRequestCount)
    }

    private struct SwitchReturn {
        let page: Int
        let mode: NewsDisplayMode
        let anchor: NewsFeedModeAnchor?
        let top: CGFloat?
        let jump: Int
    }

    private func swallowsWheel(_ event: NSEvent) -> Bool {
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            swallowsMomentum = false
            momentumActive = false
            return false
        }
        let momentum = !event.momentumPhase.isEmpty
        let ending = event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled)
        momentumActive = momentum && !ending
        guard momentum, swallowsMomentum else { return false }
        if ending {
            swallowsMomentum = false
        }
        return true
    }

    private func stopMomentum(_ feed: NewsFeedList) {
        watchReaderWheel()
        swallowsMomentum = momentumActive
        if let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId) {
            view.scrollByUser(scroll, by: 0)
        }
    }

    private func switchMode(_ page: NewsListLoomLibrary.Page, transition: NewsFeedUpdate, to mode: NewsDisplayMode) {
        let feed = page.feed
        var anchor: NewsFeedModeAnchor?
        pendingFocus = nil
        stopMomentum(feed)
        let model = feed.documentOffset.y + feed.contentInsets.top
        var keepsJumpHold = false
        if let back = switchReturn, back.page == front.page, back.mode == mode, back.jump == jumpSerial, let original = back.anchor, let top = back.top,
           let now = feed.screenTop(stableId: original.stableId), abs(now - top) < feed.frame.height * NewsReaderLoomLibrary.switchReturnReach {
            anchor = original.moved(by: now - top)
        } else if isJumping, let landing {
            jumpTimer.set(nil)
            jumpUntil = 0
            self.landing = nil
            stopJumpMotion()
            anchor = NewsFeedModeAnchor(stableId: landing.target.stableId, screenTop: landing.top, line: landing.top, fraction: 0)
            keepsJumpHold = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.frontPage === page else { return }
                newsLandingMark(feed, stableId: landing.target.stableId)
            }
        } else {
            let shown = readingScrollOffset(feed, at: nil).offset
            let jumpHeld = readingHold != nil
            let shift = jumpHeld ? readingHoldShift(at: shown) : 0
            if model > 0.5, let row = readingPostRow(probe: shown + readingLine(at: shown) + shift),
               let found = feed.modeAnchor(stableId: row.stableId, line: feed.contentInsets.top + readingLine(at: shown) + shift, shown: shown - model, keepsTop: true), let top = found.screenTop {
                anchor = NewsFeedModeAnchor(stableId: found.stableId, screenTop: max(top, feed.contentInsets.top), line: found.line, fraction: found.fraction)
            }
            keepsJumpHold = jumpHeld
        }
        stopReadingFrames()
        endGlideFollow()
        let returnTop = anchor.flatMap { feed.screenTop(stableId: $0.stableId) }
        feed.switchMode(transition, anchor: anchor)
        let back = anchor.map { NewsFeedModeAnchor(stableId: $0.stableId, screenTop: returnTop ?? $0.screenTop, line: $0.line, fraction: $0.fraction) }
        switchReturn = SwitchReturn(page: front.page, mode: mode == .compact ? .expanded : .compact, anchor: back, top: anchor.flatMap { feed.screenTop(stableId: $0.stableId) }, jump: jumpSerial)
        if keepsJumpHold, let anchor, let row = feed.item(stableId: anchor.stableId) {
            holdReading(on: feed.rectOf(item: row), at: feed.documentOffset.y + feed.contentInsets.top)
        } else if let anchor, let row = feed.item(stableId: anchor.stableId) {
            let rect = feed.rectOf(item: row)
            let offset = feed.documentOffset.y + feed.contentInsets.top
            let natural = offset + readingLine(at: offset)
            readingHold = rect.height > 0 && (natural < rect.minY || natural >= rect.maxY) ? (offset, rect.minY + 1 - natural) : nil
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
        let due = CACurrentMediaTime() + wait
        guard due < shadowDue else { return }
        shadowDue = due
        shadowTimer.set((Signal<Void, NoError>.single(Void()) |> delay(wait, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            guard let self else { return }
            self.shadowDue = .infinity
            self.runShadow()
        }))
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
            let shadow = preparer.prepareOtherMode(band: band, budget: NewsReaderLoomLibrary.shadowBudget, initialSize: size)
            DispatchQueue.main.async {
                guard let self else { return }
                self.shadowRunning = false
                self.lastShadow = shadow
                self.pages[page].feed.otherMode = shadow
                if shadow.measured > 0 || shadow.pending > 0 {
                    NewsFeedTrace.log(String(format: "reader shadow measured %d pending %d rows %d payloads %d %.1f ms", shadow.measured, shadow.pending, shadow.rows, shadow.payloads, shadow.ms))
                }
                if shadow.pending > 0 {
                    self.scheduleShadow(after: shadow.measured > 0 ? NewsReaderLoomLibrary.shadowPause : NewsReaderLoomLibrary.shadowBackoff)
                }
            }
        }
    }

    func makeScreen(context: any AccountContextProtocol) -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let libraries = LoomTelegramLibraries.registry()
        feeds.register(into: libraries)
        registerHeader(into: libraries)
        let state: [String: Value] = restoredState.merging(["columnWidth": .double(Double(Self.maximumWidth)), "contentInset": .double(Double(Self.contentInset))]) { $1 }
        guard let screen = LoomScreens.make(.bundled(id: "news.reader", bundle: .module), environment: environment, account: context, state: state, libraries: libraries, media: feeds.media, layers: NewsRefreshDropMedia.layers, images: feeds.imageSource, hostTextRegistry: feeds.hostText, aboveNativesInScrolls: true) as? LoomScreenController else { return nil }
        screen.bar = .init(height: 0)
        self.screen = screen
        return screen
    }

    private func registerHeader(into libraries: LoomLibraries) {
        libraries.implementAction("newsHome.selectTab") { [weak self] args, _ in
            guard let self, let index = args.first?.asInt, index == 0 || index == 1 else { return }
            if index != self.front.page, self.shownFeed != 2, self.pages[index].feed.count > 0 {
                if !self.deferred[index].isEmpty {
                    _ = self.mergeDeferred(index)
                }
                self.swapReadingHold(to: index)
                self.noteHidden(self.front.page)
                self.front.page = index
                self.noteVisible()
                self.announceFront()
                self.beginSlide()
            }
            self.supersedePrepares()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { [weak self] in
                self?.headerActions?.selectTab(index)
            }
        }
        libraries.implementAction("newsHome.setMode") { [weak self] args, _ in
            guard let self, let raw = args.first?.asInt, let mode = NewsDisplayMode(rawValue: raw) else { return }
            self.modeTapAt = CACurrentMediaTime()
            _ = self.modeTapTime.swap(CACurrentMediaTime())
            NewsFeedTrace.log("reader mode tap \(mode) rows \(self.frontPage.feed.count) shadow \(self.lastShadow.map { "\($0.rows) rows \($0.pending) pending" } ?? "none")")
            self.headerActions?.setMode(mode)
        }
        libraries.implementAction("newsHome.prepareMode") { [weak self] _, _ in
            self?.scheduleShadow(after: 0)
        }
        libraries.implementAction("newsHome.search") { [weak self] args, _ in
            self?.headerActions?.search(args.first?.text ?? "")
        }
        libraries.implementAction("newsHome.searchState") { [weak self] args, _ in
            self?.headerActions?.searchState(args.first?.isTruthy ?? false, args.count > 1 && args[1].isTruthy)
        }
        libraries.implementAction("newsHome.searchResponder") { [weak self] args, _ in
            self?.headerActions?.searchResponder(args.first?.isTruthy ?? false)
        }
    }

    func setQuery(_ query: String) {
        guard screen?.currentState["query"]?.text != query else { return }
        screen?.set("query", .string(query))
    }

    var rowsWidth: CGFloat {
        frontPage.feed.frame.width
    }

    func prewarmView() {
        screen?.loomView?.updateNow()
        attach()
    }

    func snapshot() -> NewsReaderSnapshot? {
        guard shownFeed != 2, !isSliding else { return nil }
        let feed = frontPage.feed
        let offset = feed.documentOffset.y + feed.contentInsets.top
        let jumpHeld = readingHold != nil
        let shift = jumpHeld ? readingHoldShift(at: offset) : 0
        let anchor = readingPostRow(probe: offset + readingLine(at: offset) + shift).flatMap { row in
            feed.modeAnchor(stableId: row.stableId, line: feed.contentInsets.top + readingLine(at: offset) + shift, keepsTop: jumpHeld)
        }
        let snapshots = pages.map { $0.feed.takeSnapshot(headers: false) }
        var kept = Set<AnyHashable>()
        for snapshot in snapshots.compactMap({ $0 }) {
            for row in snapshot.retained.values {
                kept.insert(row.stableId)
            }
        }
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
            for page in pages {
                page.feed.setDormant(true)
            }
            frontPage.feed.rows.images.purge()
            return
        }
        let front = frontPage
        front.feed.setDormant(false)
        focusPendingSelection()
        scheduleShadow(after: NewsReaderLoomLibrary.shadowSettle)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
            guard let self, front.feed.isDormant == false else { return }
            for page in self.pages where page !== front {
                page.feed.setDormant(false)
            }
        }
    }

    func attach() {
        guard frameObserver == nil, let view = screen?.loomView else { return }
        view.imageReleaseDelay = NewsRowImages.hiddenReleaseDelay
        feeds.attach(view: view)
        for page in pages {
            page.feed.placeRestored()
        }
        viewResized()
        if pages.contains(where: { $0.feed.isRestoring }), preparedInbox.with({ $0.isEmpty }) {
            let waited = CACurrentMediaTime()
            let landed = firstPrepared.wait(timeout: .now() + NewsReaderLoomLibrary.restoreLandingWait) == .success
            NewsFeedTrace.log("reader restore waited \(String(format: "%.1f", (CACurrentMediaTime() - waited) * 1000)) ms for the first rows, \(landed ? "landed" : "timed out")")
        }
        drainPrepared()
        for page in pages {
            page.feed.republishRows()
        }
        syncPrepareSize()
        publishCurrentReading()
        view.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
            self?.viewResized()
        }
    }

    private func viewResized() {
        let current = frontPage.feed.frame.size
        if current.width > 0 {
            _ = size.swap(current)
        }
        feeds.viewResized()
    }

    private func syncPrepareSize() {
        let current = frontPage.feed.frame.size
        if current.width > 0, size.with({ $0 }) != current {
            _ = size.swap(current)
        }
    }

    func select(_ post: NewsPost, searchPosts: [NewsPost]?) {
        readingHold = nil
        sequence += 1
        pendingFocus = sequence
        pendingFocusUntil = CACurrentMediaTime() + NewsReaderLoomLibrary.focusWindow
        selection.set(Selection(sequence: sequence, identity: post.identity, searchPosts: searchPosts))
    }

    private func readingScrollOffset(_ feed: NewsFeedList, at target: CFTimeInterval?) -> (offset: CGFloat, residual: Bool) {
        let model = feed.documentOffset.y + feed.contentInsets.top
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), let content = view.scrollContentLayers(of: scroll).first,
              content.animationKeys()?.isEmpty == false, let presented = content.presentation() else {
            visualSample = (model, CACurrentMediaTime())
            return (model, false)
        }
        let visual = model + (-presented.position.y - scroll.scrollOffset.y)
        guard let target else {
            return (visual, true)
        }
        let now = CACurrentMediaTime()
        var offset = visual
        if target > now, let last = visualSample, now - last.time > 0.002, now - last.time < 0.05 {
            let velocity = (visual - last.offset) / CGFloat(now - last.time)
            offset = visual + velocity * CGFloat((target - now) * NewsReaderLoomLibrary.presentationLead)
            if (model - visual) * (model - offset) < 0 {
                offset = model
            }
        }
        visualSample = (visual, now)
        return (offset, true)
    }

    private func readingProbe(scrollOffset: CGFloat? = nil) -> CGFloat {
        let feed = frontPage.feed
        let offset = scrollOffset ?? feed.documentOffset.y + feed.contentInsets.top
        return offset + readingLine(at: offset) + readingHoldShift(at: offset)
    }

    private func readingLine(at offset: CGFloat) -> CGFloat {
        let feed = frontPage.feed
        return min(max(0, feed.frame.height - feed.contentInsets.top) / 3, max(0, offset))
    }

    private func holdReading(on rect: NSRect, at offset: CGFloat) {
        let natural = offset + readingLine(at: offset)
        if rect.height > 0, natural < rect.minY || natural >= rect.maxY {
            readingHold = (offset, rect.minY + 1 - natural)
        } else {
            readingHold = nil
        }
    }

    private func readingHoldShift(at offset: CGFloat) -> CGFloat {
        guard let hold = readingHold else { return 0 }
        let span = abs(hold.shift)
        let travelled = abs(offset - hold.anchor)
        guard span > 0, travelled < span else { return 0 }
        return hold.shift * (1 - travelled / span)
    }

    private func releaseReadingHoldIfPassed() {
        guard let hold = readingHold else { return }
        let feed = frontPage.feed
        if abs(feed.documentOffset.y + feed.contentInsets.top - hold.anchor) >= abs(hold.shift) {
            readingHold = nil
        }
    }

    private func readingIndex(probe: CGFloat? = nil) -> Int? {
        let feed = frontPage.feed
        let probe = probe ?? readingProbe()
        var low = 0
        var high = feed.count
        while low < high {
            let middle = (low + high) / 2
            if feed.rectOf(index: middle).maxY > probe {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low < feed.count ? low : nil
    }

    private static func isPostRow(_ row: NewsRow) -> Bool {
        return row is NewsPostRowItem
    }

    private func readingRecord(post: NewsPost, fraction: Double, jump: Bool) -> Value {
        return .record([
            "identity": .string(post.identity),
            "avatar": .string(LoomPeerAvatars.name(post.peer.id)),
            "fraction": .double(fraction),
            "jump": .bool(jump),
            "page": .int(front.page),
        ])
    }

    private func swapReadingHold(to index: Int) {
        pageHolds[front.page] = readingHold
        readingHold = pageHolds.removeValue(forKey: index)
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
        stopReadingFrames()
        endGlideFollow()
        readingValue = .null
        publishReading(readingAt(scrollOffset: feed.documentOffset.y + feed.contentInsets.top, jump: false))
    }

    private func republishMovedReading() {
        let feed = frontPage.feed
        guard !isJumping, !feed.isRestoring, !readingTicker.isRunning,
              case var .record(record) = readingAt(scrollOffset: feed.documentOffset.y + feed.contentInsets.top, jump: false) else { return }
        if case let .record(current) = readingValue, current["identity"] == record["identity"] {
            return
        }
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
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, NewsReaderLoomLibrary.readingFlushOrder) { [weak self] _, _ in
            self?.readingFlush = nil
            self?.flushReading()
        }
        readingFlush = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func flushReading() {
        guard let value = pendingReading else { return }
        pendingReading = nil
        NewsFeedTrace.section("reading") {
            reading?.publish(value)
            reading?.shown(fullyShownPosts())
        }
    }

    private func fullyShownPosts() -> [String] {
        let feed = frontPage.feed
        let top = feed.documentOffset.y + feed.contentInsets.top
        let bottom = top + max(0, feed.frame.height - feed.contentInsets.top)
        guard bottom > top, var index = readingIndex(probe: top) else { return [] }
        var identities: [String] = []
        while index < feed.allItems.count {
            let item = feed.allItems[index]
            let rect = feed.rectOf(index: index)
            if rect.minY >= bottom {
                break
            }
            if rect.minY >= top, rect.maxY <= bottom, NewsReaderLoomLibrary.isPostRow(item), let identity = item.feedPost?.identity {
                identities.append(identity)
            }
            index += 1
        }
        return identities
    }

    private func readingAt(scrollOffset: CGFloat, jump: Bool) -> Value {
        let feed = frontPage.feed
        let probe = readingProbe(scrollOffset: scrollOffset)
        guard let index = readingIndex(probe: probe), index >= 0, index < feed.allItems.count else { return .null }
        for item in feed.allItems[index...] {
            guard NewsReaderLoomLibrary.isPostRow(item), let post = item.feedPost else { continue }
            let rect = feed.rectOf(item: item)
            let fraction = rect.height > 0 ? Double(min(1, max(0, (probe - rect.minY) / rect.height))) : 0
            return readingRecord(post: post, fraction: fraction, jump: jump)
        }
        return .null
    }

    private func readingPoint(scrollOffset: CGFloat) -> NewsReadingPoint? {
        let feed = frontPage.feed
        let probe = readingProbe(scrollOffset: scrollOffset)
        guard let index = readingIndex(probe: probe), index >= 0, index < feed.allItems.count else { return nil }
        for item in feed.allItems[index...] {
            guard NewsReaderLoomLibrary.isPostRow(item), let post = item.feedPost else { continue }
            let rect = feed.rectOf(item: item)
            let fraction = rect.height > 0 ? Double(min(1, max(0, (probe - rect.minY) / rect.height))) : 0
            return NewsReadingPoint(identity: post.identity, fraction: fraction)
        }
        return nil
    }

    private static let followsGlidePath = ProcessInfo.processInfo.environment["NEWS_READING_GLIDE"] != "0"

    private func attachGlide(_ view: LoomView) {
        guard NewsReaderLoomLibrary.followsGlidePath, view.onGlidePath == nil else { return }
        view.onGlidePath = { [weak self, weak view] element in
            guard let self, let view, self.frontPage.feed.rows.view === view, !self.isJumping,
                  view.scrollElement(id: self.frontPage.feed.scrollId) === element else { return }
            if !self.followGlide() {
                self.noteReading()
            }
        }
    }

    private func followGlide() -> Bool {
        let feed = frontPage.feed
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), let content = view.scrollContentLayers(of: scroll).first,
              let glide = content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation, glide.calculationMode == .discrete,
              let values = glide.values, let keyTimes = glide.keyTimes, !values.isEmpty, keyTimes.count >= values.count, let reading else {
            endGlideFollow()
            return false
        }
        let shift = feed.documentOffset.y + feed.contentInsets.top - scroll.scrollOffset.y
        let points = values.map { value -> NewsReadingPoint? in
            let additive = (value as? NSValue)?.pointValue.y ?? 0
            return readingPoint(scrollOffset: shift - (content.position.y + additive))
        }
        let begin = content.convertTime(glide.beginTime, to: nil)
        stopReadingFrames()
        glideFollowing = reading.glide(points, keyTimes: keyTimes, begin: begin, duration: glide.duration)
        newsJumpNote("\(feed.scrollId) reading glide \(glideFollowing) keys \(values.count)")
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("reading glide \(glideFollowing) keys \(values.count) begin \(String(format: "%.4f", begin - CACurrentMediaTime())) duration \(String(format: "%.3f", glide.duration))")
        }
        return glideFollowing
    }

    private func endGlideFollow() {
        guard glideFollowing else { return }
        glideFollowing = false
        flushReading()
        reading?.endGlide()
        readingValue = .null
    }

    private func glideStep() -> Bool {
        guard glideFollowing else { return false }
        let feed = frontPage.feed
        guard !isJumping, let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId),
              view.scrollContentLayers(of: scroll).first?.animation(forKey: LoomView.glideAnimationKey) != nil else {
            endGlideFollow()
            return false
        }
        flushReading()
        reading?.glideStep(readingAt(scrollOffset: feed.documentOffset.y + feed.contentInsets.top, jump: false))
        return true
    }

    private func noteReading() {
        releaseReadingHoldIfPassed()
        if let view = frontPage.feed.rows.view {
            attachGlide(view)
        }
        if glideStep() {
            return
        }
        let starting = !readingTicker.isRunning
        let reading = readingScrollOffset(frontPage.feed, at: starting ? CACurrentMediaTime() + frameInterval() : nil)
        if reading.residual, !isJumping, let view = frontPage.feed.rows.view {
            if starting {
                publishReading(readingAt(scrollOffset: reading.offset, jump: false))
            }
            readingTicker.tick = { [weak self] target in
                self?.readingFrame(target)
            }
            readingTicker.start(on: view)
            return
        }
        stopReadingFrames()
        publishReading(readingAt(scrollOffset: reading.offset, jump: false))
    }

    private func frameInterval() -> CFTimeInterval {
        if #available(macOS 12.0, *), let rate = frontPage.feed.rows.view?.window?.screen?.maximumFramesPerSecond, rate > 0 {
            return 1.0 / Double(rate)
        }
        return 1.0 / 60.0
    }

    private func stopReadingFrames() {
        readingTicker.stop()
    }

    private func readingFrame(_ target: CFTimeInterval) {
        guard !isJumping else {
            stopReadingFrames()
            return
        }
        let reading = readingScrollOffset(frontPage.feed, at: target)
        publishReading(readingAt(scrollOffset: reading.offset, jump: false))
        if !reading.residual {
            stopReadingFrames()
        }
    }

    func jumpToChannel(_ peerId: PeerId) {
        let feed = frontPage.feed
        if isJumping {
            pendingJump = .channel(peerId)
            return
        }
        let probe = readingProbe()
        let posts = channelPosts(of: peerId)
        if let current = readingPostRow(probe: probe), current.feedPost?.peer.id == peerId {
            guard posts.count > 1, let index = posts.firstIndex(where: { $0 === current }) else {
                NewsFeedTrace.log("channel jump: the channel has one post, pulse only")
                newsLandingMark(feed, stableId: current.stableId)
                return
            }
            channelJumpPeer = peerId
            jump(to: posts[(index + 1) % posts.count])
            return
        }
        guard let target = posts.first(where: { feed.rectOf(item: $0).maxY > probe }) ?? nearestPost(of: peerId, probe: probe) else { return }
        channelJumpPeer = peerId
        jump(to: target)
    }

    func jumpToPost(identity: String) {
        let feed = frontPage.feed
        guard let target = feed.allItems.first(where: { NewsReaderLoomLibrary.isPostRow($0) && $0.feedPost?.identity == identity }) else { return }
        if isJumping {
            pendingJump = .post(identity)
            return
        }
        if let current = readingPostRow(probe: readingProbe()), current === target, isLanded(target, in: feed) {
            newsLandingMark(feed, stableId: current.stableId)
            return
        }
        channelJumpPeer = target.feedPost?.peer.id
        jump(to: target)
    }

    private func isLanded(_ target: NewsRow, in feed: NewsFeedList) -> Bool {
        guard let index = feed.allItems.firstIndex(where: { $0 === target }) else { return true }
        let inset = continuesAvatarRun(feed, at: index) ? 0 : NewsReaderLoomLibrary.landingInset
        let top = feed.rectOf(index: index).minY - (feed.documentOffset.y + feed.contentInsets.top)
        return abs(top - inset) <= 1
    }

    private func channelPosts(of peerId: PeerId) -> [NewsRow] {
        frontPage.feed.allItems.filter { NewsReaderLoomLibrary.isPostRow($0) && $0.feedPost?.peer.id == peerId }
    }

    private func runPendingJump() {
        guard let pending = pendingJump else { return }
        pendingJump = nil
        switch pending {
        case let .channel(peerId):
            jumpToChannel(peerId)
        case let .post(identity):
            jumpToPost(identity: identity)
        }
    }

    func prepareChannelJump(_ peerId: PeerId) {
        let feed = frontPage.feed
        guard !isJumping, let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), scroll.frame.height > 0 else { return }
        let probe = readingProbe()
        let posts = channelPosts(of: peerId)
        let target: NewsRow?
        if let current = readingPostRow(probe: probe), current.feedPost?.peer.id == peerId {
            guard posts.count > 1, let index = posts.firstIndex(where: { $0 === current }) else { return }
            target = posts[(index + 1) % posts.count]
        } else {
            target = posts.first(where: { feed.rectOf(item: $0).maxY > probe }) ?? nearestPost(of: peerId, probe: probe)
        }
        guard let target, let targetIndex = feed.allItems.firstIndex(where: { $0 === target }) else { return }
        let viewport = scroll.frame.height
        let inset = continuesAvatarRun(feed, at: targetIndex) ? 0 : NewsReaderLoomLibrary.landingInset
        let finalTop = max(0, feed.rectOf(index: targetIndex).minY - inset) - feed.contentInsets.top
        let stretch = viewport
        feed.prefetchPayloads(documentRange: (finalTop - stretch) ..< (finalTop + viewport + stretch))
    }

    private func nearestPost(of peerId: PeerId, probe: CGFloat) -> NewsRow? {
        let feed = frontPage.feed
        var nearest: (row: NewsRow, distance: CGFloat)?
        for item in feed.allItems where NewsReaderLoomLibrary.isPostRow(item) && item.feedPost?.peer.id == peerId {
            let rect = feed.rectOf(item: item)
            let distance = rect.minY > probe ? rect.minY - probe : (rect.maxY <= probe ? probe - rect.maxY : 0)
            if let best = nearest, best.distance <= distance {
                continue
            }
            nearest = (item, distance)
        }
        return nearest?.row
    }

    private func continuesAvatarRun(_ feed: NewsFeedList, at index: Int) -> Bool {
        guard index > 0, index < feed.allItems.count, let target = feed.allItems[index] as? NewsPostRowItem, target.isExpanded,
              let previous = feed.allItems[index - 1] as? NewsPostRowItem, previous.isExpanded else { return false }
        return previous.post.peer.id == target.post.peer.id
    }

    private func readingPostRow(probe: CGFloat) -> NewsRow? {
        let feed = frontPage.feed
        guard let index = readingIndex(probe: probe), index >= 0, index < feed.allItems.count else { return nil }
        return feed.allItems[index...].first(where: NewsReaderLoomLibrary.isPostRow)
    }

    @discardableResult
    private func jump(to target: NewsRow) -> Bool {
        CATransaction.begin()
        defer { CATransaction.commit() }
        return startJump(to: target)
    }

    private func startJump(to target: NewsRow) -> Bool {
        let index = front.page
        let page = pages[index]
        let feed = page.feed
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), let targetIndex = feed.allItems.firstIndex(where: { $0 === target }) else { return false }
        let started = CACurrentMediaTime()
        let viewport = scroll.frame.height
        guard viewport > 0 else { return false }
        pendingJump = nil
        landing = nil
        let inset = continuesAvatarRun(feed, at: targetIndex) ? 0 : NewsReaderLoomLibrary.landingInset
        func finalOffset(top: CGFloat) -> CGFloat {
            let maxScroll = max(0, scroll.contentSize.height - scroll.frame.height)
            return min(max(0, top - inset), maxScroll)
        }
        jumpSerial += 1
        let serial = jumpSerial
        let currentScroll = view.visualScrollOffset(of: scroll).y
        let modelTop = feed.rectOf(index: targetIndex).minY
        let modelFinal = finalOffset(top: modelTop)
        let modelTravel = modelFinal - currentScroll
        let animates = !NewsMorphMotion.reducesMotion && abs(modelTravel) > 0.5
        if animates {
            feed.holdAvatarsWithRows(until: CACurrentMediaTime() + NewsReaderLoomLibrary.jumpDuration)
        }
        let margin = NewsReaderLoomLibrary.bandMargin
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
        let firstMs = (CACurrentMediaTime() - started) * 1000
        let laidTop = feed.laidOutTop(index: targetIndex)
        let targetTop = laidTop ?? modelTop
        let finalScroll = finalOffset(top: targetTop)
        if let laidTop, abs(laidTop - modelTop) > 0.5 {
            NewsFeedTrace.log("jump target laid out \(Int(laidTop - modelTop)) pt from the model")
        }
        let travel = finalScroll - currentScroll
        let stretch = animates && abs(travel) > 0.5 ? min(abs(travel), viewport) : 0
        lastJumpBuild = (0, firstMs)
        NewsFeedTrace.log("jump build 0 rows \(String(format: "%.1f", firstMs)) ms travel \(Int(travel)) stretch \(Int(stretch))")
        let duration = stretch > 0.5 ? NewsReaderLoomLibrary.jumpDuration : 0
        let hold = duration > 0 ? NewsReaderLoomLibrary.jumpHold : 0
        jumpUntil = CACurrentMediaTime() + max(hold, NewsReaderLoomLibrary.jumpGuard)
        feed.holdWork(until: CACurrentMediaTime() + hold)
        stopJumpMotion()
        watchReaderWheel()
        jumpGestureBegan = false
        feed.noteProgrammaticScroll("jump")
        view.scrollByUser(scroll, by: 0)
        let from = duration > 0 && abs(travel) > viewport ? (travel > 0 ? finalScroll - viewport : finalScroll + viewport) : (duration > 0 ? scroll.scrollOffset.y : finalScroll)
        view.scroll(scroll, toOffset: from, animated: false)
        if duration > 0 {
            let shown = targetTop - scroll.scrollOffset.y
            jumpMotion = JumpMotion(target: target, from: shown, to: targetTop - finalScroll, start: CACurrentMediaTime(), duration: duration)
            jumpTicker.tick = { [weak self] time in
                self?.jumpFrame(time)
            }
            jumpTicker.start(on: view)
        }
        landing = Landing(target: target, top: targetTop - finalScroll)
        stopReadingFrames()
        endGlideFollow()
        holdReading(on: feed.rectOf(index: targetIndex), at: finalScroll)
        let landingReading = readingAt(scrollOffset: finalScroll, jump: true)
        NewsFeedTrace.log("jump reading \(landingReading) final \(finalScroll) model \(scroll.scrollOffset.y)")
        NewsFeedTrace.log("jump pass \(String(format: "%.1f", (CACurrentMediaTime() - started) * 1000)) ms")
        DispatchQueue.main.async { [weak self, weak feed] in
            guard let self, let feed, self.jumpSerial == serial else { return }
            let restStarted = CACurrentMediaTime()
            CATransaction.begin()
            if let restBand {
                feed.realize(documentRange: restBand)
            }
            if self.isJumping {
                self.publishReading(landingReading)
            }
            CATransaction.commit()
            NewsFeedTrace.log("jump rest \(String(format: "%.1f", (CACurrentMediaTime() - restStarted) * 1000)) ms")
        }
        let stableId = target.stableId
        jumpTimer.set((Signal<Void, NoError>.single(Void()) |> delay(hold, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.jumpEnded(stableId)
        }))
        return true
    }

    private func scrollToLatest(_ page: NewsListLoomLibrary.Page) {
        let feed = page.feed
        jumpSerial += 1
        let serial = jumpSerial
        landing = nil
        stopJumpMotion()
        stopReadingFrames()
        endGlideFollow()
        readingHold = nil
        jumpUntil = CACurrentMediaTime() + NewsReaderLoomLibrary.latestDuration
        feed.scrollToTop(animated: true)
        feed.noteProgrammaticScroll("latest")
        let reading = readingAt(scrollOffset: feed.documentOffset.y + feed.contentInsets.top, jump: true)
        if case let .record(record) = reading {
            NewsFeedTrace.log("latest scroll, reading \(record["identity"]?.asString ?? "-") published as a jump")
        }
        publishReading(reading)
        jumpTimer.set((Signal<Void, NoError>.single(Void()) |> delay(NewsReaderLoomLibrary.latestDuration, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            guard let self, self.jumpSerial == serial else { return }
            self.jumpUntil = 0
            self.noteVisible()
            self.noteReading()
            self.runPendingJump()
        }))
    }

    private func jumpFrame(_ time: CFTimeInterval) {
        guard let motion = jumpMotion else {
            jumpTicker.stop()
            return
        }
        let feed = frontPage.feed
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId),
              let index = feed.allItems.firstIndex(where: { $0 === motion.target }) else {
            stopJumpMotion()
            return
        }
        let laid = feed.laidOutTop(index: index) ?? feed.rectOf(index: index).minY
        let maxScroll = max(0, scroll.contentSize.height - scroll.frame.height)
        let progress = min(1, max(0, (time - motion.start) / motion.duration))
        let eased = CGFloat(1 - pow(1 - progress, 3))
        let next = min(max(0, laid - (motion.from + (motion.to - motion.from) * eased)), maxScroll)
        if abs(next - scroll.scrollOffset.y) > 0.01 {
            view.scroll(scroll, toOffset: next, animated: false)
        }
        if progress >= 1 {
            stopJumpMotion()
        }
    }

    private func watchReaderWheel() {
        guard let screen, screen.pageExternalScroll == nil else { return }
        screen.pageExternalScroll = { [weak self] event in
            self?.noteReaderWheel(event)
            return self?.swallowsWheel(event) ?? false
        }
    }

    private func noteReaderWheel(_ event: NSEvent) {
        guard jumpMotion != nil else { return }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            jumpGestureBegan = true
        }
        let wheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        let gesture = jumpGestureBegan && event.phase.contains(.changed)
        guard wheel || gesture else { return }
        stopJumpMotion()
        NewsFeedTrace.log("jump motion stopped by the user")
    }

    private func finishJumpMotion() {
        guard jumpMotion != nil else { return }
        jumpFrame(.greatestFiniteMagnitude)
        stopJumpMotion()
    }

    private func stopJumpMotion() {
        jumpMotion = nil
        jumpTicker.stop()
    }

    private func jumpEnded(_ stableId: AnyHashable) {
        jumpUntil = 0
        let feed = frontPage.feed
        finishJumpMotion()
        holdLanding()
        noteVisible()
        noteReading()
        NewsFeedTrace.log("jump ended reading \(readingValue) model \(feed.documentOffset.y + feed.contentInsets.top)")
        newsLandingMark(feed, stableId: stableId)
        ensureLandedRows(attempt: 0)
        runPendingJump()
    }

    private func holdLanding() {
        guard let landing else { return }
        self.landing = nil
        let feed = frontPage.feed
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), let key = feed.rows.key(of: landing.target),
              let index = feed.allItems.firstIndex(where: { $0 === landing.target }), let laid = feed.laidOutTop(index: index) else { return }
        let error = laid - scroll.scrollOffset.y - landing.top
        guard abs(error) < scroll.frame.height / 2 else { return }
        if abs(error) > 0.5 {
            NewsFeedTrace.log("jump corrected \(String(format: "%.1f", error)) pt")
        }
        feed.noteProgrammaticScroll("landing hold")
        view.setScrollPosition(LoomView.LoomScrollPosition(key: .int(key), offset: landing.top), in: scroll, updateImmediately: true)
        landingRelease.set((Signal<Void, NoError>.single(Void()) |> delay(NewsReaderLoomLibrary.landingHoldDuration, queue: .mainQueue())).startStrict(next: { [weak self, weak view, weak scroll] _ in
            guard let self, let view, let scroll, !self.isJumping else { return }
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
        }))
    }

    private func ensureLandedRows(attempt: Int) {
        let feed = frontPage.feed
        guard let view = feed.rows.view, let scroll = view.scrollElement(id: feed.scrollId), scroll.frame.height > 0 else { return }
        let top = feed.documentOffset.y
        feed.realize(documentRange: top ..< top + feed.frame.height)
        let landed = feed.realizeLandedStubs()
        if landed.stubs + landed.stale > 0 {
            NewsFeedTrace.log("jump landed on \(landed.stubs) stub rows and \(landed.stale) stale rows, attempt \(attempt)")
        }
        let unrendered = feed.renderUnrenderedVisibleRows()
        if unrendered > 0 {
            NewsFeedTrace.log("jump landed on \(unrendered) unrendered rows, attempt \(attempt)")
        }
        let missing = feed.unrealizedVisibleRows()
        guard missing > 0 else { return }
        NewsFeedTrace.log("jump landed on \(missing) unrealized rows, attempt \(attempt)")
        feed.republishRows()
        view.updateNow()
        guard attempt < 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.ensureLandedRows(attempt: attempt + 1)
        }
    }

    #if LOOM_BENCH
    func benchJump(posts: Int) -> String? {
        let feed = frontPage.feed
        let rows = feed.allItems.filter(NewsReaderLoomLibrary.isPostRow)
        let current = readingIndex().flatMap { index in rows.firstIndex(where: { $0.index >= index }) } ?? 0
        let wanted = current + posts
        guard wanted >= 0, wanted < rows.count, let identity = rows[wanted].feedPost?.identity, jump(to: rows[wanted]) else { return nil }
        return identity
    }

    func benchOpenNewPosts() {
        feeds.onNewPosts(front.page)
    }

    func benchTopIdentity() -> String? {
        let feed = frontPage.feed
        let probe = readingProbe()
        for item in feed.allItems where NewsReaderLoomLibrary.isPostRow(item) && feed.rectOf(item: item).maxY > probe {
            return item.feedPost?.identity
        }
        return nil
    }
    #endif

    func clearSearch() {
        selection.set(nil)
        pendingFocus = nil
    }

    deinit {
        if let readingFlush {
            CFRunLoopObserverInvalidate(readingFlush)
        }
        updates.dispose()
        shadowTimer.dispose()
        slideTimer.dispose()
        jumpTimer.dispose()
        landingRelease.dispose()
        readingTicker.stop()
        jumpTicker.stop()
        if let frameObserver {
            NotificationCenter.default.removeObserver(frameObserver)
        }
    }
}

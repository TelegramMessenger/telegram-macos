import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramUtils

public final class NewsController<Context: AccountContextProtocol>: TelegramGenericViewController<View, Context> {
    let model: NewsFeedModel
    private let searchCloseDisposable = MetaDisposable()
    private let pagesDisposable = MetaDisposable()
    private var feeds: NewsHomeFeeds?
    var home: LoomScreenController?
    private var homeFrameObserver: NSObjectProtocol?
    private var searchActive = false
    private var routingWheel = false
    private var searchQuery = ""
    private var reader: NewsReaderLoomLibrary?
    private var readerScreen: LoomScreenController?
    private let reading = NewsReadingChannel()
    private lazy var viewed: NewsViewedStore = {
        let store = NewsViewedStore(basePath: context.account.basePath)
        reading.tracker = NewsViewedTracker(store: store)
        return store
    }()
    public var revealReader: (() -> Bool)?
    private var unloadWork: DispatchWorkItem?
    private var unloaded = false
    private var unloadedLists = false
    private var pendingReaderRestore: NewsReaderSnapshot?
    private(set) var lastUnload: NewsUnloadStats?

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
        self.model = NewsFeedModel(context: context, service: service)
        super.init(context)
        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()
    }

    public func updateFeedAccess(_ isEnabled: Bool) {
        model.updateFeedAccess(isEnabled)
    }

    public func preload() {
        model.preload()
    }

    public func prewarmReader(paneSize: NSSize) {
        guard readerScreen == nil else { return }
        if let arguments = model.arguments {
            NewsFeedTrace.section("reader.warmup") {
                NewsContentWarmup.run(model: model, arguments: arguments, rowWidth: NewsReaderLoomLibrary.rowWidth(paneWidth: paneSize.width))
            }
        }
        guard NewsFeedTrace.section("prewarm.reader", { createReader(paneWidth: paneSize.width) }) != nil else { return }
        reader?.setShown(false)
        setHasReader(true)
        NewsIdlePasses.run("news.readerView", [{ [weak self] in
            self?.prewarmReaderView(paneSize: paneSize)
        }])
    }

    private func prewarmReaderView(paneSize: NSSize) {
        guard let readerScreen, let reader, !readerScreen.isLoaded() else { return }
        NewsFeedTrace.section("prewarmReaderView") {
            readerScreen.loadViewIfNeeded(NSRect(origin: .zero, size: paneSize))
            reader.prewarmView()
        }
        NewsFeedTrace.log("reader view prewarmed \(paneSize) rows width \(reader.rowsWidth)")
    }

    public func setReaderShown(_ shown: Bool) {
        reader?.setShown(shown)
    }

    private func setHomeListsShown(_ shown: Bool) {
        model.forYouList.feed.setDormant(!shown)
        model.addedList.feed.setDormant(!shown)
        if !shown {
            model.images.purge()
        }
    }

    public func makeReader(paneWidth: CGFloat? = nil) -> LoomScreenController? {
        if let readerScreen {
            NewsFeedTrace.log("reader reused rows \(model.readerList?.count ?? 0)")
            setHasReader(true)
            return readerScreen
        }
        let screen = createReader(paneWidth: paneWidth)
        if screen != nil {
            setHasReader(true)
        }
        return screen
    }

    private func setHasReader(_ hasReader: Bool) {
        model.setHasReader(hasReader)
        model.forYouList.feed.headersOnly = hasReader
        model.addedList.feed.headersOnly = hasReader
    }

    func pickTab(_ index: Int) -> Bool {
        guard let home else { return false }
        let handled = NewsFeedTrace.section("home.pick") {
            reading.holdingHomeUpdates { home.handle("pick", [.int(index)]) }
        }
        NewsFeedTrace.section("home.swap") { home.loomView?.updateNow() }
        return handled
    }

    private func createReader(paneWidth: CGFloat?) -> LoomScreenController? {
        guard let arguments = model.arguments else { return nil }
        let restoring = pendingReaderRestore
        pendingReaderRestore = nil
        NewsFeedTrace.log("reader created\(restoring != nil ? " from snapshot" : "")")
        let reader = NewsFeedTrace.section("reader.library") {
            NewsReaderLoomLibrary(model: model, arguments: arguments, rowWidth: paneWidth.map { NewsReaderLoomLibrary.rowWidth(paneWidth: $0) }, restoring: restoring)
        }
        reader.reading = reading
        reader.headerActions = NewsHomeLoomLibrary.Actions(selectTab: { [weak self] index in
            _ = self?.pickTab(index)
        }, reloadFeed: { [weak self] in
            self?.model.reloadFeed()
        }, markAllRead: { [weak self] in
            self?.model.markAllRead()
        }, setMode: { [weak self] mode in
            self?.model.setReaderMode(mode)
        }, search: { [weak self] text in
            self?.applySearch(text)
            if self?.home?.currentState["query"]?.text != text {
                self?.home?.set("query", .string(text))
            }
        }, searchState: { [weak self] focused, animated in
            if focused {
                self?.showSearch(animated: animated)
            } else {
                self?.hideSearch(animated: animated)
            }
        }, searchResponder: { [weak self] responder in
            self?.context.isInGlobalSearch = responder
        })
        guard let screen = NewsFeedTrace.section("reader.make", { reader.makeScreen(context: context) }) else { return nil }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.probe("reader.idle") { [weak screen] in screen?.loomView?.metrics.idleWork }
            screen.onStateUpdate = { [weak screen] in
                guard let metrics = screen?.loomView?.metrics else { return }
                NewsFeedTrace.span("reader.update", ms: metrics.lastFlush + metrics.lastLayout + metrics.lastRender)
            }
        }
        NewsFeedTrace.section("reader.query") { reader.setQuery(searchQuery) }
        self.reader = reader
        self.readerScreen = screen
        return screen
    }

    public func attachReader() {
        reader?.attach()
    }

    public func dismissReader() {
        reader = nil
        readerScreen = nil
        pendingReaderRestore = nil
        reading.publish(.null)
        model.setHasReader(false)
        let keepsHeaders = readerPane?() != nil
        model.forYouList.feed.headersOnly = keepsHeaders
        model.addedList.feed.headersOnly = keepsHeaders
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        NewsFeedTrace.section("home.model") {
            model.attach(atomicSize: atomicSize, bottomInset: containerContentInsets.bottom, onContent: { [weak self] in
                self?.readyOnce()
            })
        }
        if !defersHome {
            NewsFeedTrace.section("home.install") {
                installHome(initialPage: model.currentPage, frame: NSRect(origin: .zero, size: genericView.frame.size))
            }
        }
        setHomeListsShown(model.isShown)
    }

    private var defersHome = false
    private var pendingHome: LoomScreenController?
    private var readerPane: (() -> NSSize?)?

    public func prewarm(bounds: NSRect, readerPane: @escaping () -> NSSize?, stillHidden: @escaping () -> Bool, settle: CFTimeInterval = NewsIdlePasses.newsSettle) {
        guard !isLoaded() else { return }
        self.readerPane = readerPane
        let quiet = NewsIdlePasses.newsQuietInput
        #if DEBUG
        if NewsFeedTrace.enabled {
            LoomScreenController.initTrace = { id, step, elapsed in
                NewsFeedTrace.log(String(format: "screen init %@ %@ %.2f ms", id, step, elapsed * 1000))
            }
        }
        #endif
        let homeSource = LoomScreenSource.bundled(id: "news.home", bundle: .module)
        let readerSource = LoomScreenSource.bundled(id: "news.reader", bundle: .module)
        if readerPane() != nil {
            readerSource.prepareDocumentOffMain()
            homeSource.prepareDocumentOffMain()
        } else {
            homeSource.prepareDocumentOffMain()
            readerSource.prepareDocumentOffMain()
        }
        var waits: [String: Int] = [:]
        let prepared: (LoomScreenSource, String) -> Bool = { source, id in
            if source.isDocumentPrepared {
                return true
            }
            let waited = (waits[id] ?? 0) + 1
            waits[id] = waited
            guard waited <= NewsIdlePasses.preparedWaitLimit else {
                NewsFeedTrace.log("prewarm stops waiting for \(id) document after \(waited - 1) checks")
                return true
            }
            NewsFeedTrace.log("prewarm waits for \(id) document off main")
            source.prepareDocumentOffMain()
            return false
        }
        NewsIdlePasses.runGated("news.prewarm", [{ [weak self] in
            guard let self, stillHidden(), !self.isLoaded() else { return true }
            self.defersHome = true
            NewsFeedTrace.section("prewarm.load") { self.loadViewIfNeeded(bounds) }
            return true
        }, {
            guard stillHidden(), readerPane() != nil else { return true }
            return prepared(readerSource, "news.reader")
        }, { [weak self] in
            guard let self, stillHidden(), let pane = readerPane() else { return true }
            guard prepared(readerSource, "news.reader") else { return false }
            self.prewarmReader(paneSize: pane)
            return true
        }, {
            guard stillHidden() else { return true }
            return prepared(homeSource, "news.home")
        }, { [weak self] in
            guard let self, stillHidden(), self.home == nil, self.pendingHome == nil else { return true }
            guard prepared(homeSource, "news.home") else { return false }
            self.pendingHome = NewsFeedTrace.section("home.install") { self.makeHome(initialPage: self.model.currentPage, deferred: 3) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, !pending.isLoaded() else { return true }
            NewsController.traceStep("home.eval", pending) { pending.loadViewIfNeeded(NSRect(x: 0, y: 0, width: bounds.width, height: 1)) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, pending.isLoaded() else { return true }
            NewsController.traceStep("home.pages", pending) { NewsController.warm(pending, level: 2) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, pending.isLoaded() else { return true }
            NewsController.traceStep("home.tabs", pending) { NewsController.warm(pending, level: 1) }
            return true
        }, { [weak self] in
            guard let self, stillHidden() else { return true }
            let started = CACurrentMediaTime()
            NewsFeedTrace.section("home.mount") { self.mountPendingHome() }
            NewsFeedTrace.log(String(format: "home.mount %.2f ms", (CACurrentMediaTime() - started) * 1000))
            return true
        }], quiet: quiet, settle: settle)
    }

    private func expectReader() {
        guard readerScreen == nil, model.arguments != nil, let pane = readerPane?() else { return }
        guard NewsFeedTrace.section("reader.expected", { createReader(paneWidth: pane.width) }) != nil else { return }
        reader?.setShown(false)
        setHasReader(true)
    }

    private func ensureHome() {
        if unloaded {
            unloaded = false
            NewsFeedTrace.section("home.restore") {
                for list in [model.forYouList.feed, model.addedList.feed] {
                    list.placeRestored()
                }
            }
            if unloadedLists {
                unloadedLists = false
                model.startTransitions(restoring: true)
            }
            model.resumeFeeds()
            return
        }
        guard home == nil else { return }
        if pendingHome == nil {
            pendingHome = makeHome(initialPage: model.currentPage)
        }
        mountPendingHome()
    }

    private func scheduleUnload() {
        guard NewsUnload.enabled, isLoaded() else { return }
        unloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.unloadWork = nil
            self?.unload()
        }
        unloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NewsUnload.delay, execute: work)
    }

    private func cancelUnload() {
        unloadWork?.cancel()
        unloadWork = nil
    }

    private func unload() {
        guard !unloaded, !model.isShown, !searchActive, let home, home.view.window == nil else { return }
        if let readerScreen, readerScreen.isLoaded(), readerScreen.view.window != nil {
            return
        }
        let started = CACurrentMediaTime()
        let lists = [model.forYouList.feed, model.addedList.feed].filter { !$0.headersOnly }
        let snapshots = lists.map { $0.takeSnapshot(headers: true) }
        let readerSnapshot = reader?.snapshot()
        if reader != nil, readerSnapshot == nil {
            NewsFeedTrace.log("unload skipped: reader busy")
            return
        }
        readerScreen?.loomView?.runtime.stopSources()
        reader = nil
        readerScreen = nil
        unloadedLists = !lists.isEmpty
        if unloadedLists {
            model.stopTransitions()
        }
        model.suspendFeeds()
        for (list, snapshot) in zip(lists, snapshots) {
            list.unload(retaining: snapshot?.retained ?? [:])
            list.restore(snapshot)
        }
        model.images.purge()
        unloaded = true
        if unloadedLists {
            reading.forgetReading()
        }
        pendingReaderRestore = readerSnapshot
        if readerSnapshot != nil {
            LoomScreenSource.bundled(id: "news.reader", bundle: .module).prepareDocumentOffMain()
        }
        LoomCaches.relieveAllocatorSoon(after: 1)
        let all = snapshots + (readerSnapshot?.pages ?? [])
        lastUnload = NewsUnloadStats(snapshots: all.compactMap { $0 }, ms: (CACurrentMediaTime() - started) * 1000)
        NewsFeedTrace.log("unload \(String(format: "%.1f", (CACurrentMediaTime() - started) * 1000)) ms lists \(all.compactMap { $0 }.map { "\($0.records.count)/\($0.fullRecords)/\($0.retained.count)" }.joined(separator: " "))")
    }

    private func mountPendingHome() {
        guard home == nil, let pending = pendingHome else { return }
        pendingHome = nil
        mountHome(pending, frame: NSRect(origin: .zero, size: genericView.frame.size))
    }

    private func installHome(initialPage: Int, frame: NSRect) {
        guard let home = makeHome(initialPage: initialPage) else { return }
        mountHome(home, frame: frame)
    }

    private static func warm(_ home: LoomScreenController, level: Int) {
        guard let runtime = home.loomView?.runtime, let current = runtime.value(of: "deferred")?.asInt, current > level else { return }
        _ = home.handle("warm", [.int(level)])
    }

    private func makeHome(initialPage: Int, deferred: Int = 0) -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let arguments = model.arguments else {
            return nil
        }
        let feeds = NewsHomeFeeds(context: context, arguments: arguments, surface: model.surface, pages: [model.forYouList, model.addedList], avatars: model.avatars, images: model.images, isActive: { [weak model] scope in
            model?.isActiveSurface(scope) ?? true
        })
        feeds.onNewPosts = { [weak self] tab in
            if tab == 0 {
                self?.model.forYouList.feed.scrollToTop(animated: true)
            } else {
                self?.model.pillTapped()
            }
        }
        feeds.hasReader = { [weak model] in
            model?.stateValue.with { $0.hasReader } ?? false
        }
        feeds.openPost = { [weak self, weak feeds] scope, item in
            guard let self, self.revealReader?() == true, let reader = self.reader else { return false }
            reader.select(item.post, searchPosts: scope == 2 ? feeds?.search?.posts : nil)
            self.model.updateState { current in
                var state = current
                state.selectedPostId = item.post.messageId
                return state
            }
            return true
        }
        self.feeds = feeds
        let actions = NewsHomeLoomLibrary.Actions(selectTab: { [weak self] index in
            self?.selectTab(index)
        }, reloadFeed: { [weak self] in
            self?.model.reloadFeed()
        }, markAllRead: { [weak self] in
            self?.model.markAllRead()
        }, setMode: { [weak self] mode in
            guard let self else { return }
            if self.model.stateValue.with({ $0.hasReader }) {
                self.model.setReaderMode(mode)
            } else {
                self.model.changeDisplayMode(mode)
            }
        }, search: { [weak self] text in
            self?.applySearch(text)
            self?.reader?.setQuery(text)
        }, searchState: { [weak self] focused, animated in
            if focused {
                self?.showSearch(animated: animated)
            } else {
                self?.hideSearch(animated: animated)
            }
        }, searchResponder: { [weak self] responder in
            self?.context.isInGlobalSearch = responder
        })
        let feature = NewsHomeLoomLibrary.make(state: model.displayModeState, actions: actions, feeds: feeds)
        feature.libraries.implementAction("newsHome.openSettings") { [weak self] _, _ in
            self?.openSettings()
        }
        NewsSettingsLoomLibrary.register(into: feature.libraries, context: context, model: model)
        reading.register(into: feature.libraries)
        NewsViewedLibrary.register(into: feature.libraries, store: viewed)
        feature.libraries.implementAction("newsHome.jumpToPost") { [weak self] args, _ in
            guard let self, let identity = args.first?.asString else { return }
            self.reader?.jumpToPost(identity: identity)
        }
        feature.libraries.implementAction("newsHome.prepareChannel") { [weak self, weak feeds] args, _ in
            guard let self, let key = args.first?.asInt, let item = feeds?.rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem else { return }
            self.reader?.prepareChannelJump(item.post.peer.id)
        }
        feature.libraries.implementAction("newsHome.jumpToChannel") { [weak self, weak feeds] args, _ in
            guard let self, let key = args.first?.asInt, let item = feeds?.rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem else { return }
            if let reader = self.reader {
                reader.jumpToChannel(item.post.peer.id)
            } else {
                item.open()
            }
        }
        model.onStartTab = { [weak self] index in
            guard let self else { return }
            self.home?.set("page", .int(index))
            self.home?.set("pos", .int(index))
            self.model.selectPage(index) { _, _ in }
        }
        var initialState = NewsHomeLoomLibrary.initialState()
        initialState["page"] = .int(initialPage)
        initialState["pos"] = .int(initialPage)
        initialState["bottomInset"] = .double(Double(containerContentInsets.bottom))
        if deferred > 0 {
            initialState["deferred"] = .int(deferred)
        }
        guard let home = NewsFeedTrace.section("home.make", { LoomScreens.make(.bundled(id: "news.home", bundle: .module), environment: environment, account: context, state: initialState, libraries: feature.libraries, media: feature.media, layers: feature.layers, images: feature.images, hostTextRegistry: feeds.hostText) as? LoomScreenController }) else {
            return nil
        }
        home.isEmbeddedPage = true
        let reading = self.reading
        home.onEvent = { name, _ in
            if name == "channelsReplaced" {
                reading.channelsReplaced()
            }
        }
        home.pageExternalScroll = { [weak self] event in
            reading.noteUserScroll()
            return self?.routeSearchWheel(event) ?? false
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.probe("home.idle") { [weak home] in home?.loomView?.metrics.idleWork }
            home.onStateUpdate = { [weak home] in
                reading.homeUpdated()
                guard let home else { return }
                if let metrics = home.loomView?.metrics {
                    NewsFeedTrace.span("home.update", ms: metrics.lastFlush + metrics.lastLayout + metrics.lastRender)
                }
                NewsController.traceUpdate("home", home, over: 4)
            }
        } else {
            home.onStateUpdate = {
                reading.homeUpdated()
            }
        }
        return home
    }

    private func mountHome(_ home: LoomScreenController, frame: NSRect) {
        guard let feeds else { return }
        if !home.isLoaded() {
            home.set("deferred", .int(0))
        }
        NewsFeedTrace.section("home.load") { home.loadViewIfNeeded(frame) }
        NewsController.traceStep("home.warm", home) { NewsController.warm(home, level: 0) }
        NewsController.traceStep("home.frame", home) { home.view.frame = genericView.bounds }
        home.view.autoresizingMask = [.width, .height]
        genericView.autoresizesSubviews = true
        NewsFeedTrace.section("home.add") { genericView.addSubview(home.view) }
        self.home = home
        NewsFeedTrace.section("home.startTab") { model.resolveStartTab() }
        if let loomView = home.loomView {
            loomView.nativesFollowAncestorScale = true
            loomView.imageReleaseDelay = NewsRowImages.hiddenReleaseDelay
            NewsFeedTrace.section("home.attach") { feeds.attach(view: loomView) }
            loomView.postsFrameChangedNotifications = true
            homeFrameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: loomView, queue: .main) { [weak feeds] _ in
                feeds?.viewResized()
            }
        }
    }

    private static func traceStep(_ tag: StaticString, _ screen: LoomScreenController, _ body: () -> Void) {
        guard NewsFeedTrace.enabled else { return body() }
        let started = CACurrentMediaTime()
        NewsFeedTrace.section(tag, body)
        traceUpdate("\(tag) \(String(format: "%.2f", (CACurrentMediaTime() - started) * 1000)) ms,", screen)
    }

    private static func traceUpdate(_ step: String, _ screen: LoomScreenController, over threshold: Double = 0) {
        guard NewsFeedTrace.enabled, let metrics = screen.loomView?.metrics, metrics.lastFlush + metrics.lastLayout + metrics.lastRender >= threshold else { return }
        NewsFeedTrace.log(String(format: "%@ update flush %.2f layout %.2f render %.2f elements %d layers %d created %d texts %d", step, metrics.lastFlush, metrics.lastLayout, metrics.lastRender, metrics.elements, metrics.liveLayers, metrics.createdLayers, metrics.textLayouts))
    }

    private func applySearch(_ text: String) {
        if searchQuery != text {
            reader?.clearSearch()
        }
        searchQuery = text
        if searchActive {
            home?.handle("search", [.string(text)])
        }
    }

    private func routeSearchWheel(_ event: NSEvent) -> Bool {
        guard !routingWheel, searchActive, let loomView = home?.loomView, loomView.window === event.window,
              loomView.convert(event.locationInWindow, from: nil).y < NewsHomeLoomLibrary.searchTop,
              let scroll = loomView.scrollElement(id: "posts") else {
            return false
        }
        routingWheel = true
        loomView.scrollWheel(with: event, scrolling: scroll)
        routingWheel = false
        return true
    }

    private func openSettings() {
        _ = LoomScreens.open("news.settings", context: context, native: ["model": model], presentation: .modal)
    }

    private func selectTab(_ index: Int) {
        model.noteUserSelectedTab(index)
        if index == model.currentPage {
            model.scrollActiveListToTop()
        } else {
            reading.willSwitchTab(to: index)
            NewsFeedTrace.section("selectPage") { model.selectPage(index) { _, _ in } }
        }
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        guard isLoaded() else {
            return
        }
        model.setBottomInset(insets.bottom)
        home?.handle("insets", [.double(Double(insets.bottom))])
    }

    private func showSearch(animated: Bool) {
        guard !searchActive, isLoaded(), let feeds, let home else {
            return
        }
        searchCloseDisposable.set(nil)
        _ = feeds.openSearch()
        searchActive = true
        model.searchLink = NewsFeedModel.SearchLink(presentation: { [weak home] arguments in
            _ = home?.handle("presentation", arguments)
        }, tracking: { [weak home] shown, activity in
            _ = home?.handle("tracking", [.bool(shown), .bool(activity)])
        }, closeReveal: { [weak home] in
            home?.loomView?.closeReveal()
        })
        home.handle("searchOpen", [.int(feeds.searchSession)])
        home.handle("searching", [.bool(true), .bool(animated)])
        model.setSearchVisible(true)
        model.updatePill(animated: animated)
        let presentation = model.stateValue.with { $0 }
        home.handle("presentation", NewsSearchLoomLibrary.presentationArguments(state: presentation))
        model.trackNewsReading()
        home.handle("search", [.string(searchQuery)])
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(true), .bool(animated)])
        pagesDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(animated ? 0.3 : 0, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.home?.handle("pagesGone", [.bool(true)])
        }))
    }

    private func hideSearch(animated: Bool) {
        guard searchActive, let home else {
            return
        }
        searchActive = false
        reader?.clearSearch()
        model.searchLink = nil
        pagesDisposable.set(nil)
        home.handle("pagesGone", [.bool(false)])
        home.handle("dismiss")
        home.handle("searching", [.bool(false), .bool(animated)])
        model.setSearchVisible(false)
        model.updatePill(animated: animated)
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(false), .bool(animated)])
        model.searchDidClose()
        searchCloseDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.6, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.home?.handle("searchClosed")
            self?.feeds?.closeSearch()
        }))
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        guard context.layout != .minimisize else {
            return .invoked
        }
        guard let home else {
            return .rejected
        }
        let state = home.currentState
        if state["searchFocused"]?.isTruthy != true {
            return home.handle("focusSearch", [.null]) ? .invoked : .rejected
        } else if !(state["query"]?.text ?? "").isEmpty {
            return home.handle("cancelSearch") ? .invoked : .rejected
        }
        return .rejected
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reading.expectPlacement()
        cancelUnload()
        expectReader()
        ensureHome()
        setHomeListsShown(true)
        home?.handle("pinchReset", [])
        home?.handle("opened", [])
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.isShown = true
        model.didAppear()
        reading.appeared()

        context.window.set(handler: { [weak self] _ in
            return self?.escapeKeyAction() ?? .invokeNext
        }, with: self, for: .Escape, priority: .low)

        context.window.set(handler: { [weak self] _ in
            guard let self, !self.searchActive else { return .rejected }
            self.home?.handle("pick", [.int(self.model.currentPage == 1 ? 0 : 1)])
            return .invoked
        }, with: self, for: .Tab, priority: .high)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.window.removeAllHandlers(for: self)
        model.willDisappear()
        home?.handle("pinchCancel", [])
    }

    public override func windowDidBecomeKey() {
        super.windowDidBecomeKey()
        model.trackAddedReading()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.isShown = false
        model.didDisappear()
        setHomeListsShown(false)
        if readerScreen == nil {
            pendingReaderRestore = nil
        }
        scheduleUnload()
    }

    public override func focusSearch(animated: Bool, text: String? = nil) {
        _ = home?.handle("focusSearch", [text.map { .string($0) } ?? .null])
    }

    public override func scrollup(force: Bool = false) {
        super.scrollup(force: force)
        if reading.scrollChannelsToTop() {
            return
        }
        model.scrollActiveListToTop()
    }

    deinit {
        searchCloseDisposable.dispose()
        pagesDisposable.dispose()
        if let homeFrameObserver {
            NotificationCenter.default.removeObserver(homeFrameObserver)
        }
    }
}

#if LOOM_BENCH
protocol NewsBenchReaderDriving: AnyObject {
    func benchReaderJump(posts: Int) -> String?
    func benchReaderTopIdentity() -> String?
    func benchJumpToPost(identity: String)
    func benchResetViewed()
    func benchOpenNewPosts()
    var benchReaderJumpTrace: (rows: Int, ms: Double)? { get }
    var benchUnload: NewsUnloadStats? { get }
    var benchIsUnloaded: Bool { get }
}

extension NewsController: NewsBenchReaderDriving {
    func benchReaderJump(posts: Int) -> String? {
        reader?.benchJump(posts: posts)
    }

    func benchReaderTopIdentity() -> String? {
        reader?.benchTopIdentity()
    }

    func benchJumpToPost(identity: String) {
        reader?.jumpToPost(identity: identity)
    }

    func benchResetViewed() {
        viewed.reset()
        reading.tracker?.isVisible = { true }
    }

    func benchOpenNewPosts() {
        reader?.benchOpenNewPosts()
    }

    var benchReaderJumpTrace: (rows: Int, ms: Double)? {
        reader?.lastJumpBuild
    }

    var benchUnload: NewsUnloadStats? {
        lastUnload
    }

    var benchIsUnloaded: Bool {
        unloaded
    }
}
#endif

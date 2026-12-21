import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import TelegramTheme
import SwiftSignalKit
import TelegramContext
import TelegramUtils

public final class NewsPaneSession<Context: AccountContextProtocol>: NSObject {
    private let context: Context
    private let keyWindow = MetaDisposable()
    public private(set) lazy var controller: LoomScreenHost = makePane()
    private var pane: LoomScreenController? { controller as? LoomScreenController }

    let model: NewsFeedModel
    private var feeds: NewsHomeFeeds?
    var home: LoomScreenController?
    private var searchActive = false
    private var routingWheel = false
    private var searchQuery = ""
    private var readerSearchQuery = ""
    private var reader: NewsReaderController?
    private var readerScreen: LoomScreenController?
    private let reading = NewsReadingChannel()
    private lazy var viewed: NewsViewedStore = {
        let store = NewsViewedStore(basePath: context.account.basePath)
        NewsViewedStore.active = store
        reading.tracker = NewsViewedTracker(store: store)
        return store
    }()
    public var revealReader: (() -> Bool)?
    private var unloaded = false
    private var unloadedLists = false
    private var pendingReaderRestore: NewsReaderSnapshot?
    private var defersHome = false
    private var pendingHome: LoomScreenController?
    private var readerPane: (() -> NSSize?)?

    private lazy var unloadTimer = NewsDeadlineTimer { [weak self] in self?.unload() }
    public convenience init(_ context: Context) { self.init(context, service: makeNewsFeedService(context: context)) }

    public func makeStandaloneFeed() -> NewsPaneSession {
        let feed = NewsPaneSession(context)
        feed.model.standalone = true
        feed.viewed = viewed
        feed.reading.tracker = NewsViewedTracker(store: viewed)
        return feed
    }

    init(_ context: Context, service: any NewsFeedService) {
        self.context = context
        model = NewsFeedModel(context: context, service: service)
        super.init()
    }

    private func makePane() -> LoomScreenHost {
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard element.style.image == "news:home", let home = self?.home else { return nil }
            return LoomDocumentModalView.HostedControl(view: home.view)
        }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomScreens.make(.bundled(id: "news.pane", bundle: .module), environment: environment, account: context, media: media) as? LoomScreenController else { return LoomScreenHost() }
        screen.isEmbeddedPage = true
        screen.hostedEscape = { [weak self] in self?.escape() ?? .rejected }
        screen.onEvent = { [weak self] event, args in
            guard let self else { return }
            switch event {
            case "attach": self.attach()
            case "prepare": self.prepare()
            case "activate": self.activate()
            case "hide": self.hide()
            case "suspend": self.suspend()
            case "insets":
                self.model.setBottomInset(self.controller.containerContentInsets.bottom)
                self.home?.handle("insets", args)
            case "focusSearch": self.home?.handle("focusSearch", args)
            case "scrollToTop":
                if !self.reading.scrollChannelsToTop() { self.model.scrollActiveListToTop() }
            default: break
            }
        }
        return screen
    }

    deinit { keyWindow.dispose() }

    public func updateFeedAccess(_ isEnabled: Bool) { model.updateFeedAccess(isEnabled) }
    public func preload() { model.preload() }
    public func setReaderShown(_ shown: Bool) { reader?.setShown(shown) }
    public func attachReader() { reader?.attach() }

    public func prewarmReader(paneSize: NSSize) {
        guard readerScreen == nil else { return }
        if let arguments = model.arguments {
            NewsFeedTrace.section("reader.warmup") {
                NewsContentWarmup.run(model: model, arguments: arguments, rowWidth: NewsReaderController.rowWidth(paneWidth: paneSize.width))
            }
        }
        guard NewsFeedTrace.section("prewarm.reader", { createReader(paneWidth: paneSize.width) }) != nil else { return }
        reader?.setShown(false)
        setHasReader(true)
        NewsIdlePasses.run("news.readerView", [{ [weak self] in
            guard let self, let readerScreen = self.readerScreen, let reader = self.reader, !readerScreen.isLoaded() else { return }
            NewsFeedTrace.section("prewarmReaderView") {
                readerScreen.loadViewIfNeeded(NSRect(origin: .zero, size: paneSize))
                reader.prewarmView()
            }
            NewsFeedTrace.log("reader view prewarmed \(paneSize) rows width \(reader.rowsWidth)")
        }])
    }

    private func setHomeListsShown(_ shown: Bool) {
        model.lists.forEach { $0.feed.setDormant(!shown) }
        if !shown { model.images.purge() }
    }

    public func makeReader(paneWidth: CGFloat? = nil) -> LoomScreenController? {
        if readerScreen != nil { NewsFeedTrace.log("reader reused rows \(model.readerList?.count ?? 0)") }
        guard let screen = readerScreen ?? createReader(paneWidth: paneWidth) else { return nil }
        setHasReader(true)
        return screen
    }

    private func setHasReader(_ hasReader: Bool) {
        model.setHasReader(hasReader)
        model.lists.forEach { $0.feed.headersOnly = hasReader }
    }

    func pickTab(_ index: Int) -> Bool {
        guard let home else { return false }
        let handled = NewsFeedTrace.section("home.pick") { reading.holdingHomeUpdates { home.handle("pick", [.int(index)]) } }
        NewsFeedTrace.section("home.swap") { home.loomView?.updateNow() }
        return handled
    }

    private func createReader(paneWidth: CGFloat?) -> LoomScreenController? {
        guard let arguments = model.arguments else { return nil }
        let restoring = pendingReaderRestore
        pendingReaderRestore = nil
        NewsFeedTrace.log("reader created\(restoring != nil ? " from snapshot" : "")")
        let reader = NewsFeedTrace.section("reader.library") {
            NewsReaderController(model: model, arguments: arguments, rowWidth: paneWidth.map(NewsReaderController.rowWidth(paneWidth:)), restoring: restoring)
        }
        reader.reading = reading
        reader.headerActions = NewsHomeActions(
            selectTab: { [weak self] in _ = self?.pickTab($0) },
            setMode: { [weak self] in self?.model.setReaderMode($0) },
            search: { [weak self] in self?.searchInReader($0) }
        )
        guard let screen = NewsFeedTrace.section("reader.make", { reader.makeScreen(context: context) }) else { return nil }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.probe("reader.idle", owner: screen) { $0.loomView?.metrics.idleWork }
            NewsFeedTrace.probe("reader.idle.realize", owner: screen) { $0.loomView?.metrics.idleRealize }
            NewsFeedTrace.probe("reader.idle.layout", owner: screen) { $0.loomView?.metrics.idleLayout }
            NewsFeedTrace.probe("reader.idle.render", owner: screen) { $0.loomView?.metrics.idleRender }
            screen.onStateUpdate = { [weak screen] in
                guard let m = screen?.loomView?.metrics else { return }
                NewsFeedTrace.span("reader.update", ms: m.lastFlush + m.lastLayout + m.lastRender)
                NewsFeedTrace.span("reader.update.flush", ms: m.lastFlush)
                NewsFeedTrace.span("reader.update.layout", ms: m.lastLayout)
                NewsFeedTrace.span("reader.update.render", ms: m.lastRender)
            }
        }
        self.reader = reader
        readerScreen = screen
        return screen
    }

    public func dismissReader() {
        reader = nil
        readerScreen = nil
        pendingReaderRestore = nil
        reading.publish(.null)
        model.setHasReader(false)
        if !readerSearchQuery.isEmpty {
            let query = readerSearchQuery
            endReaderSearch()
            home?.set("query", .string(query))
            applySearch(query)
            showSearch(animated: false)
        }
        let keepsHeaders = readerPane?() != nil
        model.lists.forEach { $0.feed.headersOnly = keepsHeaders }
    }

    private func attach() {
        keyWindow.set((controller.isKeyWindow.get() |> filter { $0 }).start(next: { [weak self] _ in self?.model.trackAddedReading() }))
        NewsFeedTrace.section("home.model") {
            model.attach(atomicSize: controller.atomicSize, bottomInset: controller.containerContentInsets.bottom) { [weak self] in self?.pane?.set("ready", .bool(true)) }
        }
        if !defersHome {
            NewsFeedTrace.section("home.install") {
                if let home = makeHome(initialPage: model.currentPage) {
                    mountHome(home, frame: controller.bounds)
                }
            }
        }
        setHomeListsShown(model.isShown)
    }

    public func prewarm(bounds: NSRect, readerPane: @escaping () -> NSSize?, stillHidden: @escaping () -> Bool, settle: CFTimeInterval = NewsIdlePasses.newsSettle) {
        guard !controller.isLoaded() else { return }
        self.readerPane = readerPane
        #if DEBUG
        if NewsFeedTrace.enabled {
            LoomScreenController.initTrace = { NewsFeedTrace.log(String(format: "screen init %@ %@ %.2f ms", $0, $1, $2 * 1000)) }
        }
        #endif
        let homeSource = LoomScreenSource.bundled(id: "news.home", bundle: .module)
        let readerSource = LoomScreenSource.bundled(id: "news.reader", bundle: .module)
        let ordered = readerPane() != nil ? [readerSource, homeSource] : [homeSource, readerSource]
        ordered.forEach { $0.prepareDocumentOffMain() }
        var waits: [String: Int] = [:]
        let prepared: (LoomScreenSource, String) -> Bool = { source, id in
            if source.isDocumentPrepared { return true }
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
            guard let self, stillHidden(), !self.controller.isLoaded() else { return true }
            self.defersHome = true
            NewsFeedTrace.section("prewarm.load") { self.controller.loadViewIfNeeded(bounds) }
            return true
        }, {
            stillHidden() && readerPane() != nil ? prepared(readerSource, "news.reader") : true
        }, { [weak self] in
            guard let self, stillHidden(), let pane = readerPane() else { return true }
            guard prepared(readerSource, "news.reader") else { return false }
            self.prewarmReader(paneSize: pane)
            return true
        }, {
            stillHidden() ? prepared(homeSource, "news.home") : true
        }, { [weak self] in
            guard let self, stillHidden(), self.home == nil, self.pendingHome == nil else { return true }
            guard prepared(homeSource, "news.home") else { return false }
            self.pendingHome = NewsFeedTrace.section("home.install") { self.makeHome(initialPage: self.model.currentPage, deferred: 3) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, !pending.isLoaded() else { return true }
            Self.traceStep("home.eval", pending) { pending.loadViewIfNeeded(NSRect(x: 0, y: 0, width: bounds.width, height: 1)) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, pending.isLoaded() else { return true }
            Self.traceStep("home.pages", pending) { Self.warm(pending, level: 2) }
            return true
        }, { [weak self] in
            guard let self, stillHidden(), let pending = self.pendingHome, pending.isLoaded() else { return true }
            Self.traceStep("home.tabs", pending) { Self.warm(pending, level: 1) }
            return true
        }, { [weak self] in
            guard let self, stillHidden() else { return true }
            let started = CACurrentMediaTime()
            NewsFeedTrace.section("home.mount") { self.mountPendingHome() }
            NewsFeedTrace.log(String(format: "home.mount %.2f ms", (CACurrentMediaTime() - started) * 1000))
            return true
        }], quiet: NewsIdlePasses.newsQuietInput, settle: settle)
    }

    private func expectReader() {
        guard readerScreen == nil, model.arguments != nil, let pane = readerPane?(),
              NewsFeedTrace.section("reader.expected", { createReader(paneWidth: pane.width) }) != nil else { return }
        reader?.setShown(false)
        setHasReader(true)
    }

    private func ensureHome() {
        if unloaded {
            unloaded = false
            NewsFeedTrace.section("home.restore") {
                model.lists.forEach { $0.feed.placeRestored() }
            }
            if unloadedLists { unloadedLists = false; model.startTransitions(restoring: true) }
            model.resumeFeeds()
            return
        }
        guard home == nil else { return }
        if pendingHome == nil { pendingHome = makeHome(initialPage: model.currentPage) }
        mountPendingHome()
    }

    private func unload() {
        guard !unloaded, !model.isShown, !searchActive, let home, home.view.window == nil else { return }
        if let readerScreen, readerScreen.isLoaded(), readerScreen.view.window != nil { return }
        let started = CACurrentMediaTime()
        let lists = model.lists.map(\.feed).filter { !$0.headersOnly }
        let snapshots = lists.map { $0.takeSnapshot(headers: true) }
        let readerSnapshot = reader?.snapshot()
        if reader != nil, readerSnapshot == nil { NewsFeedTrace.log("unload skipped: reader busy"); return }
        readerScreen?.loomView?.runtime.stopSources()
        reader = nil
        readerScreen = nil
        unloadedLists = !lists.isEmpty
        model.suspendFeeds(lists, snapshots: snapshots)
        unloaded = true
        if unloadedLists { reading.forgetReading() }
        pendingReaderRestore = readerSnapshot
        if readerSnapshot != nil { LoomScreenSource.bundled(id: "news.reader", bundle: .module).prepareDocumentOffMain() }
        LoomCaches.relieveAllocatorSoon(after: 1)
        let all = (snapshots + (readerSnapshot?.pages ?? [])).compactMap { $0 }
        NewsFeedTrace.log("unload \(NewsFeedTrace.ms(from: started)) ms lists \(all.map { "\($0.records.count)/\($0.fullRecords)/\($0.retained.count)" }.joined(separator: " "))")
    }

    private func mountPendingHome() {
        guard home == nil, let pending = pendingHome else { return }
        pendingHome = nil
        mountHome(pending, frame: controller.bounds)
    }

    private static func warm(_ home: LoomScreenController, level: Int) {
        guard let current = home.loomView?.runtime.value(of: "deferred")?.asInt, current > level else { return }
        _ = home.handle("warm", [.int(level)])
    }

    private func makeHome(initialPage: Int, deferred: Int = 0) -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let arguments = model.arguments else { return nil }
        let feeds = NewsHomeFeeds(context: context, arguments: arguments, surface: model.surface, pages: model.lists, avatars: model.avatars, images: model.images) { [weak model] in
            model?.isActiveSurface($0) ?? true
        }
        feeds.onNewPosts = { [weak self] tab in
            if tab == 0 { self?.model.replaceForYou() } else { self?.model.goToTopOfAdded() }
        }
        feeds.hasReader = { [weak model] in model?.stateValue.with(\.hasReader) ?? false }
        feeds.openPost = { [weak self, weak feeds] scope, item in
            guard let self, self.revealReader?() == true, let reader = self.reader else { return false }
            reader.select(item.post, searchPosts: scope == 2 ? feeds?.search?.posts : nil)
            self.model.updateState { $0.selectedPostId = item.post.messageId }
            return true
        }
        self.feeds = feeds
        let actions = NewsHomeActions(
            selectTab: { [weak self] in self?.selectTab($0) },
            reloadFeed: { [weak self] in self?.model.reloadFeed() },
            markAllRead: { [weak self] in self?.model.markAllRead() },
            setMode: { [weak self] in self?.model.changeDisplayMode($0) },
            search: { [weak self] text in
                guard let self else { return }
                if !text.isEmpty, !self.readerSearchQuery.isEmpty { self.reader?.clearQuery(); self.endReaderSearch() }
                self.applySearch(text)
            },
            searchState: { [weak self] focused, animated in
                if focused { self?.showSearch(animated: animated) } else { self?.hideSearch(animated: animated) }
            },
            searchResponder: { [weak self] in self?.context.isInGlobalSearch = $0 }
        )
        let host = NewsFeedHost(
            feeds: feeds,
            actions: actions,
            state: model.displayModeState,
            reading: reading,
            viewed: viewed,
            openSettings: { [weak self] in
                guard let self else { return }
                _ = LoomScreens.open("news.settings", context: self.context, native: ["model": self.model], presentation: .modal)
            },
            jumpToPost: { [weak self] in self?.reader?.jumpToPost(identity: $0) },
            prepareChannel: { [weak self] in self?.reader?.prepareChannelJump(identity: $0) }
        )
        model.onStartTab = { [weak self] index in
            guard let self else { return }
            self.home?.set("page", .int(index))
            self.home?.set("pos", .int(index))
            self.model.selectPage(index)
        }
        model.clockUpdated = { [weak self] now in
            guard let self else { return }
            let value = Value.int(Int(now))
            self.home?.set("now", value)
            self.readerScreen?.set("now", value)
        }
        var initialState = NewsHomeChrome.initialState(standalone: model.standalone)
        for name in ["page", "pos"] { initialState[name] = .int(initialPage) }
        initialState["now"] = .int(Int(context.timestamp))
        initialState["bottomInset"] = .double(Double(controller.containerContentInsets.bottom))
        if deferred > 0 { initialState["deferred"] = .int(deferred) }
        guard let home = NewsFeedTrace.section("home.make", { LoomScreens.make(.bundled(id: "news.home", bundle: .module), environment: environment, account: context, state: initialState, media: feeds.media, layers: NewsRefreshDropMedia.layers, images: feeds.imageSource, hostTextRegistry: feeds.hostText) as? LoomScreenController }) else { return nil }
        _ = home.hostObject("news.feed") { host }
        home.isEmbeddedPage = true
        if model.standalone { home.popFromStack = { [weak self] in self?.pane?.leave() } }
        let reading = self.reading
        home.onEvent = { [weak feeds, weak home] name, _ in
            if name == "resized" { feeds?.viewResized() }
            if name == "releaseSearch" {
                home?.handle("searchClosed")
                feeds?.closeSearch()
            }
        }
        home.pageExternalScroll = { [weak self] event in
            reading.noteUserScroll()
            return self?.routeSearchWheel(event) ?? false
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.probe("home.idle", owner: home) { $0.loomView?.metrics.idleWork }
            home.onStateUpdate = { [weak home] in
                reading.homeUpdated()
                guard let home else { return }
                if let m = home.loomView?.metrics { NewsFeedTrace.span("home.update", ms: m.lastFlush + m.lastLayout + m.lastRender) }
                Self.traceUpdate("home", home, over: 4)
            }
        } else {
            home.onStateUpdate = { reading.homeUpdated() }
        }
        return home
    }

    private func mountHome(_ home: LoomScreenController, frame: NSRect) {
        guard let feeds else { return }
        if !home.isLoaded() { home.set("deferred", .int(0)) }
        NewsFeedTrace.section("home.load") { home.loadViewIfNeeded(frame) }
        Self.traceStep("home.warm", home) { Self.warm(home, level: 0) }
        self.home = home
        pane?.set("mounted", .bool(true))
        NewsFeedTrace.section("home.startTab") { model.resolveStartTab() }
        if let loomView = home.loomView {
            loomView.nativesFollowAncestorScale = true
            loomView.imageReleaseDelay = NewsRowImages.hiddenReleaseDelay
            NewsFeedTrace.section("home.attach") { feeds.attach(view: loomView) }
        }
    }

    private static func traceStep(_ tag: StaticString, _ screen: LoomScreenController, _ body: () -> Void) {
        guard NewsFeedTrace.enabled else { return body() }
        let started = CACurrentMediaTime()
        NewsFeedTrace.section(tag, body)
        traceUpdate("\(tag) \(NewsFeedTrace.ms(from: started, digits: 2)) ms,", screen)
    }

    private static func traceUpdate(_ step: String, _ screen: LoomScreenController, over threshold: Double = 0) {
        guard NewsFeedTrace.enabled, let m = screen.loomView?.metrics, m.lastFlush + m.lastLayout + m.lastRender >= threshold else { return }
        NewsFeedTrace.log(String(format: "%@ update flush %.2f layout %.2f render %.2f elements %d layers %d created %d texts %d", step, m.lastFlush, m.lastLayout, m.lastRender, m.elements, m.liveLayers, m.createdLayers, m.textLayouts))
    }

    private func searchInReader(_ query: String) {
        guard query != readerSearchQuery else { return }
        if query.isEmpty { endReaderSearch(); return }
        if readerSearchQuery.isEmpty {
            if home?.currentState["query"]?.text.isEmpty == false { home?.set("query", .string("")) }
            applySearch("")
            hideSearch(animated: true)
        }
        readerSearchQuery = query
    }

    private func endReaderSearch() {
        guard !readerSearchQuery.isEmpty else { return }
        readerSearchQuery = ""
        reader?.clearSearch()
        if !searchActive { model.setSearchVisible(false) }
    }

    private func applySearch(_ text: String) {
        if searchQuery != text { reader?.clearSearch() }
        searchQuery = text
        if searchActive { home?.handle("search", [.string(text)]) }
    }

    private func routeSearchWheel(_ event: NSEvent) -> Bool {
        guard !routingWheel, searchActive, let loomView = home?.loomView, loomView.window === event.window,
              let searchTop = loomView.runtime.value(of: "searchTop")?.asDouble,
              loomView.convert(event.locationInWindow, from: nil).y < searchTop,
              let scroll = loomView.scrollElement(id: "posts") else { return false }
        routingWheel = true
        loomView.scrollWheel(with: event, scrolling: scroll)
        routingWheel = false
        return true
    }

    private func selectTab(_ index: Int) {
        model.noteUserSelectedTab(index)
        if index == model.currentPage {
            model.scrollActiveListToTop()
        } else {
            reading.willSwitchTab(to: index)
            NewsFeedTrace.section("selectPage") { model.selectPage(index) }
        }
    }

    private func showSearch(animated: Bool) {
        guard !searchActive, controller.isLoaded(), let feeds, let home else { return }
        _ = feeds.openSearch()
        searchActive = true
        model.searchLink = NewsFeedModel.SearchLink(
            presentation: { [weak home] in _ = home?.handle("presentation", $0) },
            tracking: { [weak home] in _ = home?.handle("tracking", [.bool($0), .bool($1)]) },
            closeReveal: { [weak home] in home?.loomView?.closeReveal() }
        )
        home.handle("searchOpen", [.int(feeds.searchSession)])
        home.handle("searching", [.bool(true), .bool(animated)])
        model.setSearchVisible(true)
        model.updatePill(animated: animated)
        home.handle("presentation", NewsSearchFeed.presentationArguments(state: model.stateValue.with { $0 }))
        model.trackNewsReading()
        home.handle("search", [.string(searchQuery)])
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(true), .bool(animated)])
    }

    private func hideSearch(animated: Bool) {
        guard searchActive, let home else { return }
        searchActive = false
        reader?.clearSearch()
        model.searchLink = nil
        home.handle("pagesGone", [.bool(false)])
        home.handle("dismiss")
        home.handle("searching", [.bool(false), .bool(animated)])
        model.setSearchVisible(false)
        model.updatePill(animated: animated)
        home.handle("searchMode", [.bool(animated)])
        home.handle("searchPanel", [.bool(false), .bool(animated)])
        model.searchDidClose()
    }

    private func cancelSearchOnEscape() -> KeyHandlerResult {
        guard context.layout != .minimisize else { return .rejected }
        if !readerSearchQuery.isEmpty || reader?.hasQuery == true {
            reader?.clearQuery()
            endReaderSearch()
            return .invoked
        }
        return paneKey("clear")
    }

    private func paneKey(_ key: String) -> KeyHandlerResult {
        home?.loomView?.handleTaking("paneKey", [.string(key)]) == true ? .invoked : .rejected
    }

    private func escape() -> KeyHandlerResult { context.layout == .minimisize ? .invoked : paneKey("escape") }

    private func prepare() {
        reading.expectPlacement()
        unloadTimer.cancel()
        expectReader()
        ensureHome()
        setHomeListsShown(true)
        home?.handle("pinchReset", [])
        home?.handle("opened", [])
    }

    private func activate() {
        model.isShown = true
        model.didAppear()
        reading.appeared()
        context.window.set(handler: { [weak self] _ in self?.cancelSearchOnEscape() ?? .rejected }, with: self, for: .Escape, priority: .high)
        context.window.set(handler: { [weak self] _ in self?.escape() ?? .invokeNext }, with: self, for: .Escape, priority: .low)
        context.window.set(handler: { [weak self] _ in self?.paneKey("tab") ?? .rejected }, with: self, for: .Tab, priority: .high)
    }

    private func hide() {
        context.window.removeAllHandlers(for: self)
        model.willDisappear()
        home?.handle("pinchCancel", [])
    }

    private func suspend() {
        model.isShown = false
        model.didDisappear()
        setHomeListsShown(false)
        if readerScreen == nil { pendingReaderRestore = nil }
        if NewsUnload.enabled, controller.isLoaded() { unloadTimer.schedule(after: NewsUnload.delay) }
    }

}


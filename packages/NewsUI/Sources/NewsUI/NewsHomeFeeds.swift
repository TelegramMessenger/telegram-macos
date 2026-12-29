import ChatCore
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import TelegramCore
import TelegramUtils
import LoomUI
import NewsRules
import SwiftSignalKit
import TelegramContext
import PlatformServices; import FoundationUtils

public final class NewsHomeFeeds {
    private static var live: [() -> NewsHomeFeeds?] = []
    public static func dropTarget(in window: PlatformWindow, atWindowPoint point: NSPoint) -> (message: EngineRawMessage, chat: EngineRawPeer, rect: NSRect)? {
        guard let hit = window.host(at: point) else { return nil }
        return sequence(first: hit, next: \.parentHost).compactMap { view in
            (view as? LoomView).flatMap { loom in live.compactMap({ $0() }).first { $0.surface.view === loom }.flatMap { NewsFeedRows.peerDropTarget(in: loom, atWindowPoint: point, rows: $0.rows(forKey:)) } }
        }.first
    }
    private let context: any AccountContextProtocol
    private let arguments: NewsArguments
    private let surface: NewsLoomSurface
    private let pages: [NewsFeedPage]
    private let avatars: any LoomPeerAvatarSource
    private let images: NewsRowImages
    private let isActive: (Int) -> Bool
    private(set) var search: NewsSearchFeed?
    private(set) var searchSession = 0
    var onNewPosts: (Int) -> Void = { _ in }
    var openPost: ((Int, NewsPostRowItem) -> Bool)?
    var hasReader: () -> Bool = { false }

    init(context: any AccountContextProtocol, arguments: NewsArguments, surface: NewsLoomSurface, pages: [NewsFeedPage], avatars: any LoomPeerAvatarSource, images: NewsRowImages, isActive: @escaping (Int) -> Bool) {
        self.context = context
        self.arguments = arguments
        self.surface = surface
        self.pages = pages
        self.avatars = avatars
        self.images = images
        self.isActive = isActive
        for page in pages {
            let tab = page.tab
            page.feed.rows.animatesMorph = { [weak self] in
                self?.isActive(tab) ?? true
            }
        }
        Self.live.removeAll { $0() == nil }
        Self.live.append { [weak self] in self }
    }

    static func liveMenu(_ key: Int) -> Value {
        for box in live {
            if let rows = box()?.rows(forKey: key) { return rows.menu(key) }
        }
        return .list([])
    }

    var hostText: LoomHostText {
        arguments.postContentCache.hostText
    }

    private(set) lazy var imageSource: LoomImageSource = NewsDrawnImages(base: images, drawn: AppActions.perform(.newsDrawnImageSource, context))

    func rows(forKey key: Int) -> NewsFeedRows? {
        let scope = NewsFeedRows.scope(of: key)
        if pages.indices.contains(scope) {
            return pages[scope].feed.rows
        }
        return scope == 2 ? search?.rows : nil
    }

    func attach(view: LoomView) {
        surface.view = view
        view.allowsRevealDirection = { [weak self] _ in self?.allowsReveal() ?? true }
        for page in pages { page.feed.viewAttached() }
        search?.rows.view = view
        resizedWidth = view.bounds.width
        installHeightHint(view)
    }

    private func installHeightHint(_ view: LoomView?) {
        view?.rowHeightHint = { [weak self] _, row in
            NewsFeedRows.heightHint(row) ?? NewsReadingChannel.listRowHeight(row) ?? self?.modelHeight(row)
        }
    }

    private func modelHeight(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, record["kind"] != nil, let key = record["key"]?.asInt, let item = rows(forKey: key)?.row(forKey: key) else { return nil }
        return item.height
    }

    private static let offscreenRemeasureDelay: Double = 0.15
    private var resizedWidth: CGFloat = 0
    private lazy var offscreenRemeasure = NewsDeadlineTimer { [weak self] in self?.remeasureOffscreenRows() }

    private var allRows: [NewsFeedRows] { pages.map(\.feed.rows) + [search?.rows].compactMap { $0 } }

    func viewResized() {
        let started = ProcessInfo.processInfo.systemUptime
        let width = surface.bounds.width
        if width != resizedWidth {
            resizedWidth = width
            deferOffscreenRows()
        }
        let defers = offscreenRemeasure.isArmed
        for page in pages where !defers || isActive(page.tab) {
            page.viewResized()
        }
        if !defers || isActive(2) {
            search?.viewResized()
        }
        NewsFeedTrace.log("resize \(surface.bounds.size) defers \(defers) \(NewsFeedTrace.ms(from: started, digits: 2)) ms")
    }

    private func deferOffscreenRows() {
        for rows in allRows {
            rows.defersOffscreenWidth = true
        }
        offscreenRemeasure.schedule(after: NewsHomeFeeds.offscreenRemeasureDelay)
    }

    private func remeasureOffscreenRows() {
        if surface.view?.isLiveResizing == true {
            offscreenRemeasure.schedule(after: NewsHomeFeeds.offscreenRemeasureDelay)
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        for rows in allRows {
            rows.defersOffscreenWidth = false
        }
        for page in pages {
            page.remeasureOffscreenRows()
        }
        if let search {
            search.rows.keepingScrollPosition {
                search.viewResized()
                search.rows.republish?()
            }
        }
        NewsFeedTrace.log("resize settled \(surface.bounds.size) \(NewsFeedTrace.ms(from: started, digits: 2)) ms")
    }

    func openSearch() -> NewsSearchFeed {
        images.retain(rows: [], scope: 2)
        let feed = NewsSearchFeed(context: context, arguments: arguments, surface: surface, avatars: avatars, images: images, session: searchSession + 1)
        feed.rows.animatesMorph = { [weak self] in
            self?.isActive(2) ?? true
        }
        feed.rows.view = surface.view
        search = feed
        searchSession += 1
        return feed
    }

    func closeSearch() {
        search = nil
        images.retain(rows: [], scope: 2)
    }

    private func allowsReveal() -> Bool {
        let rows = pages.first { isActive($0.tab) }?.feed.rows ?? (isActive(2) ? search?.rows : nil)
        return rows?.allowsReveal() ?? true
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            let owner: NewsFeedRows?
            if source.hasPrefix("news-body:") {
                owner = source.split(separator: ":").last.flatMap { Int($0) }.flatMap { self.rows(forKey: $0) }
            } else {
                owner = self.pages.first?.feed.rows
            }
            return owner?.media(element, changed)
        }
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case let .newsListPill(tab): return page(tab)?.subscribe(\.pill, update: update) ?? {}
        case let .newsListChrome(tab): return page(tab)?.subscribe(\.chrome, update: update) ?? {}
        case let .newsListEdge(tab): return page(tab)?.subscribe(\.edge, update: update) ?? {}
        case let .newsListRefresh(tab): return page(tab)?.subscribe(\.refresh, update: update) ?? {}
        case let .newsListRows(tab):
            let view = call.origin as? LoomView
            installHeightHint(view)
            return page(tab)?.feed.subscribe(view: view, update: update) ?? {}
        case let .newsListAvatars(tab): return page(tab)?.feed.subscribeAvatars(update: update) ?? {}
        case let .newsSearchRows(session): return searchSubscription(session, update) { $0.subscribe(view: call.origin as? LoomView, update: update) }
        case let .newsSearchAvatars(session): return searchSubscription(session, update) { $0.subscribeAvatars(update: update) }
        case let .newsSearchResults(request, limit, delay):
            guard let query = request?["query"]?.asString, !query.isEmpty, let attempt = request?["attempt"]?.asInt,
                  let limit = Int32(exactly: limit), limit > 0, delay >= 0, delay.isFinite else { return {} }
            return (newsSearchResults(context: context, query: query, limit: limit, delay: delay) |> deliverOnMainQueue).startStrict(next: { [weak self] results in
                if let feed = self?.search { update(feed.receive(results, attempt: attempt)) }
            }).dispose
        default: return {}
        }
    }

    func perform(_ request: LoomActionRequest) {
        switch request.fields {
        case let .newsListOpenNewPosts(tab):
            NewsFeedTrace.log("open new posts tab \(tab) by \(Self.describeTrigger(Platform.current.input.currentEvent))")
            onNewPosts(tab)
        case let .newsListRowAction(key): rows(forKey: key)?.activate(key)
        case let .newsListFeedback(key, action): rows(forKey: key)?.feedback(key, action)
        case let .newsListOpen(key):
            guard let item = rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem, !item.isLeaving else { return }
            if openPost?(NewsFeedRows.scope(of: key), item) != true { item.open() }
        case let .newsListMenuPick(key, action): rows(forKey: key)?.menuPick(key, action)
        case let .newsListOpenTile(key, index): rows(forKey: key)?.openTile(key, index)
        case let .newsListOpenPeer(key): rows(forKey: key)?.openPeer(key)
        case let .newsListSwipe(key, action): rows(forKey: key)?.swipe(key, action)
        case let .newsListInterest(key, id): rows(forKey: key)?.interest(key, Int32(clamping: id))
        case let .newsSearchPresent(version): search?.present(version: version)
        case let .newsSearchLayout(mode, overrides, expanded, scope):
            guard let mode = NewsDisplayMode(rawValue: mode) else { return }
            let rowModes = Dictionary(uniqueKeysWithValues: overrides.compactMap { id, v in v.asInt.flatMap(NewsDisplayMode.init(rawValue:)).map { (id, $0) } })
            search?.layout(NewsSearchPresentation(mode: mode, rowModes: rowModes, expandedText: Set(expanded.compactMap(\.asString)), scope: scope, locksDisplayMode: hasReader()))
        case let .newsSearchTrack(active, activity): search?.track(active: active, activity: activity)
        default: break
        }
    }

    func join(_ key: Int, forNews: Bool, call: LoomCall) {
        guard let post = (rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem)?.post else { return call.fail("cancelled") }
        let title = Value.string(post.channelTitle), peerId = post.peer.id, peers = context.engine.peers
        let request = peers.joinChannel(peerId: peerId, hash: nil, forNews: forNews) |> take(1)
            |> mapToSignal { result -> Signal<Value, JoinChannelError> in
                guard case .joined = result else { return .single(.null) }
                if forNews { return .single(title) }
                return peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: PeerMuteRules.Change.forever.muteInterval)
                    |> castError(JoinChannelError.self) |> map { _ in title } |> then(.single(title)) |> take(1)
            }
        call.waiveTimeout()
        call.onCancel((request |> deliverOnMainQueue).start(next: { call.reply($0) }, error: { [context] in
            presentJoinChannelError($0, context: context)
            call.fail("cancelled")
        }).dispose)
    }

    private func page(_ tab: Int) -> NewsFeedPage? { pages.indices.contains(tab) ? pages[tab] : nil }

    private func searchSubscription(_ session: Int, _ update: (Value) -> Void, _ subscribe: (NewsSearchFeed) -> () -> Void) -> () -> Void {
        guard session != 0, session == searchSession, let search else {
            update(.list([]))
            return {}
        }
        return subscribe(search)
    }

    private static func describeTrigger(_ event: PlatformInputEvent?) -> String {
        guard let e = event else { return "no event" }
        let age = (ProcessInfo.processInfo.systemUptime - e.timestamp) * 1000
        return String(format: "event type %@ %.0f ms ago window %d at %@ mouse %@ buttons %lu", "\(e.kind)", age, e.hostWindow?.windowNumber ?? -1, "\(e.locationInWindow)", "\(Platform.current.input.mouseLocation)", Platform.current.input.pressedMouseButtons)
    }
}

final class NewsFeedHost: LoomScreenLibrary, LoomAppDataHost {
    private let feeds: NewsHomeFeeds, actions: NewsHomeActions, state: Signal<Value, NoError>?, reading: NewsReadingChannel?, viewed: NewsViewedStore?
    private let openSettings: (() -> Void)?, jumpToPost: ((String) -> Void)?, prepareChannel: ((String) -> Void)?, prepareMode: (() -> Void)?, readerMatches: ((String, @escaping (Value) -> Void) -> () -> Void)?

    init(feeds: NewsHomeFeeds, actions: NewsHomeActions, state: Signal<Value, NoError>? = nil, reading: NewsReadingChannel? = nil, viewed: NewsViewedStore? = nil, openSettings: (() -> Void)? = nil, jumpToPost: ((String) -> Void)? = nil, prepareChannel: ((String) -> Void)? = nil, prepareMode: (() -> Void)? = nil, readerMatches: ((String, @escaping (Value) -> Void) -> () -> Void)? = nil) {
        self.feeds = feeds; self.actions = actions; self.state = state; self.reading = reading; self.viewed = viewed
        self.openSettings = openSettings; self.jumpToPost = jumpToPost; self.prepareChannel = prepareChannel; self.prepareMode = prepareMode; self.readerMatches = readerMatches
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.media, screen.layers, screen.images, screen.hostTextRegistry) = (feeds.media, NewsRefreshDropMedia.layers, feeds.imageSource, feeds.hostText)
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case .newsHomeState: return state.map { ($0 |> deliverOnMainQueue).start(next: update).dispose } ?? {}
        case .newsHomeReading: return reading?.observeReading(call: call, update: update) ?? {}
        case .newsHomeReadingEdge: return reading?.observeReadingEdge(call: call, update: update) ?? {}
        case .newsHomeViewedVersion: return viewed?.observe { update(.int($0)) } ?? {}
        case let .newsHomeReaderMatches(query): return readerMatches?(query, update) ?? {}
        default: return feeds.observe(request, call: call, update: update)
        }
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case let .newsHomeSelectTab(index): actions.selectTab(index)
        case .newsHomeReloadFeed: actions.reloadFeed?()
        case .newsHomeMarkAllRead: actions.markAllRead?()
        case let .newsHomeSetMode(mode): if let mode = NewsDisplayMode(rawValue: mode) { actions.setMode(mode) }
        case .newsHomePrepareMode: prepareMode?()
        case let .newsHomeSearch(text): actions.search(text)
        case let .newsHomeSearchState(focused, animated): actions.searchState?(focused, animated)
        case let .newsHomeSearchResponder(responder): actions.searchResponder?(responder)
        case .newsHomeOpenSettings: openSettings?()
        case let .newsHomeJumpToPost(identity): jumpToPost?(identity)
        case let .newsHomePrepareChannel(identity): prepareChannel?(identity)
        case .newsHomeChannelsReplaced: reading?.channelsReplaced()
        case .newsHomeRevealReading: reading?.revealReading()
        default: feeds.perform(request)
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case let .newsListJoin(key, forNews) = request.fields else { return call.fail("unsupported") }
        feeds.join(key, forNews: forNews, call: call)
    }
}

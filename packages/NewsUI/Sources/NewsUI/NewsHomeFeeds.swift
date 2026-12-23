import Foundation
import LoomAppKit
import InputDataUI
import LoomCore
import Postbox
import TelegramCore
import TelegramUtils
import LoomUI
import SwiftSignalKit
import TelegramContext
import PlatformServices; import FoundationUtils

public final class NewsHomeFeeds {
    private static var live: [() -> NewsHomeFeeds?] = []
    public static func dropTarget(in window: Window, atWindowPoint point: NSPoint) -> (message: Message, chat: Peer, rect: NSRect)? {
        guard let content = window.contentView, let frame = content.superview, let hit = content.hitTest(frame.convert(point, from: nil)) else { return nil }
        return sequence(first: hit, next: \.superview).compactMap { view in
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
        view?.runtime.rowHeightHint = { [weak self] _, row in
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

    func observe(_ name: String, args: [Value], call: LoomCall, update: @escaping (Value) -> Void) -> (() -> Void)? {
        switch name {
        case "newsList.pill": return pageSubscription(args) { $0.subscribe(\.pill, update: update) }
        case "newsList.chrome": return pageSubscription(args) { $0.subscribe(\.chrome, update: update) }
        case "newsList.edge": return pageSubscription(args) { $0.subscribe(\.edge, update: update) }
        case "newsList.refresh": return pageSubscription(args) { $0.subscribe(\.refresh, update: update) }
        case "newsList.rows":
            let view = call.origin as? LoomView
            installHeightHint(view)
            return pageSubscription(args) { $0.feed.subscribe(view: view, update: update) }
        case "newsList.avatars": return pageSubscription(args) { $0.feed.subscribeAvatars(update: update) }
        case "newsSearch.rows": return searchSubscription(args, update) { $0.subscribe(view: call.origin as? LoomView, update: update) }
        case "newsSearch.avatars": return searchSubscription(args, update) { $0.subscribeAvatars(update: update) }
        default: return nil
        }
    }

    func receiveSearch(query: String, entries: [EngineFeedEntry]?, messages: [MessageId: Message], peers: [PeerId: Peer], attempt: Int) -> Value? {
        guard let feed = search else { return nil }
        guard let entries else { return feed.receive(.failed(query: query), attempt: attempt) }
        if entries.isEmpty { return feed.receive(.posts(query: query, posts: []), attempt: attempt) }
        let resolved = NewsResolvedMessages(ids: entries.flatMap { $0.messageIds }, messages: messages, peers: peers)
        return feed.receive(.posts(query: query, posts: newsPosts(entries, resolved: resolved)), attempt: attempt)
    }

    func perform(_ name: String, args: [Value]) -> Bool {
        switch name {
        case "newsList.openNewPosts":
            guard let tab = args.first?.asInt else { return true }
            NewsFeedTrace.log("open new posts tab \(tab) by \(Self.describeTrigger(Platform.current.input.nativeEvent))")
            onNewPosts(tab)
        case "newsList.rowAction": if let key = args[0].asInt { rows(forKey: key)?.activate(key) }
        case "newsList.feedback": if let key = args[0].asInt, let act = args[1].asString { rows(forKey: key)?.feedback(key, act) }
        case "newsList.open":
            guard let key = args[0].asInt, let item = rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem, !item.isLeaving else { return true }
            if openPost?(NewsFeedRows.scope(of: key), item) != true { item.open() }
        case "newsList.menuPick": if let key = args[0].asInt, let act = args[1].asString { rows(forKey: key)?.menuPick(key, act) }
        case "newsList.openTile": if let key = args[0].asInt, let idx = args[1].asInt { rows(forKey: key)?.openTile(key, idx) }
        case "newsList.openPeer": if let key = args[0].asInt { rows(forKey: key)?.openPeer(key) }
        case "newsList.swipe": if let key = args[0].asInt, let act = args[1].asString { rows(forKey: key)?.swipe(key, act) }
        case "newsList.interest": if let key = args[0].asInt, let id = args[1].asInt { rows(forKey: key)?.interest(key, Int32(clamping: id)) }
        case "newsSearch.present": search?.present(version: args[0].asInt)
        case "newsSearch.layout":
            guard let mode = args[0].asInt.flatMap(NewsDisplayMode.init(rawValue:)),
                  case let .record(overrides) = args[1], let expanded = args[2].asList, let scope = args[3].asInt else { return true }
            let rowModes = Dictionary(uniqueKeysWithValues: overrides.compactMap { id, v in v.asInt.flatMap(NewsDisplayMode.init(rawValue:)).map { (id, $0) } })
            search?.layout(NewsSearchPresentation(mode: mode, rowModes: rowModes, expandedText: Set(expanded.compactMap(\.asString)), scope: scope, locksDisplayMode: hasReader()))
        case "newsSearch.track": search?.track(active: args[0].isTruthy, activity: args[1].isTruthy)
        default: return false
        }
        return true
    }

    func joinTarget(key: Int) -> (peerId: Int64, title: String)? {
        guard let item = rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem else { return nil }
        return (item.post.peer.id.toInt64(), item.post.peer.displayTitle)
    }

    private func pageSubscription(_ args: [Value], _ subscribe: (NewsFeedPage) -> () -> Void) -> () -> Void {
        guard let tab = args.first?.asInt, pages.indices.contains(tab) else { return {} }
        return subscribe(pages[tab])
    }

    private func searchSubscription(_ args: [Value], _ update: (Value) -> Void, _ subscribe: (NewsSearchFeed) -> () -> Void) -> () -> Void {
        guard let session = args.first?.asInt, session != 0, session == searchSession, let search else {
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

final class NewsFeedHost: LoomScreenLibrary {
    private let feeds: NewsHomeFeeds, actions: NewsHomeActions, state: Signal<Value, NoError>?, reading: NewsReadingChannel?, viewed: NewsViewedStore?
    private let openSettings: (() -> Void)?, jumpToPost: ((String) -> Void)?, prepareChannel: ((String) -> Void)?, prepareMode: (() -> Void)?, readerMatches: ((String, @escaping (Value) -> Void) -> () -> Void)?

    init(feeds: NewsHomeFeeds, actions: NewsHomeActions, state: Signal<Value, NoError>? = nil, reading: NewsReadingChannel? = nil, viewed: NewsViewedStore? = nil, openSettings: (() -> Void)? = nil, jumpToPost: ((String) -> Void)? = nil, prepareChannel: ((String) -> Void)? = nil, prepareMode: (() -> Void)? = nil, readerMatches: ((String, @escaping (Value) -> Void) -> () -> Void)? = nil) {
        self.feeds = feeds; self.actions = actions; self.state = state; self.reading = reading; self.viewed = viewed
        self.openSettings = openSettings; self.jumpToPost = jumpToPost; self.prepareChannel = prepareChannel; self.prepareMode = prepareMode; self.readerMatches = readerMatches
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.media, screen.layers, screen.images, screen.hostTextRegistry) = (feeds.media, NewsRefreshDropMedia.layers, feeds.imageSource, feeds.hostText)
    }

    func observe(_ name: String, args: [Value], call: LoomCall, update: @escaping (Value) -> Void) -> (() -> Void)? {
        switch name {
        case "newsHome.state": return state.map { ($0 |> deliverOnMainQueue).start(next: update).dispose }
        case "newsHome.reading": return reading?.observeReading(call: call, update: update)
        case "newsHome.readingEdge": return reading?.observeReadingEdge(call: call, update: update)
        case "newsHome.viewedVersion": return viewed.map { ($0.changes |> map { Value.int($0) } |> deliverOnMainQueue).start(next: update).dispose }
        case "newsHome.readerMatches": return readerMatches?(args[0].text, update)
        default: return feeds.observe(name, args: args, call: call, update: update)
        }
    }

    func perform(_ name: String, args: [Value], call: LoomCall) -> Bool {
        switch name {
        case "newsHome.selectTab": if let i = args[0].asInt, i == 0 || i == 1 { actions.selectTab(i) }
        case "newsHome.reloadFeed": actions.reloadFeed?()
        case "newsHome.markAllRead": actions.markAllRead?()
        case "newsHome.setMode": if let raw = args[0].asInt, let m = NewsDisplayMode(rawValue: raw) { actions.setMode(m) }
        case "newsHome.prepareMode": prepareMode?()
        case "newsHome.search": actions.search(args[0].text)
        case "newsHome.searchState": actions.searchState?(args[0].isTruthy, args[1].isTruthy)
        case "newsHome.searchResponder": actions.searchResponder?(args[0].isTruthy)
        case "newsHome.openSettings": openSettings?()
        case "newsHome.jumpToPost": jumpToPost?(args[0].text)
        case "newsHome.prepareChannel": prepareChannel?(args[0].text)
        case "newsHome.channelsReplaced": reading?.channelsReplaced()
        case "newsHome.revealReading": reading?.revealReading()
        default: return feeds.perform(name, args: args)
        }
        return true
    }

    func receiveSearch(_ query: String, _ entries: [EngineFeedEntry]?, _ messages: [MessageId: Message], _ peers: [PeerId: Peer], _ attempt: Int) -> Value? { feeds.receiveSearch(query: query, entries: entries, messages: messages, peers: peers, attempt: attempt) }
    func joinTarget(key: Int) -> (peerId: Int64, title: String)? { feeds.joinTarget(key: key) }
}

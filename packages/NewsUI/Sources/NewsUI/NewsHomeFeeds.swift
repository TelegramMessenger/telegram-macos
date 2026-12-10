import Cocoa
import AvatarUI
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext

final class NewsHomeFeeds {
    private let context: any AccountContextProtocol
    private let arguments: NewsArguments
    private let surface: NewsLoomSurface
    private let pages: [NewsListLoomLibrary.Page]
    private let avatars: LoomPeerAvatars
    private let images: NewsRowImages
    private let isActive: (Int) -> Bool
    private(set) var search: NewsSearchFeed?
    private(set) var searchSession = 0
    var onNewPosts: (Int) -> Void = { _ in }
    var openPost: ((Int, NewsPostRowItem) -> Bool)?
    var hasReader: () -> Bool = { false }

    init(context: any AccountContextProtocol, arguments: NewsArguments, surface: NewsLoomSurface, pages: [NewsListLoomLibrary.Page], avatars: LoomPeerAvatars, images: NewsRowImages, isActive: @escaping (Int) -> Bool) {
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
    }

    var hostText: LoomHostText {
        arguments.postContentCache.hostText
    }

    private lazy var drawnImages: LoomImageSource = NewsDrawnImages(base: images, drawn: AppActions.perform(.newsDrawnImageSource, context))

    var imageSource: LoomImageSource {
        return drawnImages
    }

    func rows(forKey key: Int) -> NewsFeedRows? {
        let scope = NewsFeedRows.scope(of: key)
        if pages.indices.contains(scope) {
            return pages[scope].feed.rows
        }
        return scope == 2 ? search?.rows : nil
    }

    func attach(view: LoomView) {
        surface.view = view
        view.allowsRevealDirection = { [weak self] _ in
            self?.allowsReveal() ?? true
        }
        view.peerDropTargets = { [weak self, weak view] point in
            guard let self, let view else { return nil }
            return NewsFeedRows.peerDropTarget(in: view, atWindowPoint: point, rows: self.rows(forKey:))
        }
        for page in pages {
            page.feed.viewAttached()
        }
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
    private var offscreenRemeasure: DispatchWorkItem?

    func viewResized() {
        let started = CACurrentMediaTime()
        let width = surface.bounds.width
        if width != resizedWidth {
            resizedWidth = width
            deferOffscreenRows()
        }
        let defers = offscreenRemeasure != nil
        for page in pages where !defers || isActive(page.tab) {
            page.viewResized()
        }
        if !defers || isActive(2) {
            search?.viewResized()
        }
        NewsFeedTrace.log("resize \(surface.bounds.size) defers \(defers) \(String(format: "%.2f", (CACurrentMediaTime() - started) * 1000)) ms")
    }

    private func deferOffscreenRows() {
        for page in pages {
            page.feed.rows.defersOffscreenWidth = true
        }
        search?.rows.defersOffscreenWidth = true
        scheduleOffscreenRemeasure()
    }

    private func scheduleOffscreenRemeasure() {
        offscreenRemeasure?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.remeasureOffscreenRows()
        }
        offscreenRemeasure = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NewsHomeFeeds.offscreenRemeasureDelay, execute: work)
    }

    private func remeasureOffscreenRows() {
        if surface.view?.isLiveResizing == true {
            scheduleOffscreenRemeasure()
            return
        }
        let started = CACurrentMediaTime()
        offscreenRemeasure = nil
        for page in pages {
            page.feed.rows.defersOffscreenWidth = false
        }
        search?.rows.defersOffscreenWidth = false
        for page in pages {
            page.remeasureOffscreenRows()
        }
        if let search {
            search.rows.keepingScrollPosition {
                search.viewResized()
                search.rows.republish?()
            }
        }
        NewsFeedTrace.log("resize settled \(surface.bounds.size) \(String(format: "%.2f", (CACurrentMediaTime() - started) * 1000)) ms")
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
        for page in pages where isActive(page.tab) {
            return page.feed.rows.allowsReveal()
        }
        if isActive(2), let search {
            return search.rows.allowsReveal()
        }
        return true
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            let owner: NewsFeedRows?
            if source.hasPrefix("news-body:") || source.hasPrefix("news-preview:") {
                owner = source.split(separator: ":").last.flatMap { Int($0) }.flatMap { self.rows(forKey: $0) }
            } else {
                owner = self.pages.first?.feed.rows
            }
            return owner?.media(element, changed)
        }
    }

    func register(into libraries: LoomLibraries) {
        libraries.implementSource("newsList.pill") { [weak self] args, _, update in
            self?.pageSubscription(args) { $0.subscribePill(update) } ?? {}
        }
        libraries.implement("newsList.pillAccessibilityLabel") { args in
            NewsListLoomLibrary.pillAccessibilityLabel(args[0].text)
        }
        libraries.implementSource("newsList.chrome") { [weak self] args, _, update in
            self?.pageSubscription(args) { $0.subscribeChrome(update) } ?? {}
        }
        libraries.implementSource("newsList.edge") { [weak self] args, _, update in
            self?.pageSubscription(args) { $0.subscribeEdge(update) } ?? {}
        }
        libraries.implementSource("newsList.refresh") { [weak self] args, _, update in
            self?.pageSubscription(args) { $0.subscribeRefresh(update) } ?? {}
        }
        libraries.implementSource("newsList.rows") { [weak self] args, call, update in
            let view = call.origin as? LoomView
            self?.installHeightHint(view)
            return self?.pageSubscription(args) { $0.feed.subscribe(view: view, update: update) } ?? {}
        }
        libraries.implementSource("newsList.avatars") { [weak self] args, _, update in
            self?.pageSubscription(args) { $0.feed.subscribeAvatars(update: update) } ?? {}
        }
        libraries.implementAction("newsList.openNewPosts") { [weak self] args, _ in
            guard let tab = args.first?.asInt else { return }
            self?.onNewPosts(tab)
        }
        libraries.implementAction("newsList.rowAction") { [weak self] args, _ in
            guard let key = args[0].asInt else { return }
            self?.rows(forKey: key)?.activate(key)
        }
        libraries.implementAction("newsList.feedback") { [weak self] args, _ in
            guard let key = args[0].asInt, let action = args[1].asString else { return }
            self?.rows(forKey: key)?.feedback(key, action)
        }
        libraries.implementAction("newsList.open") { [weak self] args, _ in
            guard let self, let key = args[0].asInt,
                  let item = self.rows(forKey: key)?.row(forKey: key) as? NewsPostRowItem,
                  !item.isLeaving else { return }
            if self.openPost?(NewsFeedRows.scope(of: key), item) != true {
                item.open()
            }
        }
        libraries.implement("newsList.menu") { [weak self] args in
            guard let key = args[0].asInt else { return .list([]) }
            return self?.rows(forKey: key)?.menu(key) ?? .list([])
        }
        libraries.implementAction("newsList.menuPick") { [weak self] args, _ in
            guard let key = args[0].asInt, let action = args[1].asString else { return }
            self?.rows(forKey: key)?.menuPick(key, action)
        }
        libraries.implementAction("newsList.openTile") { [weak self] args, _ in
            guard let key = args[0].asInt, let index = args[1].asInt else { return }
            self?.rows(forKey: key)?.openTile(key, index)
        }
        libraries.implementAction("newsList.openPeer") { [weak self] args, _ in
            guard let key = args[0].asInt else { return }
            self?.rows(forKey: key)?.openPeer(key)
        }
        libraries.implementAction("newsList.swipe") { [weak self] args, _ in
            guard let key = args[0].asInt, let action = args[1].asString else { return }
            self?.rows(forKey: key)?.swipe(key, action)
        }
        libraries.implementAction("newsList.interest") { [weak self] args, _ in
            guard let key = args[0].asInt, let id = args[1].asInt else { return }
            self?.rows(forKey: key)?.interest(key, Int32(clamping: id))
        }
        registerSearch(into: libraries)
    }

    private func pageSubscription(_ args: [Value], _ subscribe: (NewsListLoomLibrary.Page) -> () -> Void) -> () -> Void {
        guard let tab = args.first?.asInt, pages.indices.contains(tab) else { return {} }
        return subscribe(pages[tab])
    }

    private func registerSearch(into libraries: LoomLibraries) {
        let service = arguments.service
        libraries.implementSource("newsSearch.results") { [weak self] args, _, update in
            guard case let .record(request) = args[0], let query = request["query"]?.asString, !query.isEmpty,
                  let attempt = request["attempt"]?.asInt,
                  let limit = args[1].asInt.flatMap(Int32.init(exactly:)), limit > 0,
                  let delay = args[2].asDouble, delay >= 0, delay.isFinite else { return {} }
            let signal = newsSearchResults(service: service, query: query, limit: limit, delay: delay)
            let disposable = (signal |> deliverOnMainQueue).startStrict(next: { result in
                guard let feed = self?.search else { return }
                update(feed.receive(result, attempt: attempt))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("newsSearch.rows") { [weak self] args, call, update in
            guard let self, let session = args.first?.asInt, session != 0, session == self.searchSession, let feed = self.search else {
                update(.list([]))
                return {}
            }
            return feed.subscribe(view: call.origin as? LoomView, update: update)
        }
        libraries.implementSource("newsSearch.avatars") { [weak self] args, _, update in
            guard let self, let session = args.first?.asInt, session != 0, session == self.searchSession, let feed = self.search else {
                update(.list([]))
                return {}
            }
            return feed.subscribeAvatars(update: update)
        }
        libraries.implementAction("newsSearch.present") { [weak self] args, _ in
            self?.search?.present(version: args[0].asInt)
        }
        libraries.implementAction("newsSearch.layout") { [weak self] args, _ in
            guard let mode = args[0].asInt.flatMap(NewsDisplayMode.init(rawValue:)),
                  case let .record(overrides) = args[1], let expandedText = args[2].asList, let scope = args[3].asInt else { return }
            let rowModes = Dictionary(uniqueKeysWithValues: overrides.compactMap { id, value in
                value.asInt.flatMap(NewsDisplayMode.init(rawValue:)).map { (id, $0) }
            })
            guard let self else { return }
            self.search?.layout(NewsSearchPresentation(mode: mode, rowModes: rowModes, expandedText: Set(expandedText.compactMap(\.asString)), scope: scope, locksDisplayMode: self.hasReader()))
        }
        libraries.implementAction("newsSearch.track") { [weak self] args, _ in
            self?.search?.track(active: args[0].isTruthy, activity: args[1].isTruthy)
        }
    }
}

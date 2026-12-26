import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import NewsRules

final class NewsSearchFeed {
    let rows: NewsFeedRows
    private let surface: NewsLoomSurface
    private let size: Atomic<NSSize>
    private let results = ValuePromise<NewsSearchResults?>(nil, ignoreRepeated: true)
    private let presentation = ValuePromise(NewsSearchPresentation(), ignoreRepeated: true)
    private let items = MetaDisposable()
    private let readTracking: NewsReadTracking
    private var tracksReading = false
    private var version = 0
    private var pendingResult: NewsSearchResults?
    private var keys: Value = .list([])
    private var publish: ((Value) -> Void)?
    private var currentItems: [NewsRow] = []
    private lazy var sticky = NewsStickyAvatarCoordinator(rows: rows)

    var posts: [NewsPost] {
        currentItems.compactMap { ($0 as? NewsPostRowItem)?.post }
    }

    init(context: any AccountContextProtocol, arguments: NewsArguments, surface: NewsLoomSurface, avatars: (any LoomPeerAvatarSource)?, images: NewsRowImages, session: Int) {
        self.rows = NewsFeedRows(scope: 2, scrollId: "posts", keyOffset: (session % 128) << 17)
        self.surface = surface
        self.size = Atomic(value: surface.bounds.size)
        self.readTracking = NewsReadTracking(window: NewsWindowActivity(context.window), surface: .search) {
            _ = context.engine.messages.reportPeerReadMetrics(peerId: $0, metrics: $1).startStandalone()
        }
        rows.share(avatars: avatars, images: images)
        rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        rows.republish = { [weak self] in
            self?.republish()
        }
        rows.scrolled = { [weak self] in
            guard let self else { return }
            self.realizeVisibleStubs()
            self.refreshStickyAvatars()
            guard self.tracksReading else { return }
            self.track(active: true, activity: true)
        }
        rows.galleryMoved = { [weak self] in
            self?.refreshStickyAvatars()
        }
        let signal = newsSearchItems(results: results.get(), presentation: presentation.get(), initialSize: self.size) { entry, size in
            entry.row(arguments, initialSize: size)
        }
        items.set(signal.startStrict(next: { [weak self] update in
            guard let self else { return }
            self.currentItems = update.items
            self.updateViewport(scrollsToTop: update.scrollsToTop)
            self.keys = .list(self.rows.update(update.items, width: self.size.with { $0.width }))
            self.publish?(self.keys)
            self.syncStickyAvatars()
            if update.scrollsToTop {
                self.rows.scrollToTop()
            }
            if self.tracksReading {
                self.track(active: true, activity: false)
            }
        }))
    }

    func viewResized() {
        let newSize = surface.bounds.size
        if size.swap(newSize) != newSize {
            republish()
        }
    }

    private func republish() {
        let rowsChanged = applyRows()
        if syncStickyAvatars() || rowsChanged {
            rows.view?.updateNow()
        }
    }

    private func updateViewport(scrollsToTop: Bool = false) {
        let height = max(size.with { $0.height }, 1)
        let top = scrollsToTop ? 0 : max(0, rows.view?.scrollElement(id: rows.scrollId)?.scrollOffset.y ?? 0)
        rows.reach.visible = max(0, top - height / 2) ..< top + height * 1.5
    }

    private func realizeVisibleStubs() {
        guard !rows.stubbedKeys.isEmpty else { return }
        let previous = rows.reach.visible
        updateViewport()
        guard rows.reach.visible != previous, applyRows() else { return }
        rows.view?.updateNow()
    }

    private func applyRows() -> Bool {
        updateViewport()
        let updated = Value.list(rows.update(currentItems, width: size.with { $0.width }))
        guard updated != keys else { return false }
        keys = updated
        publish?(keys)
        return true
    }

    private func placeStickyAvatars(rebuildsOverlay: Bool = false) -> NewsStickyAvatarCoordinator.Change? {
        guard let view = rows.view, let scroll = view.scrollElement(id: rows.scrollId) else { return nil }
        return sticky.update(items: currentItems, viewportTop: scroll.scrollOffset.y, viewportInset: 0, viewportHeight: scroll.frame.height, rebuildsOverlay: rebuildsOverlay)
    }

    @discardableResult
    private func syncStickyAvatars() -> Bool {
        guard let change = placeStickyAvatars(rebuildsOverlay: true) else { return false }
        var changed = change.overlay
        if change.rows, applyRows() {
            changed = true
        }
        return changed
    }

    private func refreshStickyAvatars() {
        guard let change = placeStickyAvatars(), change.any else { return }
        if change.rows {
            _ = applyRows()
        }
        rows.view?.updateNow()
    }

    func subscribeAvatars(update: @escaping (Value) -> Void) -> () -> Void {
        return sticky.subscribe(update: update)
    }

    func subscribe(view: LoomView?, update: @escaping (Value) -> Void) -> () -> Void {
        if let view {
            surface.view = view
            rows.view = view
            _ = size.swap(view.bounds.size)
            _ = applyRows()
        }
        publish = update
        update(keys)
        return { [weak self] in
            self?.publish = nil
        }
    }

    func receive(_ result: NewsSearchResults, attempt: Int) -> Value {
        version += 1
        pendingResult = result
        var postCount: Value = .null
        if case let .posts(_, posts) = result {
            postCount = .int(posts.count)
        }
        return ["attempt": .int(attempt), "version": .int(version), "postCount": postCount]
    }

    func present(version: Int?) {
        guard version == nil || version == self.version else { return }
        if version != nil, case let .posts(_, posts)? = pendingResult, !posts.isEmpty {
            results.set(pendingResult)
        } else {
            pendingResult = nil
            results.set(nil)
        }
    }

    func layout(_ presentation: NewsSearchPresentation) {
        self.presentation.set(presentation)
    }

    func track(active: Bool, activity: Bool) {
        tracksReading = active
        readTracking.update(visible: active ? { [weak self] in self?.rows.visible() } : nil, activity: activity)
    }

    deinit {
        items.dispose()
        readTracking.finish()
    }

    static func presentationArguments(state: NewsState) -> [Value] {
        let rowModes = state.hasReader ? [:] : state.rowModes[2] ?? [:]
        return [.int(state.sidebarMode.rawValue), .record(rowModes.mapValues { .int($0.rawValue) }), .list(state.expandedText.map(Value.string))]
    }
}

import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TGUIKit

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

    init(context: any AccountContextProtocol, arguments: NewsArguments, surface: NewsLoomSurface, avatars: LoomPeerAvatars?, images: NewsRowImages, session: Int) {
        self.rows = NewsFeedRows(scope: 2, scrollId: "posts", keyOffset: (session % 128) << 17)
        self.surface = surface
        self.size = Atomic(value: surface.bounds.size)
        self.readTracking = NewsReadTracking(context: context, service: arguments.service, surface: .search)
        rows.share(avatars: avatars, images: images)
        rows.accountMedia = (context as? LoomUIContextProviding)?.loomMedia
        rows.republish = { [weak self] in
            self?.republish()
        }
        rows.scrolled = { [weak self] in
            guard let self else { return }
            self.refreshStickyAvatars()
            guard self.tracksReading else { return }
            self.track(active: true, activity: true)
        }
        rows.galleryMoved = { [weak self] in
            self?.refreshStickyAvatars()
        }
        let signal = newsSearchItems(results: results.get(), presentation: presentation.get(), initialSize: self.size, arguments: arguments)
        items.set(signal.startStrict(next: { [weak self] update in
            guard let self else { return }
            self.currentItems = update.items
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

    private func applyRows() -> Bool {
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
        let postCount: Value
        switch result {
        case let .posts(_, posts):
            postCount = .int(posts.count)
        case .failed:
            postCount = .null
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
}

enum NewsSearchLoomLibrary {
    static func presentationArguments(state: NewsState) -> [Value] {
        presentationArguments(mode: state.sidebarMode, rowModes: state.hasReader ? [:] : state.rowModes[2] ?? [:], expandedText: state.expandedText)
    }

    static func presentationArguments(mode: NewsDisplayMode, rowModes: [String: NewsDisplayMode], expandedText: Set<String>) -> [Value] {
        return [.int(mode.rawValue), .record(rowModes.mapValues { .int($0.rawValue) }), .list(expandedText.map(Value.string))]
    }
}

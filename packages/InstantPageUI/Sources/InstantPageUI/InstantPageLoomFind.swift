import Cocoa
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

final class InstantPageLoomFind {
    private weak var view: LoomView?
    private let projection: LoomTextFindProjection
    private var bar: PageFindBarView?
    private var search: LoomLazyTextSearch?
    private var query = ""
    private var generation = 0
    private var selected: Int?
    private var navigation: [Bool] = []
    private var reveals = false
    private var frameObserver: NSObjectProtocol?
    private var originalTopInset: CGFloat = 0
    private var originalBottomInset: CGFloat = 0
    private var retainedLocation: LoomTextFindLocation?

    var isEditing: Bool { bar?.containsResponder(view?.window?.firstResponder) == true }

    init(projection: LoomTextFindProjection) {
        self.projection = projection
    }

    func attach(_ view: LoomView) {
        guard self.view !== view else { return }
        _ = dismiss()
        self.view?.onRenderedTextInvalidated = nil
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        self.view = view
        _ = view.renderedTextSnapshot()
        view.onRenderedTextInvalidated = { [weak self] in self?.refresh() }
        view.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
            self?.layout()
        }
    }

    @discardableResult
    func perform(_ action: NSTextFinder.Action) -> Bool {
        guard let view else { return false }
        switch action {
        case .showFindInterface, .nextMatch, .previousMatch:
            if bar == nil {
                let bar = PageFindBarView(frame: NSRect(x: 0, y: 0, width: view.bounds.width, height: 46))
                bar.queryUpdated = { [weak self] in self?.edit($0) }
                bar.navigate = { [weak self] in self?.navigate($0) }
                bar.close = { [weak self] in _ = self?.dismiss() }
                self.bar = bar
                view.addSubview(bar)
                originalTopInset = view.firstScroll()?.contentInsetTop ?? 0
                originalBottomInset = view.firstScroll()?.contentInsetBottom ?? 0
                view.setScrollInsets(top: originalTopInset + 46, bottom: originalBottomInset)
                layout()
            } else if action != .showFindInterface {
                navigate(action == .previousMatch)
            }
            if action == .showFindInterface {
                if search?.status == .incomplete { edit(query, preservingLocation: true) }
                bar?.focus()
            }
            return true
        case .hideFindInterface:
            return dismiss()
        default:
            return false
        }
    }

    @discardableResult
    func dismiss() -> Bool {
        guard let bar else { return false }
        let restores = bar.containsResponder(view?.window?.firstResponder)
        generation += 1
        search?.cancel()
        search = nil
        navigation.removeAll()
        selected = nil
        query = ""
        bar.removeFromSuperview()
        self.bar = nil
        view?.clearFindHighlights()
        if let view, let scroll = view.firstScroll() {
            view.setScrollInsets(top: max(originalTopInset, scroll.contentInsetTop - 46), bottom: scroll.contentInsetBottom)
        }
        if restores { view?.window?.makeFirstResponder(view) }
        return true
    }

    private func layout() {
        guard let view, let bar else { return }
        bar.frame = NSRect(x: 0, y: 0, width: view.bounds.width, height: min(46, view.bounds.height))
        bar.updateLocalizationAndTheme(theme: theme)
    }

    private func edit(_ query: String, preservingLocation: Bool = false) {
        if !preservingLocation { retainedLocation = nil }
        generation += 1
        self.query = query
        search?.cancel()
        search = nil
        if !preservingLocation { navigation.removeAll() }
        selected = nil
        view?.clearFindHighlights()
        bar?.updateResult(loading: !query.isEmpty)
        guard !query.isEmpty else { return }
        let generation = self.generation
        DispatchQueue.main.async { [weak self] in self?.begin(generation) }
    }

    private func begin(_ generation: Int) {
        guard generation == self.generation, let view, bar != nil else { return }
        view.updateNow()
        guard let list = view.runtime.lazyForEaches.first(where: { $0.layoutParent?.kind == .list }),
              let search = view.makeTextSearch(in: list, query: query, projection: projection) else {
            bar?.updateResult(incomplete: true)
            return
        }
        self.search = search
        advance(generation)
    }

    private func advance(_ generation: Int) {
        guard generation == self.generation, let search else { return }
        search.advance(maximumRows: 4)
        switch search.status {
        case .searching:
            DispatchQueue.main.async { [weak self] in self?.advance(generation) }
        case .complete:
            selected = retainedLocation.flatMap { search.match(at: $0) }.flatMap { search.matches.firstIndex(of: $0) } ?? (search.matches.isEmpty ? nil : 0)
            for backwards in navigation { move(backwards) }
            navigation.removeAll()
            select()
        case .invalidated:
            edit(query, preservingLocation: true)
        case .cancelled, .incomplete:
            view?.clearFindHighlights()
            bar?.updateResult(incomplete: search.status == .incomplete)
        }
    }

    private func navigate(_ backwards: Bool) {
        guard !query.isEmpty else { return }
        if search == nil || search?.status == .searching {
            navigation.append(backwards)
        } else if search?.status == .complete {
            move(backwards)
            select()
        }
    }

    private func move(_ backwards: Bool) {
        guard let count = search?.matches.count, count > 0 else { return }
        selected = ((selected ?? (backwards ? 0 : -1)) + (backwards ? -1 : 1) + count) % count
    }

    private func select() {
        guard let search, search.status == .complete else { return }
        if let selected, search.matches.indices.contains(selected) {
            reveals = true
            retainedLocation = search.location(of: search.matches[selected])
            let rendered = search.reveal(search.matches[selected])
            reveals = false
            guard rendered != nil else {
                if !search.isCurrent {
                    edit(query, preservingLocation: true)
                } else {
                    search.cancel()
                    view?.clearFindHighlights()
                    bar?.updateResult(incomplete: true)
                }
                return
            }
        }
        refresh()
    }

    private func refresh() {
        guard !reveals, let view, bar != nil, let search else { return }
        if !search.isCurrent { edit(query, preservingLocation: true); return }
        guard search.status == .complete else { return }
        let snapshot = view.renderedTextSnapshot()
        let selectedMatch = selected.flatMap { search.matches.indices.contains($0) ? search.renderedMatch(search.matches[$0], in: snapshot) : nil }
        if search.status == .invalidated { edit(query, preservingLocation: true); return }
        let matches = snapshot.matches(query)
        _ = view.setFindHighlights(matches, selected: selectedMatch, color: theme.colors.accent.withAlphaComponent(0.18).cgColor, selectedColor: theme.colors.accent.withAlphaComponent(0.4).cgColor)
        bar?.updateResult(index: selected, count: search.matches.count)
    }

    deinit {
        search?.cancel()
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
        bar?.removeFromSuperview()
        if bar != nil, let view, let scroll = view.firstScroll() {
            view.setScrollInsets(top: max(originalTopInset, scroll.contentInsetTop - 46), bottom: scroll.contentInsetBottom)
        }
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
    }
}

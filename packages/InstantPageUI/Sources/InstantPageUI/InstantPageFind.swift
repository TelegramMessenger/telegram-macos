import Foundation
import LoomCore
import LoomUI
import TelegramTheme

final class InstantPageFind {
    var onResult: (([String: Value]) -> Void)?

    private let projection: LoomTextFindProjection
    private weak var view: LoomView?
    private var search: LoomLazyTextSearch?
    private var query = ""
    private var generation = 0
    private var selected: Int?
    private var reveals = false
    private var retainedLocation: LoomTextFindLocation?

    init(projection: LoomTextFindProjection) {
        self.projection = projection
    }

    deinit {
        reset()
    }

    func find(_ query: String, in next: LoomView?) {
        if view !== next {
            reset()
            view = next
            _ = next?.renderedTextSnapshot()
            next?.onRenderedTextInvalidated = { [weak self] in self?.refresh() }
        }
        retainedLocation = nil
        self.query = query
        restart()
    }

    func close() {
        reset()
        query = ""
        retainedLocation = nil
        view = nil
    }

    func select(_ index: Int) {
        guard let search, search.status == .complete, search.matches.indices.contains(index) else { return }
        selected = index
        retainedLocation = search.location(of: search.matches[index])
        reveals = true
        let rendered = search.reveal(search.matches[index])
        reveals = false
        if rendered == nil, search.isCurrent {
            search.cancel()
            view?.clearFindHighlights()
            onResult?(["status": "incomplete", "count": 0])
        } else {
            refresh()
        }
    }

    private func reset() {
        generation += 1
        search?.cancel()
        search = nil
        selected = nil
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
    }

    private func restart() {
        generation += 1
        search?.cancel()
        search = nil
        selected = nil
        view?.clearFindHighlights()
        guard !query.isEmpty else { return }
        onResult?(["status": "searching", "count": 0])
        let generation = self.generation
        DispatchQueue.main.async { [weak self] in self?.begin(generation) }
    }

    private func begin(_ generation: Int) {
        guard generation == self.generation else { return }
        view?.updateNow()
        guard let view, let list = view.runtime.lazyForEaches.first(where: { $0.layoutParent?.kind == .list }),
              let search = view.makeTextSearch(in: list, query: query, projection: projection) else {
            onResult?(["status": "incomplete", "count": 0])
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
            let kept = retainedLocation.flatMap { search.match(at: $0) }.flatMap { search.matches.firstIndex(of: $0) }
            onResult?(["status": "complete", "count": .int(search.matches.count), "kept": kept.map { .int($0) } ?? .null])
        case .invalidated:
            restart()
        case .cancelled, .incomplete:
            view?.clearFindHighlights()
            onResult?(["status": "incomplete", "count": 0])
        }
    }

    private func refresh() {
        guard !reveals, let view, let search else { return }
        guard search.isCurrent else { return restart() }
        guard search.status == .complete else { return }
        let snapshot = view.renderedTextSnapshot()
        let selectedMatch = selected.flatMap { search.renderedMatch(search.matches[$0], in: snapshot) }
        guard search.status != .invalidated else { return restart() }
        _ = view.setFindHighlights(snapshot.matches(query), selected: selectedMatch, color: theme.colors.accent.withAlphaComponent(0.18).cgColor, selectedColor: theme.colors.accent.withAlphaComponent(0.4).cgColor)
    }
}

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
    private var selected: LoomLazyTextMatch?
    /// The count and the index that the page shows. The search can count more than that after it built a row.
    private var shownCount = 0, shownIndex: Int?
    /// The direction of the step that the page is about to select.
    var stepsBackwards: Bool?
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
        guard let search, search.status == .complete else { return }
        reveals = true
        guard let match = target(index, in: search) else { reveals = false; return }
        selected = match
        retainedLocation = search.location(of: match)
        let rendered = search.reveal(match)
        reveals = false
        if rendered == nil, search.isCurrent {
            search.cancel()
            view?.clearFindHighlights()
            onResult?(["status": "incomplete", "count": 0])
        } else {
            refresh()
            report(index, match, search)
        }
    }

    /// A step to the next or the previous match goes through the search, which builds the rows it would pass.
    private func target(_ index: Int, in search: LoomLazyTextSearch) -> LoomLazyTextMatch? {
        let backwards = stepsBackwards
        stepsBackwards = nil
        if let selected {
            if let backwards { return search.match(after: selected, forward: !backwards) }
            if index == shownIndex { return selected }
        }
        let matches = search.matches
        return matches.indices.contains(index) ? matches[index] : nil
    }

    private func report(_ index: Int, _ match: LoomLazyTextMatch, _ search: LoomLazyTextSearch) {
        let matches = search.matches
        guard search.status == .complete, let at = matches.firstIndex(of: match) else { return }
        let isChanged = matches.count != shownCount || at != index
        (shownCount, shownIndex) = (matches.count, at)
        if isChanged { onResult?(["status": "complete", "count": .int(matches.count), "kept": .int(at)]) }
    }

    private func reset() {
        generation += 1
        search?.cancel()
        search = nil
        selected = nil
        (shownCount, shownIndex, stepsBackwards) = (0, nil, nil)
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
    }

    private func restart() {
        generation += 1
        search?.cancel()
        search = nil
        selected = nil
        (shownCount, shownIndex, stepsBackwards) = (0, nil, nil)
        view?.clearFindHighlights()
        guard !query.isEmpty else { return }
        onResult?(["status": "searching", "count": 0])
        let generation = self.generation
        DispatchQueue.main.async { [weak self] in self?.begin(generation) }
    }

    private func begin(_ generation: Int) {
        guard generation == self.generation else { return }
        view?.updateNow()
        guard let view, let list = view.pageLists.first(where: { $0.layoutParent?.kind == .list }),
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
            let kept = retainedLocation.flatMap { search.match(at: $0) }, matches = search.matches
            let index = kept.flatMap { matches.firstIndex(of: $0) }
            (selected, shownCount, shownIndex) = (kept, matches.count, index)
            onResult?(["status": "complete", "count": .int(matches.count), "kept": index.map { .int($0) } ?? .null])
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
        let selectedMatch = selected.flatMap { search.renderedMatch($0, in: snapshot) }
        guard search.status != .invalidated else { return restart() }
        _ = view.setFindHighlights(snapshot.matches(query), selected: selectedMatch, color: theme.colors.accent.withAlphaComponent(0.18).cgColor, selectedColor: theme.colors.accent.withAlphaComponent(0.4).cgColor)
    }
}

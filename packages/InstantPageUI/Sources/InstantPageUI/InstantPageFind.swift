import Cocoa
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import InstantPageRendering

final class InstantPageFind {
    let result = ValuePromise<Value>(InstantPageFind.idle, ignoreRepeated: true)

    private static let idle: Value = .record(["status": .string("idle"), "index": .null, "count": .int(0)])

    private let projection: LoomTextFindProjection
    private weak var view: LoomView?
    private var search: LoomLazyTextSearch?
    private var query = ""
    private var generation = 0
    private var selected: Int?
    private var navigation: [Bool] = []
    private var reveals = false
    private var retainedLocation: LoomTextFindLocation?

    init(projection: LoomTextFindProjection) {
        self.projection = projection
    }

    deinit {
        search?.cancel()
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
    }

    func find(_ query: String, in view: LoomView?) {
        attach(view)
        retainedLocation = nil
        edit(query)
    }

    func navigate(backwards: Bool) {
        guard !query.isEmpty, view != nil else { return }
        if search == nil || search?.status == .searching {
            navigation.append(backwards)
        } else if search?.status == .complete {
            move(backwards)
            select()
        }
    }

    func close() {
        generation += 1
        search?.cancel()
        search = nil
        navigation.removeAll()
        selected = nil
        query = ""
        retainedLocation = nil
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
        view = nil
        result.set(Self.idle)
    }

    private func attach(_ next: LoomView?) {
        guard view !== next else { return }
        generation += 1
        search?.cancel()
        search = nil
        navigation.removeAll()
        selected = nil
        view?.onRenderedTextInvalidated = nil
        view?.clearFindHighlights()
        view = next
        guard let next else { return }
        _ = next.renderedTextSnapshot()
        next.onRenderedTextInvalidated = { [weak self] in self?.refresh() }
    }

    private func publish(status: String, index: Int? = nil, count: Int = 0) {
        result.set(.record([
            "status": .string(status),
            "index": index.map { .int($0) } ?? .null,
            "count": .int(count),
        ]))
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
        guard !query.isEmpty, view != nil else {
            result.set(Self.idle)
            return
        }
        publish(status: "searching")
        let generation = self.generation
        DispatchQueue.main.async { [weak self] in self?.begin(generation) }
    }

    private func begin(_ generation: Int) {
        guard generation == self.generation, let view else { return }
        view.updateNow()
        guard let list = view.runtime.lazyForEaches.first(where: { $0.layoutParent?.kind == .list }),
              let search = view.makeTextSearch(in: list, query: query, projection: projection) else {
            publish(status: "incomplete")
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
            publish(status: "incomplete")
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
                    publish(status: "incomplete")
                }
                return
            }
        }
        refresh()
    }

    private func refresh() {
        guard !reveals, let view, let search else { return }
        if !search.isCurrent {
            edit(query, preservingLocation: true)
            return
        }
        guard search.status == .complete else { return }
        let snapshot = view.renderedTextSnapshot()
        let selectedMatch = selected.flatMap { search.matches.indices.contains($0) ? search.renderedMatch(search.matches[$0], in: snapshot) : nil }
        if search.status == .invalidated {
            edit(query, preservingLocation: true)
            return
        }
        let matches = snapshot.matches(query)
        _ = view.setFindHighlights(matches, selected: selectedMatch, color: theme.colors.accent.withAlphaComponent(0.18).cgColor, selectedColor: theme.colors.accent.withAlphaComponent(0.4).cgColor)
        publish(status: "complete", index: selected, count: search.matches.count)
    }
}

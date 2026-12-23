import Foundation
import Postbox
import SwiftSignalKit

public final class Downloads {
    public enum State: Equatable {
        case remote, local
        case fetching(Double)

        public var isFetching: Bool { if case .fetching = self { return true } else { return false } }
    }

    public struct Interrupted: Error {}

    private final class Entry {
        var state: State
        var fetch: DisposableSet?
        var renew: (() -> Void)?
        var waiting: [(Result<String, Error>) -> Void] = []
        let watch = MetaDisposable()

        init(_ state: State) { self.state = state }

        deinit {
            fetch?.dispose()
            watch.dispose()
        }
    }

    public var changed: ((_ settled: Bool) -> Void)?
    private let box: MediaBox
    private var entries: [String: Entry] = [:]
    private let removals = MetaDisposable()

    public init(_ box: MediaBox) {
        self.box = box
        removals.set((box.didRemoveResources |> deliverOnMainQueue).start(next: { [weak self] in self?.entries.values.forEach { $0.renew?() } }))
    }

    deinit { removals.dispose() }

    public func state(_ resource: MediaResource) -> State { entry(resource).state }

    public func trim(_ resources: [MediaResource]) {
        let kept = Set(resources.map(\.id.stringRepresentation))
        entries = entries.filter { kept.contains($0.key) || $0.value.fetch != nil }
    }

    public func fetch(_ resource: MediaResource, _ source: Signal<FetchResourceSourceType, FetchResourceError>, done: @escaping (Result<String, Error>) -> Void) {
        if let path = box.completedResourceStoragePath(resource) { return done(.success(path)) }
        let key = resource.id.stringRepresentation, entry = entry(resource)
        entry.waiting.append(done)
        guard entry.fetch == nil else { return }
        entry.state = .fetching(0)
        entry.renew = { [weak self, weak entry] in
            guard let self, let entry else { return }
            let old = entry.fetch
            self.start(resource, source, entry, key)
            old?.dispose()
        }
        start(resource, source, entry, key)
        changed?(true)
    }

    private func start(_ resource: MediaResource, _ source: Signal<FetchResourceSourceType, FetchResourceError>, _ entry: Entry, _ key: String) {
        let active = DisposableSet()
        entry.fetch = active
        watch(resource, entry)
        active.add((box.resourceData(resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in self?.finish(key, .success($0.storagePath)) }))
        active.add((source |> deliverOnMainQueue).start(error: { [weak self] _ in self?.finish(key, .failure(Interrupted())) }))
    }

    public func cancel(_ resource: MediaResource) {
        guard let entry = entries[resource.id.stringRepresentation], entry.fetch != nil else { return }
        entry.waiting = []
        settle(entry, .remote)
    }

    private func finish(_ key: String, _ result: Result<String, Error>) {
        guard let entry = entries[key], entry.fetch != nil else { return }
        let waiting = entry.waiting
        entry.waiting = []
        settle(entry, (try? result.get()) == nil ? .remote : .local)
        waiting.forEach { $0(result) }
    }

    private func settle(_ entry: Entry, _ state: State) {
        entry.fetch?.dispose()
        (entry.fetch, entry.renew, entry.state) = (nil, nil, state)
        changed?(true)
    }

    private func entry(_ resource: MediaResource) -> Entry {
        let key = resource.id.stringRepresentation
        if let known = entries[key] { return known }
        let made = Entry(box.completedResourceStoragePath(resource) == nil ? .remote : .local)
        entries[key] = made
        if made.state == .remote { watch(resource, made) }
        return made
    }

    private func watch(_ resource: MediaResource, _ entry: Entry) {
        entry.watch.set((box.resourceStatus(resource) |> deliverOnMainQueue).start(next: { [weak self, weak entry] status in
            guard let self, let entry else { return }
            let old = entry.state
            switch status {
            case .Local: if entry.fetch == nil { entry.state = .local }
            case let .Fetching(_, progress), let .Remote(progress), let .Paused(progress): entry.state = entry.fetch == nil ? .remote : .fetching(Double(progress))
            }
            if entry.state != old { self.changed?(entry.state.isFetching != old.isFetching || !entry.state.isFetching) }
        }))
    }
}

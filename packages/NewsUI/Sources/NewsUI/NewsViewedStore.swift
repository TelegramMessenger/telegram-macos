import Cocoa
import LoomCore
import SwiftSignalKit

final class NewsViewedStore {
    enum State: UInt8 {
        case skimmed = 1
        case read = 2

        var code: Character {
            self == .read ? "r" : "s"
        }

        init?(code: Character) {
            switch code {
            case "r": self = .read
            case "s": self = .skimmed
            default: return nil
            }
        }
    }

    static let limit = 5000
    private static let trimSlack = 500
    private static let saveDelay: Double = 2
    private static let fileName = "news-viewed"

    private let url: URL
    private let queue = Queue(name: "org.telegram.news.viewed", qos: .utility)
    private var states: [String: State] = [:]
    private var order: [String] = []
    private var counter = 0
    private let version = ValuePromise<Int>(0, ignoreRepeated: true)
    private let save = MetaDisposable()

    init(basePath: String) {
        url = URL(fileURLWithPath: basePath).appendingPathComponent(NewsViewedStore.fileName)
        let url = self.url
        queue.async { [weak self] in
            let entries = NewsViewedStore.read(url)
            Queue.mainQueue().async {
                self?.merge(entries)
            }
        }
    }

    deinit {
        save.dispose()
    }

    var changes: Signal<Int, NoError> {
        version.get()
    }

    func state(_ identity: String) -> State? {
        states[identity]
    }

    func mark(_ identity: String, _ state: State) {
        if let current = states[identity], current.rawValue >= state.rawValue {
            return
        }
        if states[identity] == nil {
            order.append(identity)
        }
        states[identity] = state
        trim()
        changed()
        scheduleSave()
    }

    func reset() {
        states.removeAll()
        order.removeAll()
        changed()
        scheduleSave()
    }

    private func changed() {
        counter += 1
        version.set(counter)
    }

    private func trim() {
        guard order.count > NewsViewedStore.limit + NewsViewedStore.trimSlack else { return }
        let dropped = order.count - NewsViewedStore.limit
        for identity in order[0 ..< dropped] {
            states[identity] = nil
        }
        order.removeFirst(dropped)
    }

    private func merge(_ entries: [(String, State)]) {
        guard !entries.isEmpty else { return }
        var loadedOrder: [String] = []
        var loaded: [String: State] = [:]
        for (identity, state) in entries {
            if loaded[identity] == nil {
                loadedOrder.append(identity)
            }
            if (loaded[identity]?.rawValue ?? 0) < state.rawValue {
                loaded[identity] = state
            }
        }
        for identity in order {
            if loaded[identity] == nil {
                loadedOrder.append(identity)
            }
            if let state = states[identity], (loaded[identity]?.rawValue ?? 0) < state.rawValue {
                loaded[identity] = state
            }
        }
        states = loaded
        order = loadedOrder
        trim()
        changed()
    }

    private func scheduleSave() {
        save.set((Signal<Void, NoError>.single(Void()) |> delay(NewsViewedStore.saveDelay, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.write()
        }))
    }

    private func write() {
        var text = ""
        text.reserveCapacity(order.count * 32)
        for identity in order.suffix(NewsViewedStore.limit) {
            guard let state = states[identity] else { continue }
            text.append(state.code)
            text.append("\t")
            text.append(identity)
            text.append("\n")
        }
        let url = self.url
        queue.async {
            try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        }
    }

    private static func read(_ url: URL) -> [(String, State)] {
        guard let data = try? Data(contentsOf: url), data.count < 4 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else { return [] }
        var entries: [(String, State)] = []
        for line in text.split(separator: "\n").suffix(NewsViewedStore.limit) {
            guard line.count > 2, let code = line.first, let state = State(code: code), line.dropFirst().first == "\t" else { continue }
            let identity = String(line.dropFirst(2))
            guard identity.count <= 128 else { continue }
            entries.append((identity, state))
        }
        return entries
    }
}

final class NewsViewedTracker {
    static let readAfter: Double = 1

    private let store: NewsViewedStore
    private var current: String?
    private var since: CFTimeInterval = 0
    private let timer = MetaDisposable()
    private var shownSince: [String: CFTimeInterval] = [:]
    private let shownTimer = MetaDisposable()
    var isVisible: () -> Bool = { true }

    init(store: NewsViewedStore) {
        self.store = store
    }

    deinit {
        timer.dispose()
        shownTimer.dispose()
    }

    func reading(_ identity: String?) {
        guard identity != current else { return }
        let now = CACurrentMediaTime()
        if let current, store.state(current) == nil, now - since < NewsViewedTracker.readAfter {
            store.mark(current, .skimmed)
        }
        current = identity
        since = now
        guard let identity, store.state(identity) != .read else {
            timer.set(nil)
            return
        }
        timer.set((Signal<Void, NoError>.single(Void()) |> delay(NewsViewedTracker.readAfter, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            guard let self, self.current == identity, self.isVisible() else { return }
            self.store.mark(identity, .read)
        }))
    }

    func shown(_ identities: [String]) {
        let now = CACurrentMediaTime()
        var next: [String: CFTimeInterval] = [:]
        for identity in identities where store.state(identity) != .read {
            next[identity] = shownSince[identity] ?? now
        }
        guard next != shownSince else { return }
        shownSince = next
        scheduleShown()
    }

    private func scheduleShown() {
        guard let earliest = shownSince.values.min() else {
            shownTimer.set(nil)
            return
        }
        let wait = max(0, earliest + NewsViewedTracker.readAfter - CACurrentMediaTime())
        shownTimer.set((Signal<Void, NoError>.single(Void()) |> delay(wait, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            self?.markShown()
        }))
    }

    private func markShown() {
        guard isVisible() else {
            shownSince = [:]
            return
        }
        let now = CACurrentMediaTime()
        for (identity, since) in shownSince where now - since >= NewsViewedTracker.readAfter - 0.01 {
            store.mark(identity, .read)
            shownSince[identity] = nil
        }
        scheduleShown()
    }

    func passed(_ identities: [String]) {
        for identity in identities where identity != current && store.state(identity) == nil {
            store.mark(identity, .skimmed)
        }
    }

    func pause() {
        timer.set(nil)
        current = nil
        shownTimer.set(nil)
        shownSince = [:]
    }
}

enum NewsViewedLibrary {
    static func register(into libraries: LoomLibraries, store: NewsViewedStore) {
        let changes = store.changes
        libraries.implementSource("newsHome.viewedVersion") { _, _, update in
            let disposable = (changes |> deliverOnMainQueue).start(next: { update(.int($0)) })
            return { disposable.dispose() }
        }
        libraries.implement("newsHome.unreadCounts") { [weak store] args in
            guard let store, let runs = args.first?.asList else { return .list([]) }
            var counts: [Value] = []
            counts.reserveCapacity(runs.count)
            for run in runs {
                guard let pair = run.asList, pair.count == 2, let identities = pair[1].asList else {
                    counts.append(.int(-1))
                    continue
                }
                var unread = 0
                for identity in identities {
                    if let text = identity.asString, store.state(text) != .read {
                        unread += 1
                    }
                }
                counts.append(.int(unread))
            }
            return .list(counts)
        }
    }
}

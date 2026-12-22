import Foundation
import LoomCore
import SwiftSignalKit

final class NewsViewedStore {
    static weak var active: NewsViewedStore?
    enum State: UInt8 {
        case skimmed = 1
        case read = 2

        var code: Character {
            self == .read ? "r" : "s"
        }

        init?(code: Character) {
            guard let state = [State.skimmed, .read].first(where: { $0.code == code }) else { return nil }
            self = state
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
    private static let markDelay: Double = 0.3
    private lazy var markTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        self.version.set(self.counter)
    }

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
        counter += 1
        markTimer.scheduleIfIdle(after: NewsViewedStore.markDelay)
        scheduleSave()
    }

    private func changed() {
        counter += 1
        markTimer.cancel()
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
        for (identity, state) in entries + order.compactMap({ identity in states[identity].map { (identity, $0) } }) {
            if loaded[identity] == nil {
                loadedOrder.append(identity)
            }
            if (loaded[identity]?.rawValue ?? 0) < state.rawValue {
                loaded[identity] = state
            }
        }
        states = loaded
        order = loadedOrder
        trim()
        changed()
    }

    private func scheduleSave() {
        save.set(newsAfter(NewsViewedStore.saveDelay) { [weak self] in
            self?.write()
        })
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

    func unreadCounts(_ args: [Value]) -> Value {
        guard let runs = args.first?.asList else { return .list([]) }
        return .list(runs.map { run in
            guard let pair = run.asList, pair.count == 2, let identities = pair[1].asList else { return .int(-1) }
            return .int(identities.lazy.compactMap(\.asString).filter { self.state($0) != .read }.count)
        })
    }
}

final class NewsViewedTracker {
    static let readAfter: Double = 1

    private let store: NewsViewedStore
    private var current: String?
    private var since: TimeInterval = 0
    private let timer = MetaDisposable()
    private var shownSince: [String: TimeInterval] = [:]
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
        let now = ProcessInfo.processInfo.systemUptime
        if let current, store.state(current) == nil, now - since < NewsViewedTracker.readAfter {
            store.mark(current, .skimmed)
        }
        current = identity
        since = now
        guard let identity, store.state(identity) != .read else {
            timer.set(nil)
            return
        }
        timer.set(newsAfter(NewsViewedTracker.readAfter) { [weak self] in
            guard let self, self.current == identity, self.isVisible() else { return }
            self.store.mark(identity, .read)
        })
    }

    func shown(_ identities: [String]) {
        let now = ProcessInfo.processInfo.systemUptime
        var next: [String: TimeInterval] = [:]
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
        let wait = max(0, earliest + NewsViewedTracker.readAfter - ProcessInfo.processInfo.systemUptime)
        shownTimer.set(newsAfter(wait) { [weak self] in
            self?.markShown()
        })
    }

    private func markShown() {
        guard isVisible() else {
            shownSince = [:]
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        for (identity, since) in shownSince where now - since >= NewsViewedTracker.readAfter - 0.01 {
            store.mark(identity, .read)
            shownSince[identity] = nil
        }
        scheduleShown()
    }
}

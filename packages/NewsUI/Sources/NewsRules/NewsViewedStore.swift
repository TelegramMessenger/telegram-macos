import Foundation

package final class NewsViewedStore {
    package static weak var active: NewsViewedStore?

    package enum State: UInt8 {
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

    package static let limit = 5000
    private static let trimSlack = 500
    private static let saveDelay: Double = 2
    private static let fileName = "news-viewed"

    private let url: URL
    private let queue = DispatchQueue(label: "org.telegram.news.viewed", qos: .utility)
    private var states: [String: State] = [:]
    private var order: [String] = []
    private var counter = 0
    private var version = 0
    private var observers: [Int: (Int) -> Void] = [:]
    private var nextObserver = 0
    private static let markDelay: Double = 0.3
    private lazy var markTimer = NewsDeadlineTimer { [weak self] in
        self?.publish()
    }
    private lazy var saveTimer = NewsDeadlineTimer { [weak self] in self?.write() }

    package init(basePath: String) {
        url = URL(fileURLWithPath: basePath).appendingPathComponent(NewsViewedStore.fileName)
        let url = self.url
        queue.async { [weak self] in
            let entries = NewsViewedStore.read(url)
            DispatchQueue.main.async {
                self?.merge(entries)
            }
        }
    }

    package func observe(_ update: @escaping (Int) -> Void) -> () -> Void {
        nextObserver += 1
        let id = nextObserver
        observers[id] = update
        update(version)
        return { [weak self] in self?.observers[id] = nil }
    }

    package func state(_ identity: String) -> State? {
        states[identity]
    }

    package func mark(_ identity: String, _ state: State) {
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
        saveTimer.schedule(after: NewsViewedStore.saveDelay)
    }

    private func changed() {
        counter += 1
        markTimer.cancel()
        publish()
    }

    private func publish() {
        guard version != counter else { return }
        version = counter
        for update in Array(observers.values) {
            update(counter)
        }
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

    package func unreadCount(_ identities: [String]) -> Int {
        identities.lazy.filter { self.state($0) != .read }.count
    }
}

package final class NewsViewedTracker {
    package static let readAfter: Double = 1

    private let store: NewsViewedStore
    private var current: String?
    private var since: TimeInterval = 0
    private let timer = NewsDeadlineTimer()
    private var shownSince: [String: TimeInterval] = [:]
    private let shownTimer = NewsDeadlineTimer()
    package var isVisible: () -> Bool = { true }

    package init(store: NewsViewedStore) {
        self.store = store
    }

    package func reading(_ identity: String?) {
        guard identity != current else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let current, store.state(current) == nil, now - since < NewsViewedTracker.readAfter {
            store.mark(current, .skimmed)
        }
        current = identity
        since = now
        guard let identity, store.state(identity) != .read else {
            timer.cancel()
            return
        }
        timer.schedule(after: NewsViewedTracker.readAfter) { [weak self] in
            guard let self, self.current == identity, self.isVisible() else { return }
            self.store.mark(identity, .read)
        }
    }

    package func shown(_ identities: [String]) {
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
            shownTimer.cancel()
            return
        }
        let wait = max(0, earliest + NewsViewedTracker.readAfter - ProcessInfo.processInfo.systemUptime)
        shownTimer.schedule(after: wait) { [weak self] in
            self?.markShown()
        }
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

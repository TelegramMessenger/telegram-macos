import Foundation

public enum LocalAgentSearchStop: Equatable {
    case time
    case scanLimit
    case failed
}

struct LocalAgentSearchBatch<Item, State> {
    let items: [Item]
    let completed: Bool
    let next: State
}

final class LocalAgentSearchCursor<Item, Key: Hashable, State> {
    private(set) var items: [Item] = []
    private(set) var state: State?
    private(set) var exhausted = false
    private(set) var fetched = false
    private var seen = Set<Key>()
    private let key: (Item) -> Key
    let created: Date

    init(created: Date = Date(), key: @escaping (Item) -> Key) {
        self.created = created
        self.key = key
    }

    func advance(wanted: Int, deadline: Date, scanLimit: Int, keep: (Item) -> Bool, now: () -> Date = Date.init, fetch: (State?, Int, TimeInterval) -> LocalAgentSearchBatch<Item, State>?) -> LocalAgentSearchStop? {
        var visible = items.reduce(0) { $0 + (keep($1) ? 1 : 0) }
        while visible < wanted && !exhausted {
            let remaining = deadline.timeIntervalSince(now())
            guard remaining > 1 else {
                return .time
            }
            guard items.count < scanLimit else {
                return .scanLimit
            }
            guard let batch = fetch(state, min(100, max(20, wanted - visible)), min(remaining, 20)) else {
                return .failed
            }
            fetched = true
            let fresh = batch.items.filter { seen.insert(key($0)).inserted }
            items += fresh
            visible += fresh.reduce(0) { $0 + (keep($1) ? 1 : 0) }
            if batch.completed {
                exhausted = true
                state = batch.next
            } else if fresh.isEmpty {
                return .failed
            } else {
                state = batch.next
            }
        }
        return nil
    }
}

final class LocalAgentSearchCursorCache<Cursor: AnyObject> {
    private let lock = NSLock()
    private var entry: (key: String, cursor: Cursor, stored: Date)?
    let lifetime: TimeInterval

    init(lifetime: TimeInterval) {
        self.lifetime = lifetime
    }

    func take(_ key: String, now: Date = Date()) -> Cursor? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry, entry.key == key, now.timeIntervalSince(entry.stored) < lifetime else {
            return nil
        }
        self.entry = nil
        return entry.cursor
    }

    func put(_ cursor: Cursor, for key: String, now: Date = Date()) {
        lock.lock()
        entry = (key, cursor, now)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        entry = nil
        lock.unlock()
    }
}

extension LocalAgentActionDispatcher {
    static let searchOffsetCap = 1000
    static let searchScanSlack = 500
    static var searchActionBudget: TimeInterval = 45
    static let searchScanBudget: TimeInterval = 20
    static let searchUnreadReserve: TimeInterval = 10
    static let searchCursorLifetime: TimeInterval = 180

    static func searchCursorKey(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter) -> String {
        let parts: [String] = [query, chat?.id ?? "-", filter.from?.id ?? "-", filter.type?.rawValue ?? "-", filter.since.map { String($0) } ?? "-", filter.until.map { String($0) } ?? "-", filter.tag ?? "-"]
        return parts.map { "\($0.count):\($0)" }.joined()
    }

    static func searchPagingNote(_ stop: LocalAgentSearchStop) -> String {
        switch stop {
        case .failed:
            return "Telegram's search didn't answer for a later page, so there may be more matches; call again in a minute."
        case .time, .scanLimit:
            return "The search stopped before this page filled, so there may be more matches; narrow it with since, until or a chat."
        }
    }
}

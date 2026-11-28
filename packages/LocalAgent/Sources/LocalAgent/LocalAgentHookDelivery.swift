import Foundation

public struct LocalAgentHookDelivery: Codable, Equatable {
    public let id: String
    public let event: String
    public let chat: Int64
    public let kind: String
    public let title: String
    public let messages: Data
    public let created: Date
    public var attempts: Int

    public init(id: String, event: String, chat: Int64, kind: String, title: String, messages: [[String: Any]], created: Date) {
        self.id = id
        self.event = event
        self.chat = chat
        self.kind = kind
        self.title = title
        self.messages = (try? JSONSerialization.data(withJSONObject: messages.filter { JSONSerialization.isValidJSONObject($0) })) ?? Data("[]".utf8)
        self.created = created
        self.attempts = 0
    }

    public var messageList: [[String: Any]] {
        return ((try? JSONSerialization.jsonObject(with: messages)) as? [[String: Any]]) ?? []
    }
}

public struct LocalAgentHookWatch: Codable, Equatable {
    public let id: Int
    public let event: String
    public let chats: [Int64]?
    public let since: Date

    public init(id: Int, event: String, chats: [Int64]?, since: Date) {
        self.id = id
        self.event = event
        self.chats = chats
        self.since = since
    }

    public func covers(_ event: LocalAgentAppHook.Event, chat: Int64, kind: String) -> Bool {
        guard self.event == event.rawValue else {
            return false
        }
        return LocalAgentAppHook(id: id, event: event, title: "", chats: chats).applies(to: chat, kind: kind)
    }

    public func covers(chat: Int64, kind: String) -> Bool {
        return LocalAgentHookCatchUp.messageEvents.contains { covers($0, chat: chat, kind: kind) }
    }
}

public struct LocalAgentHookCursor: Codable, Equatable {
    public var id: Int32
    public var kind: String

    public init(id: Int32, kind: String) {
        self.id = id
        self.kind = kind
    }
}

public struct LocalAgentHookState: Codable, Equatable {
    public var outbox: [LocalAgentHookDelivery] = []
    public var cursors: [String: LocalAgentHookCursor] = [:]
    public var hooks: [LocalAgentHookWatch] = []

    public init() {
    }
}

public struct LocalAgentHookCandidate {
    public let id: Int32
    public let date: Int32
    public let events: [LocalAgentAppHook.Event]
    public let payload: [String: Any]

    public init(id: Int32, date: Int32, events: [LocalAgentAppHook.Event], payload: [String: Any]) {
        self.id = id
        self.date = date
        self.events = events
        self.payload = payload
    }
}

public enum LocalAgentHookCatchUp {
    public static let maximumAge: TimeInterval = 24 * 3600
    public static let scanLimit = 200
    public static let firstScanLimit = 50
    public static let maximumBatch = 20
    public static let messageEvents: [LocalAgentAppHook.Event] = [.messageReceived, .mentionReceived, .voiceReceived, .giftReceived, .memberJoined]

    public static func deliveryId(event: LocalAgentAppHook.Event, chat: Int64, first: Int32, last: Int32) -> String {
        return "\(event.rawValue):\(chat):\(first)-\(last)"
    }

    public static func plan(chat: Int64, kind: String, title: String, candidates: [LocalAgentHookCandidate], watches: [LocalAgentHookWatch], cursor: Int32?, top: Int32, now: Date) -> (deliveries: [LocalAgentHookDelivery], cursor: Int32?) {
        let applicable = watches.filter { $0.covers(chat: chat, kind: kind) }
        guard !applicable.isEmpty else {
            return ([], cursor)
        }
        let oldest = now.timeIntervalSince1970 - maximumAge
        let floor: TimeInterval
        if cursor == nil {
            floor = max(oldest, applicable.map(\.since.timeIntervalSince1970).min() ?? now.timeIntervalSince1970)
        } else {
            floor = oldest
        }
        let sorted = candidates.sorted { $0.id < $1.id }
        var byEvent: [LocalAgentAppHook.Event: [LocalAgentHookCandidate]] = [:]
        for candidate in sorted {
            if let cursor, candidate.id <= cursor {
                continue
            }
            guard TimeInterval(candidate.date) >= floor else {
                continue
            }
            for event in candidate.events where applicable.contains(where: { $0.covers(event, chat: chat, kind: kind) }) {
                byEvent[event, default: []].append(candidate)
            }
        }
        var deliveries: [LocalAgentHookDelivery] = []
        for event in messageEvents {
            guard let list = byEvent[event] else {
                continue
            }
            var start = 0
            while start < list.count {
                let chunk = Array(list[start ..< min(list.count, start + maximumBatch)])
                deliveries.append(LocalAgentHookDelivery(id: deliveryId(event: event, chat: chat, first: chunk[0].id, last: chunk[chunk.count - 1].id), event: event.rawValue, chat: chat, kind: kind, title: title, messages: chunk.map(\.payload), created: now))
                start += maximumBatch
            }
        }
        let scanned = sorted.last.map { max($0.id, cursor ?? $0.id) }
        let next: Int32?
        if let scanned {
            next = scanned
        } else if cursor == nil {
            next = top
        } else {
            next = cursor
        }
        return (deliveries, next)
    }
}

public final class LocalAgentHookStore {
    public static let maximumOutbox = 1_000
    public static let maximumAge: TimeInterval = 48 * 3600
    public static let maximumAttempts = 200

    private let url: URL?
    private let now: () -> Date
    private let lock = NSLock()
    private var state: LocalAgentHookState
    public private(set) var isFresh: Bool
    private var needsLoad = false
    private var needsSave = false

    public init(url: URL?, now: @escaping () -> Date = Date.init) {
        self.url = url
        self.now = now
        state = LocalAgentHookState()
        isFresh = url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true
        needsLoad = !isFresh
        _ = loadLocked()
    }

    private func loadLocked() -> Bool {
        guard needsLoad, let url else { return true }
        do {
            let data = try AIAssistantEncryptedStorage.read(from: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            state = try decoder.decode(LocalAgentHookState.self, from: data)
            needsLoad = false
            return true
        } catch { return false }
    }

    public var current: LocalAgentHookState {
        lock.lock()
        defer { lock.unlock() }
        _ = loadLocked()
        return state
    }

    @discardableResult
    public func commit(_ deliveries: [LocalAgentHookDelivery], cursors: [String: LocalAgentHookCursor] = [:]) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard loadLocked() else { return 0 }
        let known = Set(state.outbox.map(\.id))
        for delivery in deliveries where !known.contains(delivery.id) && !delivery.messageList.isEmpty {
            state.outbox.append(delivery)
        }
        for (chat, cursor) in cursors {
            if let existing = state.cursors[chat], existing.id > cursor.id {
                continue
            }
            state.cursors[chat] = cursor
        }
        let dropped = pruneLocked()
        saveLocked()
        return dropped
    }

    public func next() -> LocalAgentHookDelivery? {
        lock.lock()
        defer { lock.unlock() }
        guard loadLocked() else { return nil }
        if pruneLocked() > 0 || needsSave {
            saveLocked()
        }
        return state.outbox.first
    }

    public func acknowledge(_ id: String) {
        lock.lock()
        guard loadLocked() else { lock.unlock(); return }
        state.outbox.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
    }

    @discardableResult
    public func failed(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard loadLocked(), let index = state.outbox.firstIndex(where: { $0.id == id }) else {
            return false
        }
        state.outbox[index].attempts += 1
        let dropped = state.outbox[index].attempts >= LocalAgentHookStore.maximumAttempts
        if dropped {
            state.outbox.remove(at: index)
        }
        saveLocked()
        return dropped
    }

    @discardableResult
    public func syncHooks(_ hooks: [LocalAgentAppHook]) -> (added: [LocalAgentHookWatch], changed: Bool) {
        let date = now()
        lock.lock()
        defer { lock.unlock() }
        guard loadLocked() else { return ([], false) }
        let previous = Dictionary(state.hooks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let firstSync = isFresh && state.hooks.isEmpty && state.cursors.isEmpty
        var added: [LocalAgentHookWatch] = []
        let watches = hooks.filter { LocalAgentHookCatchUp.messageEvents.contains($0.event) }.map { hook -> LocalAgentHookWatch in
            if let known = previous[hook.id], known.event == hook.event.rawValue, known.chats == hook.chats {
                return known
            }
            let since: Date
            if firstSync && hook.chats == nil {
                since = date
            } else {
                since = min(hook.created ?? date, date)
            }
            let watch = LocalAgentHookWatch(id: hook.id, event: hook.event.rawValue, chats: hook.chats, since: since)
            added.append(watch)
            return watch
        }
        let changed = watches != state.hooks
        state.hooks = watches
        state.cursors = state.cursors.filter { key, cursor in
            guard let chat = Int64(key) else {
                return false
            }
            return watches.contains { $0.covers(chat: chat, kind: cursor.kind) }
        }
        if changed {
            saveLocked()
        }
        return (added, changed)
    }

    private func pruneLocked() -> Int {
        let before = state.outbox.count
        let oldest = now().addingTimeInterval(-LocalAgentHookStore.maximumAge)
        state.outbox.removeAll { $0.created < oldest }
        if state.outbox.count > LocalAgentHookStore.maximumOutbox {
            state.outbox.removeFirst(state.outbox.count - LocalAgentHookStore.maximumOutbox)
        }
        return before - state.outbox.count
    }

    private func saveLocked() {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        needsSave = true
        do {
            try AIAssistantEncryptedStorage.write(encoder.encode(state), to: url)
            needsSave = false
        } catch {}
    }
}

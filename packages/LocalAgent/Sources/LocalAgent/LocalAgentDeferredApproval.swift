import Foundation

public enum LocalAgentApprovalWindow {
    public static let lifetime: TimeInterval = 12 * 60 * 60
    public static let shortWait: TimeInterval = 140
    public static let lateRunWindow: TimeInterval = 300
    public static let maxCallBytes = 64 * 1024
    public static let undeferrable: Set<String> = [LocalAgentActionDispatcher.approveAction, "call", "batch"]

    public static func isDeferrable(_ action: String) -> Bool {
        return !undeferrable.contains(action) && !LocalAgentActionDispatcher.foregroundActions.contains(action)
    }
}

public struct LocalAgentDeferredCall: Codable, Equatable {
    public var action: String
    public var params: String
    public var chatKey: String?
    public var agent: Int?
    public var fromHook: Bool?

    public init?(action: String, params: [String: Any], chatKey: String?, agent: Int? = nil, fromHook: Bool = false) {
        guard LocalAgentApprovalWindow.isDeferrable(action), JSONSerialization.isValidJSONObject(params), let data = try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]), data.count <= LocalAgentApprovalWindow.maxCallBytes else {
            return nil
        }
        self.action = action
        self.params = String(decoding: data, as: UTF8.self)
        self.chatKey = chatKey
        self.agent = agent
        self.fromHook = fromHook ? true : nil
    }

    public var parameters: [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: Data(params.utf8))) as? [String: Any]
    }
}

public struct LocalAgentApprovalFingerprint: Codable, Equatable {
    public var title: String
    public var text: String
    public var action: String

    public init(title: String, text: String, action: String) {
        self.title = title
        self.text = text
        self.action = action
    }

    public init(_ confirmation: LocalAgentConfirmation) {
        self.init(title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle)
    }

    public func matches(_ confirmation: LocalAgentConfirmation) -> Bool {
        return self == LocalAgentApprovalFingerprint(confirmation)
    }
}

public struct LocalAgentAwaitingApproval: Equatable {
    public var title: String
    public var expires: Date

    public init(title: String, expires: Date) {
        self.title = title
        self.expires = expires
    }

    public var json: [String: Any] {
        return [
            "awaiting_approval": true,
            "request": title,
            "open_until": ISO8601DateFormatter().string(from: expires),
            "note": LocalAgentAwaitingApproval.note
        ]
    }

    public static let note = "The user hasn't answered the confirmation card yet. It stays open in this chat for 12 hours. When they answer, Telegram carries out exactly what the card shows and you get a message here with the outcome. Don't ask again, don't retry and don't call this tool again for the same thing; tell the user in one line that it is waiting for their approval and end your turn."
}

public final class LocalAgentLateApprovals {
    public static let shared = LocalAgentLateApprovals()

    private struct Grant {
        let fingerprint: LocalAgentApprovalFingerprint
        let until: Date
    }

    private let lock = NSLock()
    private var grants: [Grant] = []

    public init() {}

    public func grant(_ fingerprint: LocalAgentApprovalFingerprint, now: Date = Date(), window: TimeInterval = LocalAgentApprovalWindow.lateRunWindow) {
        lock.lock()
        grants.removeAll { $0.until <= now }
        grants.append(Grant(fingerprint: fingerprint, until: now.addingTimeInterval(window)))
        lock.unlock()
    }

    public func take(_ confirmation: LocalAgentConfirmation, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        grants.removeAll { $0.until <= now }
        guard !confirmation.handsOff, let index = grants.firstIndex(where: { $0.fingerprint.matches(confirmation) }) else {
            return false
        }
        grants.remove(at: index)
        return true
    }

    public func revoke(_ fingerprint: LocalAgentApprovalFingerprint) {
        lock.lock()
        grants.removeAll { $0.fingerprint == fingerprint }
        lock.unlock()
    }
}

public final class LocalAgentAmbientCall {
    public static let shared = LocalAgentAmbientCall()

    private final class Slot {
        let call: LocalAgentDeferredCall
        var deferred: LocalAgentAwaitingApproval?

        init(call: LocalAgentDeferredCall) {
            self.call = call
        }
    }

    private let lock = NSLock()
    private var slot: Slot?

    public init() {}

    public func run<T>(_ call: LocalAgentDeferredCall?, _ body: () -> T) -> (value: T, deferred: LocalAgentAwaitingApproval?) {
        guard let call else {
            return (body(), nil)
        }
        let mine = Slot(call: call)
        lock.lock()
        let previous = slot
        slot = mine
        lock.unlock()
        let value = body()
        lock.lock()
        if slot === mine {
            slot = previous
        }
        let deferred = mine.deferred
        lock.unlock()
        return (value, deferred)
    }

    public var current: LocalAgentDeferredCall? {
        lock.lock()
        defer { lock.unlock() }
        return slot?.call
    }

    public func noteDeferred(_ call: LocalAgentDeferredCall, _ awaiting: LocalAgentAwaitingApproval) {
        lock.lock()
        if let slot, slot.call == call {
            slot.deferred = awaiting
        }
        lock.unlock()
    }
}

public final class LocalAgentApprovalTracker {
    public enum Phase: Equatable {
        case asking
        case deferred
    }

    public struct Entry: Equatable {
        public let id: Int32
        public var phase: Phase
        public let expires: Date
        public let deferrable: Bool
    }

    public typealias Schedule = (_ delay: TimeInterval, _ body: @escaping () -> Void) -> Void

    private var entries: [Int32: Entry] = [:]
    private let schedule: Schedule
    private let now: () -> Date
    private let shortWait: TimeInterval
    public var onShortWait: (Int32, Bool) -> Void = { _, _ in }
    public var onExpire: (Int32) -> Void = { _ in }

    public init(shortWait: TimeInterval = LocalAgentApprovalWindow.shortWait, now: @escaping () -> Date = Date.init, schedule: @escaping Schedule) {
        self.shortWait = shortWait
        self.now = now
        self.schedule = schedule
    }

    public func begin(_ id: Int32, deferrable: Bool, expires: Date) {
        entries[id] = Entry(id: id, phase: .asking, expires: expires, deferrable: deferrable)
        schedule(shortWait) { [weak self] in
            self?.shortWaitPassed(id)
        }
        armExpiry(id, expires: expires)
    }

    public func restore(_ id: Int32, expires: Date) -> Bool {
        guard expires > now() else {
            return false
        }
        entries[id] = Entry(id: id, phase: .deferred, expires: expires, deferrable: true)
        armExpiry(id, expires: expires)
        return true
    }

    private func armExpiry(_ id: Int32, expires: Date) {
        schedule(max(0, expires.timeIntervalSince(now()))) { [weak self] in
            self?.expiryPassed(id, expires: expires)
        }
    }

    private func shortWaitPassed(_ id: Int32) {
        guard var entry = entries[id], entry.phase == .asking else {
            return
        }
        if entry.deferrable, entry.expires > now() {
            entry.phase = .deferred
            entries[id] = entry
            onShortWait(id, true)
        } else {
            entries.removeValue(forKey: id)
            onShortWait(id, false)
        }
    }

    private func expiryPassed(_ id: Int32, expires: Date) {
        guard let entry = entries[id], entry.expires == expires else {
            return
        }
        if entry.expires > now() {
            armExpiry(id, expires: entry.expires)
            return
        }
        entries.removeValue(forKey: id)
        onExpire(id)
    }

    public func phase(_ id: Int32) -> Phase? {
        return entries[id]?.phase
    }

    public func expires(_ id: Int32) -> Date? {
        return entries[id]?.expires
    }

    @discardableResult
    public func settle(_ id: Int32) -> Entry? {
        return entries.removeValue(forKey: id)
    }

    public var live: [Int32] {
        return entries.keys.sorted()
    }
}

public enum LocalAgentApprovalNote {
    public static func approved(_ title: String, at date: Date, asked: Date?, result: Result<Any, LocalAgentActionError>) -> String {
        let when = time(date)
        let since = asked.map { " (you asked at \(time($0)))" } ?? ""
        switch result {
        case let .success(value):
            return "[Approval update: the user approved “\(title)” at \(when)\(since). Telegram carried it out exactly as the card showed. Result: \(LocalAgentApprovalNote.describe(value)). This settles your earlier pending request, so don't ask for it again. Continue with whatever is left of the task, if anything, and tell the user briefly.]"
        case let .failure(error):
            return "[Approval update: the user approved “\(title)” at \(when)\(since), but Telegram couldn't carry it out: \(error.text). Nothing else was done. Tell the user briefly; try again only if they want it.]"
        }
    }

    public static func declined(_ title: String, at date: Date, asked: Date?) -> String {
        let since = asked.map { " (you asked at \(time($0)))" } ?? ""
        return "[Approval update: the user declined “\(title)” at \(time(date))\(since). Nothing was done. Don't ask again unless the user brings it up.]"
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.isDate(date, inSameDayAs: Date()) ? "HH:mm" : "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static func describe(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return "done"
        }
        let text = String(decoding: data, as: UTF8.self)
        return text.count > 2000 ? String(text.prefix(2000)) + "…" : text
    }
}

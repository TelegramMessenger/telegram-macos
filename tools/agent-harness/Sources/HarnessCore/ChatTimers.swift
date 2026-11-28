import Foundation

public struct ChatTimer: Codable, Equatable {
    public let id: Int
    public let chat: String
    public let message: String
    public let due: Date
    public let created: Date

    var ringsAtOnce: Bool {
        return due <= created
    }

    var json: [String: Any] {
        let iso = ISO8601DateFormatter()
        return ["id": id, "message": message, "rings_at": iso.string(from: due), "seconds_left": max(0, Int(due.timeIntervalSinceNow.rounded(.up)))]
    }
}

public enum TurnClock {
    private static let lock = NSLock()
    private static var starts: [String: Date] = [:]
    static let latencyAllowance: TimeInterval = 30

    public static func note(_ chat: String, at date: Date = Date()) {
        lock.lock()
        starts[chat] = date
        lock.unlock()
    }

    public static func started(_ chat: String, now: Date = Date()) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        guard let start = starts[chat], now.timeIntervalSince(start) <= latencyAllowance, start <= now else {
            return nil
        }
        return start
    }
}

public final class ChatTimers {
    public static let maximumSeconds = 86_400
    public static let maximumPending = 50
    static let retryInterval: TimeInterval = 5
    static let retryLimit: TimeInterval = 600

    private let lock = NSLock()
    private let url: URL?
    private let journal: Journal
    private let deliver: ([String: Any]) -> Bool
    private let queue = DispatchQueue(label: "harness.timers")
    private var items: [ChatTimer] = []
    private let ids: IdCounter
    private var sources: [Int: DispatchSourceTimer] = [:]
    private var firstTry: [Int: Date] = [:]
    private var started = false
    public var postLater: ((_ chat: String, _ text: String) -> Void)?
    var handOffAfter: TimeInterval = 60

    public init(url: URL?, journal: Journal, deliver: @escaping ([String: Any]) -> Bool) {
        self.url = url
        ids = IdCounter(beside: url)
        self.journal = journal
        self.deliver = deliver
        items = StateFile.load([ChatTimer].self, from: url, dates: true, journal: journal) ?? []
    }

    public static func telegram(_ broker: ActionBroker, timeout: TimeInterval = 30) -> ([String: Any]) -> Bool {
        return { params in
            guard broker.isAppConnected else {
                return false
            }
            switch broker.notifyOnce(event: BackgroundTasks.assistantEvent, params: params, timeout: timeout) {
            case .success:
                return true
            case let .failure(message):
                return message == ActionBrokerError.unconfirmed.description
            }
        }
    }

    public var all: [ChatTimer] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func start() {
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        let pending = items
        lock.unlock()
        pending.forEach(arm)
    }

    public func set(seconds: Int?, message rawMessage: String, chat: String?, now: Date = Date()) -> Result<ChatTimer, HarnessFailure> {
        guard let chat, !chat.isEmpty else {
            return .failure(HarnessFailure("timers need the user's chat; this session has none"))
        }
        guard let seconds, (1 ... ChatTimers.maximumSeconds).contains(seconds) else {
            return .failure(HarnessFailure("seconds must be from 1 to \(ChatTimers.maximumSeconds); use schedule_task for longer"))
        }
        let message = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return .failure(HarnessFailure("message is required: the text posted when the timer rings"))
        }
        let base = TurnClock.started(chat, now: now) ?? now
        let due = max(now, base.addingTimeInterval(TimeInterval(seconds)))
        lock.lock()
        guard items.count < ChatTimers.maximumPending else {
            lock.unlock()
            return .failure(HarnessFailure("too many timers are pending; cancel some first"))
        }
        let timer = ChatTimer(id: ids.take(after: items.map(\.id)), chat: chat, message: String(message.prefix(2000)), due: due, created: now)
        items.append(timer)
        let armed = started
        lock.unlock()
        save()
        journal.log("timers", "#\(timer.id) set for \(seconds)s, rings in \(String(format: "%.1f", due.timeIntervalSince(now)))s")
        if armed {
            arm(timer)
        }
        return .success(timer)
    }

    public func list(chat: String?) -> [ChatTimer] {
        return all.filter { chat == nil || $0.chat == chat }
    }

    public func cancel(id: Int, chat: String?) -> Bool {
        lock.lock()
        guard let index = items.firstIndex(where: { $0.id == id && (chat == nil || $0.chat == chat) }) else {
            lock.unlock()
            return false
        }
        items.remove(at: index)
        let source = sources.removeValue(forKey: id)
        firstTry.removeValue(forKey: id)
        lock.unlock()
        source?.cancel()
        save()
        journal.log("timers", "#\(id) cancelled")
        return true
    }

    private func arm(_ timer: ChatTimer) {
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        source.schedule(wallDeadline: .now() + max(0, timer.due.timeIntervalSinceNow), leeway: .milliseconds(5))
        source.setEventHandler { [weak self] in
            self?.ring(timer.id)
        }
        lock.lock()
        sources[timer.id]?.cancel()
        sources[timer.id] = source
        lock.unlock()
        source.resume()
    }

    private func ring(_ id: Int) {
        lock.lock()
        guard let timer = items.first(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        lock.unlock()
        let late = Date().timeIntervalSince(timer.due)
        if EvalChats.contains(timer.chat) {
            finish(id)
            journal.log("timers", "#\(id) rang in eval chat \(timer.chat) \(String(format: "%.2f", late))s after its time, not posted: \(timer.message.prefix(80))")
            return
        }
        if deliver(["chat": timer.chat, "text": timer.message]) {
            finish(id)
            journal.log("timers", "#\(id) rang \(String(format: "%.2f", late))s after its time")
            return
        }
        lock.lock()
        let since = firstTry[id] ?? Date()
        firstTry[id] = since
        lock.unlock()
        let trying = Date().timeIntervalSince(since)
        if let postLater, trying >= handOffAfter {
            finish(id)
            postLater(timer.chat, ChatTimers.lateText(timer))
            journal.log("timers", "#\(id) waits for Telegram in the outbox; it was due \(Int(late))s ago")
        } else if postLater != nil || trying < ChatTimers.retryLimit {
            queue.asyncAfter(deadline: .now() + ChatTimers.retryInterval) { [weak self] in
                self?.ring(id)
            }
        } else {
            finish(id)
            journal.log("timers", "#\(id) dropped: Telegram stayed offline for \(Int(trying))s")
        }
    }

    static func lateText(_ timer: ChatTimer) -> String {
        let when = timer.due.formatted(date: Calendar.current.isDateInToday(timer.due) ? .omitted : .abbreviated, time: .shortened)
        return CoreL10n.tr("chatTimers.due.at.telegram.wasn.t.open.then", CoreL10n.argument(timer.message), CoreL10n.argument(when)) //TODOLANG
    }

    private func finish(_ id: Int) {
        lock.lock()
        firstTry.removeValue(forKey: id)
        items.removeAll { $0.id == id }
        sources.removeValue(forKey: id)?.cancel()
        lock.unlock()
        save()
    }

    private func save() {
        guard let url else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(items).write(to: url, options: .atomic)
    }
}

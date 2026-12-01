import Foundation

public struct LocalAgentTelegramBot: Equatable {
    public static let maximumUsernameLength = 64

    public let username: String?
    public let userId: Int64?
    public let inline: Bool
    public let guest: Bool
    public let paired: Bool

    public init(username: String?, userId: Int64?, inline: Bool, guest: Bool = false, paired: Bool) {
        self.username = LocalAgentTelegramBot.normalizedUsername(username)
        self.userId = userId.flatMap { $0 > 0 ? $0 : nil }
        self.inline = inline
        self.guest = guest
        self.paired = paired
    }

    public init(_ object: [String: Any]) {
        self.init(username: object["username"] as? String, userId: LocalAgentTelegramBot.int64(object["user_id"]), inline: LocalAgentTelegramBot.flag(object["inline"]), guest: LocalAgentTelegramBot.flag(object["guest"]), paired: LocalAgentTelegramBot.flag(object["paired"]))
    }

    public var suggestedUsername: String? {
        guard paired, inline || guest else {
            return nil
        }
        return username
    }

    public var key: String {
        return "\(username?.lowercased() ?? "")#\(userId ?? 0)"
    }

    public func accepts(userId candidate: Int64, usernames: [String], isBot: Bool, supportsInline: Bool, supportsGuest: Bool = false) -> Bool {
        guard isBot, (inline && supportsInline) || (guest && supportsGuest), let username = suggestedUsername?.lowercased() else {
            return false
        }
        if let userId, userId != candidate {
            return false
        }
        return usernames.contains(where: { $0.lowercased() == username })
    }

    static func normalizedUsername(_ value: String?) -> String? {
        guard var username = value?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if username.hasPrefix("@") {
            username.removeFirst()
        }
        guard !username.isEmpty, username.count <= maximumUsernameLength else {
            return nil
        }
        let allowed = username.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", "_":
                return true
            default:
                return false
            }
        }
        return allowed ? username : nil
    }

    static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                return nil
            }
            let value = number.int64Value
            guard number == NSNumber(value: value) else {
                return nil
            }
            return value
        }
        if let string = value as? String {
            return Int64(string.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func flag(_ value: Any?) -> Bool {
        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? String {
            return ["true", "1", "yes"].contains(string.lowercased())
        }
        return false
    }
}

public enum LocalAgentTelegramBotFetch: Equatable {
    case bot(LocalAgentTelegramBot?)
    case failed

    public init(status: Int, object: [String: Any]) {
        switch status {
        case 200:
            self = .bot(LocalAgentTelegramBot(object))
        case 400 ..< 500:
            self = .bot(nil)
        default:
            self = .failed
        }
    }
}

public final class LocalAgentTelegramBotSource {
    public static let ttl: TimeInterval = 60
    public static let failureTTL: TimeInterval = 10
    public static let settleDelay: TimeInterval = 0.5

    struct SocketIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private let lock = NSLock()
    private let queue: DispatchQueue
    private let fetch: () -> LocalAgentTelegramBotFetch
    private let socketPath: () -> String
    private let now: () -> TimeInterval
    private var value: LocalAgentTelegramBot?
    private var expiresAt: TimeInterval?
    private var fetching = false
    private var refetch = false
    private var socket: SocketIdentity??
    private var watcher: LocalAgentSocketWatcher?
    private var observers: [Int: (LocalAgentTelegramBot?) -> Void] = [:]
    private var nextObserver = 0

    public init(queue: DispatchQueue = DispatchQueue(label: "LocalAgentTelegramBotSource", qos: .utility), socketPath: @escaping () -> String, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, fetch: @escaping () -> LocalAgentTelegramBotFetch) {
        self.queue = queue
        self.socketPath = socketPath
        self.now = now
        self.fetch = fetch
    }

    deinit {
        watcher?.cancel()
    }

    public func start() {
        lock.lock()
        guard watcher == nil else {
            lock.unlock()
            return
        }
        let path = socketPath()
        let watcher = LocalAgentSocketWatcher(path: path, queue: queue, changed: { [weak self] in
            self?.socketChanged(LocalAgentTelegramBotSource.identity(of: path))
        })
        self.watcher = watcher
        lock.unlock()
        watcher.start()
    }

    public var current: LocalAgentTelegramBot? {
        lock.lock()
        let value = self.value
        let stale = expiresAt.map { now() >= $0 } ?? true
        let shouldFetch = stale && !fetching
        if shouldFetch {
            fetching = true
        }
        lock.unlock()
        if shouldFetch {
            queue.async { [weak self] in
                self?.performFetch()
            }
        }
        return value
    }

    public var cached: LocalAgentTelegramBot? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    public func refresh(after delay: TimeInterval = 0) {
        lock.lock()
        expiresAt = nil
        if fetching {
            refetch = true
            lock.unlock()
            return
        }
        fetching = true
        lock.unlock()
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.performFetch()
        }
    }

    public func observe(_ observer: @escaping (LocalAgentTelegramBot?) -> Void) -> () -> Void {
        lock.lock()
        let id = nextObserver
        nextObserver += 1
        observers[id] = observer
        lock.unlock()
        return { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            self.observers.removeValue(forKey: id)
            self.lock.unlock()
        }
    }

    func socketChanged(_ identity: SocketIdentity?) {
        lock.lock()
        let changed: Bool
        if case let .some(previous) = socket {
            changed = previous != identity
        } else {
            changed = true
        }
        socket = .some(identity)
        lock.unlock()
        if changed {
            refresh(after: LocalAgentTelegramBotSource.settleDelay)
        }
    }

    static func identity(of path: String) -> SocketIdentity? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else {
            return nil
        }
        return SocketIdentity(device: info.st_dev, inode: info.st_ino)
    }

    private func performFetch() {
        let result = fetch()
        lock.lock()
        let previous = value
        switch result {
        case let .bot(bot):
            value = bot
            expiresAt = now() + LocalAgentTelegramBotSource.ttl
        case .failed:
            value = nil
            expiresAt = now() + LocalAgentTelegramBotSource.failureTTL
        }
        let again = refetch
        refetch = false
        fetching = again
        let updated = value
        let notify = previous != updated ? Array(observers.values) : []
        lock.unlock()
        for observer in notify {
            observer(updated)
        }
        if again {
            queue.asyncAfter(deadline: .now() + LocalAgentTelegramBotSource.settleDelay) { [weak self] in
                self?.performFetch()
            }
        }
    }
}

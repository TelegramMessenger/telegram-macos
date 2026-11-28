import Foundation

public final class ImageDecodeCache<Key: Hashable, Value> {
    private final class Entry {
        let key: Key
        let value: Value
        let cost: Int
        let deadline: TimeInterval
        var expires: TimeInterval
        weak var previous: Entry?
        var next: Entry?

        init(key: Key, value: Value, cost: Int, expires: TimeInterval) {
            self.key = key
            self.value = value
            self.cost = cost
            self.deadline = expires
            self.expires = expires
        }
    }

    private let lock = NSLock()
    private let maximumCost: Int
    private let maximumCount: Int
    private let maximumAge: TimeInterval
    private let hitLifetime: TimeInterval?
    private let clock: () -> TimeInterval
    private var entries: [Key: Entry] = [:]
    private var newest: Entry?
    private var oldest: Entry?
    private var cost = 0
    private let expiryTimer: DispatchSourceTimer
    private let onRemove: ((Key) -> Void)?
    private var removedKeys: [Key] = []

    public init(maximumCost: Int, maximumCount: Int, maximumAge: TimeInterval, hitLifetime: TimeInterval? = nil, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, onRemove: ((Key) -> Void)? = nil) {
        precondition(maximumCost >= 0 && maximumCount >= 0 && maximumAge.isFinite && maximumAge > 0)
        precondition(hitLifetime.map { $0.isFinite && $0 > 0 } ?? true)
        self.maximumCost = maximumCost
        self.maximumCount = maximumCount
        self.maximumAge = maximumAge
        self.hitLifetime = hitLifetime
        self.clock = clock
        self.onRemove = onRemove
        expiryTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        expiryTimer.schedule(deadline: .distantFuture)
        expiryTimer.setEventHandler { [weak self] in self?.removeExpired() }
        expiryTimer.resume()
    }

    deinit { expiryTimer.cancel() }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var totalCost: Int {
        lock.lock()
        defer { lock.unlock() }
        return cost
    }

    public func value(forKey key: Key, whileHeld: ((Key, Value) -> Void)? = nil) -> Value? {
        if Thread.isMainThread {
            guard lock.try() else { return nil }
        } else {
            lock.lock()
        }
        defer { unlockAndReportRemovals() }
        guard let entry = entries[key] else { return nil }
        let now = clock()
        guard entry.expires > now else {
            remove(entry)
            scheduleExpiry()
            return nil
        }
        unlink(entry)
        prepend(entry)
        if let hitLifetime {
            let expires = min(entry.deadline, now + hitLifetime)
            let shortened = expires < entry.expires
            entry.expires = expires
            if shortened {
                scheduleExpiry()
            }
        }
        whileHeld?(entry.key, entry.value)
        return entry.value
    }

    @discardableResult
    public func insert(_ value: Value, forKey key: Key, cost: Int) -> Bool {
        guard cost >= 0, cost <= maximumCost, maximumCount > 0 else { return false }
        lock.lock()
        defer { unlockAndReportRemovals() }
        let now = clock()
        expire(before: now)
        if let previous = entries[key] { remove(previous) }
        while entries.count >= maximumCount || self.cost > maximumCost - cost {
            guard let entry = oldest else { return false }
            remove(entry)
        }
        let entry = Entry(key: key, value: value, cost: cost, expires: now + maximumAge)
        entries[key] = entry
        self.cost += cost
        prepend(entry)
        scheduleExpiry()
        return true
    }

    @discardableResult
    public func removeValue(forKey key: Key, where matches: (Value) -> Bool) -> Bool {
        lock.lock()
        defer { unlockAndReportRemovals() }
        guard let entry = entries[key], matches(entry.value) else { return false }
        remove(entry)
        scheduleExpiry()
        return true
    }

    public func removeExpired() {
        lock.lock()
        expire(before: clock())
        scheduleExpiry()
        unlockAndReportRemovals()
    }

    public func removeAll() {
        lock.lock()
        while let entry = oldest {
            remove(entry)
        }
        scheduleExpiry()
        unlockAndReportRemovals()
    }

    private func unlockAndReportRemovals() {
        guard let onRemove = onRemove, !removedKeys.isEmpty else {
            lock.unlock()
            return
        }
        let removed = removedKeys
        removedKeys.removeAll()
        lock.unlock()
        removed.forEach(onRemove)
    }

    private func expire(before now: TimeInterval) {
        for entry in entries.values.filter({ $0.expires <= now }) { remove(entry) }
    }

    private func scheduleExpiry() {
        if let expires = entries.values.map({ $0.expires }).min() {
            expiryTimer.schedule(deadline: .now() + max(0.001, expires - clock()))
        } else {
            expiryTimer.schedule(deadline: .distantFuture)
        }
    }

    private func remove(_ entry: Entry) {
        entries.removeValue(forKey: entry.key)
        cost -= entry.cost
        unlink(entry)
        if onRemove != nil { removedKeys.append(entry.key) }
    }

    private func unlink(_ entry: Entry) {
        if newest === entry { newest = entry.next }
        if oldest === entry { oldest = entry.previous }
        entry.previous?.next = entry.next
        entry.next?.previous = entry.previous
        entry.previous = nil
        entry.next = nil
    }

    private func prepend(_ entry: Entry) {
        entry.next = newest
        newest?.previous = entry
        newest = entry
        if oldest == nil { oldest = entry }
    }
}

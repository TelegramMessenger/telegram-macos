import Foundation

final class IdleItemCache<Value> {
    private struct Entry {
        let value: Value
        var accessedAt: TimeInterval
        var accessIndex: UInt64
    }

    private let lock = NSLock()
    private let capacity: Int
    let byteLimit: Int
    private let byteSize: KeyPath<Value, Int>?
    private let timerLeeway: DispatchTimeInterval
    private var byteCount = 0
    private let idleTimeout: TimeInterval
    private let sweepInterval: TimeInterval
    private let clock: () -> TimeInterval
    private var entries: [String: Entry] = [:]
    private var accessIndex: UInt64 = 0
    private var generation: UInt64 = 0
    private var timer: DispatchSourceTimer?

    init(capacity: Int, idleTimeout: TimeInterval, sweepInterval: TimeInterval = 15,
         timerLeeway: DispatchTimeInterval = .seconds(5), byteLimit: Int = .max, byteSize: KeyPath<Value, Int>? = nil,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.capacity = max(1, capacity)
        self.idleTimeout = idleTimeout
        self.sweepInterval = sweepInterval
        self.timerLeeway = timerLeeway
        self.byteLimit = max(0, byteLimit)
        self.byteSize = byteSize
        self.clock = clock
    }

    var currentGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func value(forKey key: String) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return touchLocked(key: key, now: clock())
    }

    func lookupAfterSweep(forKey key: String) -> (value: Value?, generation: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        removeExpiredLocked(now: now)
        return (touchLocked(key: key, now: now), generation)
    }

    func values<S: Sequence>(forKeys keys: S) -> [String: Value] where S.Element == String {
        lock.lock()
        defer { lock.unlock() }
        let now = clock()
        var result: [String: Value] = [:]
        for key in keys {
            if let value = touchLocked(key: key, now: now) {
                result[key] = value
            }
        }
        return result
    }

    func set(_ values: [String: Value], ifGeneration expected: UInt64? = nil) {
        if values.isEmpty {
            return
        }
        lock.lock()
        if let expected = expected, expected != generation {
            lock.unlock()
            return
        }
        let now = clock()
        for (key, value) in values {
            insertLocked(value, forKey: key, now: now)
        }
        startTimerLocked()
        lock.unlock()
    }

    private func removeLocked(_ key: String) {
        if let removed = entries.removeValue(forKey: key), let byteSize {
            byteCount -= removed.value[keyPath: byteSize]
        }
    }

    private func insertLocked(_ value: Value, forKey key: String, now: TimeInterval) {
        let bytes = byteSize.map { value[keyPath: $0] } ?? 0
        guard bytes >= 0, bytes <= byteLimit else { return }
        removeLocked(key)
        while entries.count >= capacity || byteCount > byteLimit - bytes {
            guard let oldest = entries.min(by: { $0.value.accessIndex < $1.value.accessIndex }) else {
                break
            }
            removeLocked(oldest.key)
        }
        accessIndex &+= 1
        entries[key] = Entry(value: value, accessedAt: now, accessIndex: accessIndex)
        byteCount += bytes
    }

    func removeAll(where predicate: (String) -> Bool) {
        lock.lock()
        generation &+= 1
        for key in entries.keys where predicate(key) {
            removeLocked(key)
        }
        if entries.isEmpty {
            stopTimerLocked()
        }
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        generation &+= 1
        entries.removeAll()
        byteCount = 0
        stopTimerLocked()
        lock.unlock()
    }

    private func touchLocked(key: String, now: TimeInterval) -> Value? {
        guard var entry = entries[key] else {
            return nil
        }
        if now - entry.accessedAt >= idleTimeout {
            removeLocked(key)
            return nil
        }
        accessIndex &+= 1
        entry.accessedAt = now
        entry.accessIndex = accessIndex
        entries[key] = entry
        return entry.value
    }

    private func startTimerLocked() {
        if entries.isEmpty || timer != nil {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + sweepInterval, repeating: sweepInterval, leeway: timerLeeway)
        timer.setEventHandler { [weak self] in
            self?.removeExpired()
        }
        self.timer = timer
        timer.resume()
    }

    private func stopTimerLocked() {
        timer?.cancel()
        timer = nil
    }

    private func removeExpired() {
        lock.lock()
        removeExpiredLocked(now: clock())
        lock.unlock()
    }

    private func removeExpiredLocked(now: TimeInterval) {
        let expired = entries.compactMap { key, entry in
            now - entry.accessedAt >= idleTimeout ? key : nil
        }
        for key in expired {
            removeLocked(key)
        }
        if entries.isEmpty {
            stopTimerLocked()
        }
    }

    deinit {
        timer?.cancel()
    }
}

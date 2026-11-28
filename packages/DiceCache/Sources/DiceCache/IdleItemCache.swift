import Foundation

final class IdleItemCache<Value> {
    private struct Entry {
        let value: Value
        var accessedAt: TimeInterval
        var accessIndex: UInt64
    }

    private let lock = NSLock()
    private let capacity: Int
    private let idleTimeout: TimeInterval
    private let sweepInterval: TimeInterval
    private let clock: () -> TimeInterval
    private var entries: [String: Entry] = [:]
    private var accessIndex: UInt64 = 0
    private var generation: UInt64 = 0
    private var timer: DispatchSourceTimer?

    init(capacity: Int, idleTimeout: TimeInterval, sweepInterval: TimeInterval = 15, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.capacity = max(1, capacity)
        self.idleTimeout = idleTimeout
        self.sweepInterval = sweepInterval
        self.clock = clock
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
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
            accessIndex &+= 1
            entries[key] = Entry(value: value, accessedAt: now, accessIndex: accessIndex)
        }
        while entries.count > capacity {
            guard let oldest = entries.min(by: { $0.value.accessIndex < $1.value.accessIndex }) else {
                break
            }
            entries.removeValue(forKey: oldest.key)
        }
        startTimerLocked()
        lock.unlock()
    }

    func removeAll(where predicate: (String) -> Bool) {
        lock.lock()
        generation &+= 1
        for key in entries.keys where predicate(key) {
            entries.removeValue(forKey: key)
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
        stopTimerLocked()
        lock.unlock()
    }

    private func touchLocked(key: String, now: TimeInterval) -> Value? {
        guard var entry = entries[key] else {
            return nil
        }
        if now - entry.accessedAt >= idleTimeout {
            entries.removeValue(forKey: key)
            return nil
        }
        accessIndex &+= 1
        entry.accessedAt = now
        entry.accessIndex = accessIndex
        entries[key] = entry
        return entry.value
    }

    private func startTimerLocked() {
        if timer != nil {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + sweepInterval, repeating: sweepInterval, leeway: .seconds(5))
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
        let now = clock()
        let expired = entries.compactMap { key, entry in
            now - entry.accessedAt >= idleTimeout ? key : nil
        }
        for key in expired {
            entries.removeValue(forKey: key)
        }
        if entries.isEmpty {
            stopTimerLocked()
        }
        lock.unlock()
    }

    deinit {
        timer?.cancel()
    }
}

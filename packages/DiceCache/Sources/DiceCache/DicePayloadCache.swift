import Foundation

final class DicePayloadCache {
    private struct Entry {
        let data: Data
        var accessedAt: TimeInterval
        var accessIndex: UInt64
    }

    private let lock = NSLock()
    private let byteLimit: Int
    private let idleTimeout: TimeInterval
    private let sweepInterval: TimeInterval
    private let clock: () -> TimeInterval
    private var entries: [String: Entry] = [:]
    private var byteCount = 0
    private var accessIndex: UInt64 = 0
    private var generation: UInt64 = 0
    private var timer: DispatchSourceTimer?

    init(byteLimit: Int = 4 * 1024 * 1024, idleTimeout: TimeInterval = 60, sweepInterval: TimeInterval = 5, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.byteLimit = max(0, byteLimit)
        self.idleTimeout = idleTimeout
        self.sweepInterval = sweepInterval
        self.clock = clock
    }

    var retainedByteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return byteCount
    }

    func cachedValue(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return touchLocked(key: key, now: clock())
    }

    func value(forKey key: String, load: () -> Data?) -> Data? {
        lock.lock()
        let generation = self.generation
        if let data = touchLocked(key: key, now: clock()) {
            lock.unlock()
            return data
        }
        lock.unlock()

        guard let data = load() else {
            return nil
        }
        guard !data.isEmpty, data.count <= byteLimit else {
            return data
        }

        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation else {
            return data
        }
        if let previous = entries.removeValue(forKey: key) {
            byteCount -= previous.data.count
        }
        while byteCount > byteLimit - data.count || entries.count >= 256 {
            guard let oldest = entries.min(by: { $0.value.accessIndex < $1.value.accessIndex }) else {
                break
            }
            byteCount -= oldest.value.data.count
            entries.removeValue(forKey: oldest.key)
        }
        accessIndex &+= 1
        entries[key] = Entry(data: data, accessedAt: clock(), accessIndex: accessIndex)
        byteCount += data.count
        if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + sweepInterval, repeating: sweepInterval)
            timer.setEventHandler { [weak self] in
                self?.removeExpired()
            }
            self.timer = timer
            timer.resume()
        }
        return data
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        byteCount = 0
        generation &+= 1
        timer?.cancel()
        timer = nil
        lock.unlock()
    }

    private func touchLocked(key: String, now: TimeInterval) -> Data? {
        removeExpiredLocked(now: now)
        guard var entry = entries[key] else {
            return nil
        }
        accessIndex &+= 1
        entry.accessedAt = now
        entry.accessIndex = accessIndex
        entries[key] = entry
        return entry.data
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
            if let entry = entries.removeValue(forKey: key) {
                byteCount -= entry.data.count
            }
        }
        if entries.isEmpty {
            timer?.cancel()
            timer = nil
        }
    }

    deinit {
        timer?.cancel()
    }
}

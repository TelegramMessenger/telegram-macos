import Foundation

public final class MemoryCache<Key: Hashable, Value> {
    @usableFromInline struct Entry {
        @usableFromInline var value: Value?, used: TimeInterval, expires: TimeInterval, order: UInt64
        @usableFromInline let cost: Int, deadline: TimeInterval

        @inlinable init(value: Value, used: TimeInterval, expires: TimeInterval, order: UInt64, cost: Int, deadline: TimeInterval) {
            (self.value, self.used, self.expires, self.order) = (value, used, expires, order)
            (self.cost, self.deadline) = (cost, deadline)
        }
    }

    @usableFromInline let lock = NSLock()
    @usableFromInline var limits: (cost: Int, count: Int)
    @usableFromInline let lifetimes: (age: TimeInterval, unread: TimeInterval, read: TimeInterval, unused: TimeInterval)
    @usableFromInline let isHeld: ((inout Value?) -> Bool)?
    @usableFromInline let expiresOnUse: Bool, keepsOversized: Bool, waitsOnMainThread: Bool, ages: Bool
    @usableFromInline let sweep: (interval: TimeInterval?, leeway: DispatchTimeInterval, queue: DispatchQueue)
    @usableFromInline let clock: () -> TimeInterval
    @usableFromInline let onRemove: ((Key) -> Void)?
    @usableFromInline var entries: [Key: Entry] = [:]
    @usableFromInline var cost = 0
    @usableFromInline var purges: UInt64 = 0, uses: UInt64 = 0
    @usableFromInline var removed: [(key: Key, entry: Entry)] = []
    @usableFromInline var earliestExpiry = TimeInterval.infinity
    private var timer: DispatchSourceTimer?

    public init(maximumCost: Int = .max, maximumCount: Int = .max, maximumAge: TimeInterval = .infinity, idleTimeout: TimeInterval = .infinity, hitLifetime: TimeInterval? = nil,
                unusedTimeout: TimeInterval = .infinity, isHeld: ((inout Value?) -> Bool)? = nil, expiresOnUse: Bool = true, keepsOversized: Bool = false, waitsOnMainThread: Bool = true,
                sweepInterval: TimeInterval? = nil, sweepLeeway: DispatchTimeInterval = .nanoseconds(0), sweepQueue: DispatchQueue = .global(qos: .utility),
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, onRemove: ((Key) -> Void)? = nil) {
        limits = (maximumCost, maximumCount)
        lifetimes = (maximumAge, idleTimeout, hitLifetime ?? idleTimeout, unusedTimeout)
        ages = min(maximumAge, idleTimeout, hitLifetime ?? .infinity, unusedTimeout) < .infinity
        (self.isHeld, self.expiresOnUse, self.keepsOversized, self.waitsOnMainThread) = (isHeld, expiresOnUse, keepsOversized, waitsOnMainThread)
        sweep = (sweepInterval, sweepLeeway, sweepQueue)
        (self.clock, self.onRemove) = (clock, onRemove)
    }

    deinit { timer?.cancel() }

    public var count: Int { lock.withLock { entries.count } }
    public var totalCost: Int { lock.withLock { cost } }
    public var generation: UInt64 { lock.withLock { purges } }
    public var isSweeping: Bool { lock.withLock { timer != nil } }

    public var maximumCount: Int {
        get { lock.withLock { limits.count } }
        set { change { limits.count = newValue; trim(toCount: newValue, cost: limits.cost) } }
    }

    public var maximumCost: Int {
        get { lock.withLock { limits.cost } }
        set { change { limits.cost = newValue; trim(toCount: limits.count, cost: newValue) } }
    }

    @inlinable
    public func value(_ key: Key, _ make: () -> Value) -> Value {
        if let value = value(forKey: key) { return value }
        let value = make()
        insert(value, forKey: key)
        return value
    }

    @inlinable
    public func value(_ key: Key, _ make: () -> Value?) -> Value? {
        if let value = value(forKey: key) { return value }
        guard let value = make() else { return nil }
        insert(value, forKey: key)
        return value
    }

    @inlinable
    public func value(forKey key: Key, now: TimeInterval? = nil, whileHeld: ((Key, Value) -> Void)? = nil) -> Value? {
        if waitsOnMainThread || !Thread.isMainThread {
            lock.lock()
        } else if !lock.try() {
            return nil
        }
        defer { unlock() }
        guard let index = entries.index(forKey: key) else { return nil }
        if ages {
            let now = now ?? clock()
            guard entries.values[index].expires > now || !expiresOnUse else {
                remove(at: index)
                return nil
            }
            let expires = min(entries.values[index].deadline, now + lifetimes.read)
            entries.values[index].used = now
            entries.values[index].expires = expires
            schedule(expires, now: now)
        }
        uses &+= 1
        entries.values[index].order = uses
        if let whileHeld, let value = entries.values[index].value { whileHeld(entries.keys[index], value) }
        return entries.values[index].value
    }

    @discardableResult
    @inlinable
    public func insert(_ value: Value, forKey key: Key, cost: Int = 0, replacing placeholder: Key? = nil, ifGeneration expected: UInt64? = nil, now: TimeInterval? = nil) -> Bool {
        change {
            guard cost >= 0, cost <= limits.cost || keepsOversized, limits.count > 0, expected == nil || expected == purges else { return false }
            let now = ages ? now ?? clock() : 0
            if expiresOnUse, earliestExpiry <= now { expire(now) }
            if let previous = entries.index(forKey: key) { remove(at: previous) }
            if let placeholder, let previous = entries.index(forKey: placeholder) { remove(at: previous) }
            trim(toCount: limits.count - 1, cost: limits.cost - cost)
            let deadline = now + lifetimes.age, expires = min(deadline, now + lifetimes.unread)
            uses &+= 1
            entries[key] = Entry(value: value, used: now, expires: expires, order: uses, cost: cost, deadline: deadline)
            self.cost &+= cost
            if ages { schedule(expires, now: now) }
            return true
        }
    }

    @discardableResult
    public func removeValue(forKey key: Key, where matches: (Value) -> Bool = { _ in true }) -> Bool {
        change {
            guard let index = entries.index(forKey: key), let value = entries.values[index].value, matches(value) else { return false }
            remove(at: index)
            return true
        }
    }

    public func removeAll(where matches: (Key) -> Bool = { _ in true }) {
        change {
            purges &+= 1
            entries.keys.filter(matches).forEach(remove)
        }
    }

    public func removeExpired(now: TimeInterval? = nil) {
        change { expire(now ?? clock()) }
    }

    @inlinable
    func change<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { unlock() }
        return body()
    }

    @inlinable
    func unlock() {
        if removed.isEmpty { lock.unlock() } else { unlockAndRelease() }
    }

    @usableFromInline func unlockAndRelease() {
        if entries.isEmpty, let timer {
            timer.cancel()
            self.timer = nil
            earliestExpiry = .infinity
        }
        let released = removed
        removed = []
        withExtendedLifetime(released) {
            lock.unlock()
            if let onRemove { released.forEach { onRemove($0.key) } }
        }
    }

    @inlinable
    func trim(toCount count: Int, cost limit: Int) {
        while !entries.isEmpty, entries.count > count || limits.cost < .max && cost > limit {
            var index = entries.startIndex, oldest = index
            while index != entries.endIndex {
                if entries.values[index].order < entries.values[oldest].order { oldest = index }
                entries.formIndex(after: &index)
            }
            remove(at: oldest)
        }
    }

    @usableFromInline func expire(_ now: TimeInterval) {
        var expired: [Key] = [], next = TimeInterval.infinity, index = entries.startIndex
        while index != entries.endIndex {
            let expires = entries.values[index].expires
            if expires <= now || now - entries.values[index].used >= lifetimes.unused && isHeld?(&entries.values[index].value) == false {
                expired.append(entries.keys[index])
            } else {
                next = min(next, expires)
            }
            entries.formIndex(after: &index)
        }
        expired.forEach(remove)
        earliestExpiry = .infinity
        schedule(next, now: now)
    }

    @usableFromInline func schedule(_ expires: TimeInterval, now: TimeInterval) {
        let isEarlier = expires < earliestExpiry
        if isEarlier { earliestExpiry = expires }
        guard sweep.interval == nil ? isEarlier : timer == nil, !entries.isEmpty else { return }
        let timer = self.timer ?? DispatchSource.makeTimerSource(queue: sweep.queue)
        if let interval = sweep.interval {
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: sweep.leeway)
        } else {
            timer.schedule(deadline: .now() + max(0.001, expires - now), leeway: sweep.leeway)
        }
        guard self.timer == nil else { return }
        timer.setEventHandler { [weak self] in self?.removeExpired() }
        timer.resume()
        self.timer = timer
    }

    private func remove(_ key: Key) {
        if let index = entries.index(forKey: key) { remove(at: index) }
    }

    @inlinable
    func remove(at index: Dictionary<Key, Entry>.Index) {
        let (key, entry) = entries.remove(at: index)
        cost &-= entry.cost
        removed.append((key, entry))
    }
}

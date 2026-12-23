import Foundation

public final class UniqueGiftImageCache<Key: Hashable, Image> {
    struct Entry {
        var image: Image?
        let cost: Int
        var lastUse: UInt64
        var lastUseTime: TimeInterval
    }

    private let costLimit: Int
    private let idleTimeout: TimeInterval
    private let unusedIdleTimeout: TimeInterval
    private let weakly: ((Image) -> () -> Image?)?
    private let sweepInterval: TimeInterval
    private let sweepQueue: DispatchQueue
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var cost = 0
    private var order: UInt64 = 0
    private var sweepTimer: DispatchSourceTimer?

    public convenience init(costLimit: Int, idleTimeout: TimeInterval = .infinity, sweepInterval: TimeInterval = 60.0, queue: DispatchQueue = .main, clock: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }) {
        self.init(costLimit: costLimit, idleTimeout: idleTimeout, unusedIdleTimeout: .infinity, sweepInterval: sweepInterval, queue: queue, clock: clock, weakly: nil)
    }

    public convenience init(costLimit: Int, idleTimeout: TimeInterval, unusedIdleTimeout: TimeInterval, sweepInterval: TimeInterval = 60.0, queue: DispatchQueue = .main, clock: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }) where Image: AnyObject {
        self.init(costLimit: costLimit, idleTimeout: idleTimeout, unusedIdleTimeout: unusedIdleTimeout, sweepInterval: sweepInterval, queue: queue, clock: clock, weakly: { image in
            { [weak image] in image }
        })
    }

    private init(costLimit: Int, idleTimeout: TimeInterval, unusedIdleTimeout: TimeInterval, sweepInterval: TimeInterval, queue: DispatchQueue, clock: @escaping () -> TimeInterval, weakly: ((Image) -> () -> Image?)?) {
        self.costLimit = costLimit
        self.idleTimeout = idleTimeout
        self.unusedIdleTimeout = min(unusedIdleTimeout, idleTimeout)
        self.sweepInterval = sweepInterval
        self.sweepQueue = queue
        self.clock = clock
        self.weakly = weakly
    }

    deinit {
        self.sweepTimer?.cancel()
    }

    public var totalCost: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cost
    }

    var isSweeping: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.sweepTimer != nil
    }

    public func cachedImage(for key: Key) -> Image? {
        let now = self.clock()
        self.lock.lock()
        defer { self.lock.unlock() }
        guard var entry = self.entries[key] else {
            return nil
        }
        self.order += 1
        entry.lastUse = self.order
        entry.lastUseTime = now
        self.entries[key] = entry
        return entry.image
    }

    public func store(_ image: Image, for key: Key, cost: Int, replacing placeholder: Key? = nil) {
        precondition(cost >= 0)
        let now = self.clock()
        var released: [Image?] = []
        self.lock.lock()
        if let previous = self.entries.removeValue(forKey: key) {
            self.cost -= previous.cost
            released.append(previous.image)
        }
        if let placeholder = placeholder, let previous = self.entries.removeValue(forKey: placeholder) {
            self.cost -= previous.cost
            released.append(previous.image)
        }
        let remaining = cost > self.costLimit ? -1 : self.costLimit - cost
        while self.cost > remaining, let oldest = self.entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            self.entries.removeValue(forKey: oldest.key)
            self.cost -= oldest.value.cost
            released.append(oldest.value.image)
        }
        self.order += 1
        self.entries[key] = Entry(image: image, cost: cost, lastUse: self.order, lastUseTime: now)
        self.cost += cost
        self.startSweepTimerIfNeeded()
        self.lock.unlock()
        withExtendedLifetime(released) {}
    }

    public func removeAll() {
        self.lock.lock()
        let released = self.entries
        self.entries.removeAll()
        self.cost = 0
        self.stopSweepTimer()
        self.lock.unlock()
        withExtendedLifetime(released) {}
    }

    func sweepIdleEntries(now: TimeInterval? = nil) {
        let now = now ?? self.clock()
        var released: [Image?] = []
        self.lock.lock()
        for key in Array(self.entries.keys) {
            guard let lastUseTime = self.entries[key]?.lastUseTime else {
                continue
            }
            let idle = now - lastUseTime
            guard idle >= self.idleTimeout || (idle >= self.unusedIdleTimeout && !self.isHeldElsewhere(key)) else {
                continue
            }
            if let entry = self.entries.removeValue(forKey: key) {
                self.cost -= entry.cost
                released.append(entry.image)
            }
        }
        if self.entries.isEmpty {
            self.stopSweepTimer()
        }
        self.lock.unlock()
        withExtendedLifetime(released) {}
    }

    private func isHeldElsewhere(_ key: Key) -> Bool {
        guard let weakly = self.weakly, let reference = self.entries[key]?.image.map(weakly) else { return true }
        self.entries[key]?.image = nil
        self.entries[key]?.image = reference()
        return self.entries[key]?.image != nil
    }

    private func startSweepTimerIfNeeded() {
        guard self.sweepTimer == nil, self.unusedIdleTimeout.isFinite, self.sweepInterval.isFinite, self.sweepInterval > 0 else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: self.sweepQueue)
        timer.schedule(deadline: .now() + self.sweepInterval, repeating: self.sweepInterval, leeway: .milliseconds(Int(min(5000, self.sweepInterval * 100.0))))
        timer.setEventHandler { [weak self] in
            self?.sweepIdleEntries()
        }
        timer.resume()
        self.sweepTimer = timer
    }

    private func stopSweepTimer() {
        self.sweepTimer?.cancel()
        self.sweepTimer = nil
    }
}

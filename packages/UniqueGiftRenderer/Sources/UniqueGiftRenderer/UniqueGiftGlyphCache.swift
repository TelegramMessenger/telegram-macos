import Foundation

public final class UniqueGiftGlyphCache {
    private struct Entry {
        let glyph: UniqueGiftGlyph
        var lastUse: CFAbsoluteTime
        var order: Int
    }

    public let capacity: Int
    public let idleTimeout: TimeInterval
    private let sweepInterval: TimeInterval
    private let clock: () -> CFAbsoluteTime
    private let queue: DispatchQueue
    private var entries: [Int64: Entry] = [:]
    private var order: Int = 0
    private var sweepTimer: DispatchSourceTimer?

    public init(capacity: Int, idleTimeout: TimeInterval, sweepInterval: TimeInterval = 60.0, queue: DispatchQueue = .main, clock: @escaping () -> CFAbsoluteTime = CFAbsoluteTimeGetCurrent) {
        self.capacity = capacity
        self.idleTimeout = idleTimeout
        self.sweepInterval = sweepInterval
        self.queue = queue
        self.clock = clock
    }

    deinit {
        self.sweepTimer?.cancel()
    }

    public func glyph(for id: Int64) -> UniqueGiftGlyph? {
        guard let entry = self.entries[id] else {
            return nil
        }
        self.order += 1
        self.entries[id]?.lastUse = self.clock()
        self.entries[id]?.order = self.order
        return entry.glyph
    }

    public func set(_ glyph: UniqueGiftGlyph, for id: Int64) {
        self.order += 1
        self.entries[id] = Entry(glyph: glyph, lastUse: self.clock(), order: self.order)
        while self.entries.count > self.capacity, let oldest = self.entries.min(by: { $0.value.order < $1.value.order })?.key {
            self.entries.removeValue(forKey: oldest)
        }
        self.startSweepTimerIfNeeded()
    }

    public func removeAll() {
        self.entries.removeAll()
        self.stopSweepTimer()
    }

    public var count: Int {
        return self.entries.count
    }

    public var byteCost: Int {
        return self.entries.values.reduce(0, { $0 + $1.glyph.byteCost })
    }

    var isSweeping: Bool {
        return self.sweepTimer != nil
    }

    func sweep() {
        let now = self.clock()
        for (id, entry) in self.entries where now - entry.lastUse >= self.idleTimeout {
            self.entries.removeValue(forKey: id)
        }
        if self.entries.isEmpty {
            self.stopSweepTimer()
        }
    }

    private func startSweepTimerIfNeeded() {
        guard self.sweepTimer == nil, self.idleTimeout.isFinite else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: self.queue)
        timer.schedule(deadline: .now() + self.sweepInterval, repeating: self.sweepInterval, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            self?.sweep()
        }
        self.sweepTimer = timer
        timer.resume()
    }

    private func stopSweepTimer() {
        self.sweepTimer?.cancel()
        self.sweepTimer = nil
    }
}

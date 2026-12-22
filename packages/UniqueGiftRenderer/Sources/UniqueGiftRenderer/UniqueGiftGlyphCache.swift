import Foundation

public final class UniqueGiftGlyphStore<Glyph> {
    public let capacity: Int
    public let idleTimeout: TimeInterval
    private let storage: UniqueGiftImageCache<Int64, Glyph>

    public init(capacity: Int, idleTimeout: TimeInterval, sweepInterval: TimeInterval = 60.0, queue: DispatchQueue = .main, clock: @escaping () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }) {
        self.capacity = capacity
        self.idleTimeout = idleTimeout
        self.storage = UniqueGiftImageCache(costLimit: capacity, idleTimeout: idleTimeout, sweepInterval: sweepInterval, queue: queue, clock: clock)
    }

    public func glyph(for id: Int64) -> Glyph? {
        return self.storage.cachedImage(for: id)
    }

    public func set(_ glyph: Glyph, for id: Int64) {
        guard self.capacity > 0 else { return }
        self.storage.store(glyph, for: id, cost: 1)
    }

    public func removeAll() {
        self.storage.removeAll()
    }

    var count: Int {
        return self.storage.totalCost
    }

    var isSweeping: Bool {
        return self.storage.isSweeping
    }

    func sweep() {
        self.storage.sweepIdleEntries()
    }
}

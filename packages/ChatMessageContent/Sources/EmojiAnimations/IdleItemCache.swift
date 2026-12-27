import Foundation
import PlatformServices

typealias IdleItemCache<Value> = MemoryCache<String, Value>
typealias DicePayloadCache = MemoryCache<String, Data>

extension MemoryCache where Key == String {
    convenience init(capacity: Int, idleTimeout: TimeInterval, sweepInterval: TimeInterval = 15, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.init(maximumCount: capacity, idleTimeout: idleTimeout, sweepInterval: sweepInterval, sweepLeeway: .seconds(5), clock: clock)
    }

    func values<S: Sequence>(forKeys keys: S) -> [String: Value] where S.Element == String {
        var found: [String: Value] = [:]
        for key in keys { found[key] = value(forKey: key) }
        return found
    }

    func set(_ values: [String: Value], ifGeneration expected: UInt64? = nil) {
        for (key, value) in values { insert(value, forKey: key, ifGeneration: expected) }
    }
}

extension MemoryCache where Key == String, Value == Data {
    convenience init(sweepInterval: TimeInterval = 5, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.init(maximumCost: 4 * 1024 * 1024, maximumCount: 256, idleTimeout: 60, sweepInterval: sweepInterval, clock: clock)
    }

    func value(forKey key: String, load: () -> Data?) -> Data? {
        let generation = generation
        if let cached = value(forKey: key) { return cached }
        guard let data = load() else { return nil }
        if !data.isEmpty { insert(data, forKey: key, cost: data.count, ifGeneration: generation) }
        return data
    }
}

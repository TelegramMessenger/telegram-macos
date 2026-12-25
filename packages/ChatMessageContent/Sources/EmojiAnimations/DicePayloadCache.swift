import Foundation

typealias DicePayloadCache = IdleItemCache<Data>

extension IdleItemCache where Value == Data {
    convenience init(byteLimit: Int = 4 * 1024 * 1024, idleTimeout: TimeInterval = 60, sweepInterval: TimeInterval = 5, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.init(capacity: 256, idleTimeout: idleTimeout, sweepInterval: sweepInterval,
                  timerLeeway: .nanoseconds(0), byteLimit: byteLimit, byteSize: \.count, clock: clock)
    }

    func cachedValue(forKey key: String) -> Data? {
        lookupAfterSweep(forKey: key).value
    }

    func value(forKey key: String, load: () -> Data?) -> Data? {
        let (cached, generation) = lookupAfterSweep(forKey: key)
        if let cached { return cached }
        guard let data = load() else { return nil }
        if !data.isEmpty, data.count <= byteLimit {
            set([key: data], ifGeneration: generation)
        }
        return data
    }
}

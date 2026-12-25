import Foundation

public struct RemoteAnimationsDownloadQueue {
    public init() {}

    public private(set) var pending: [String] = []
    private var failures: [String: (count: Int, at: Double)] = [:]

    private static func backoff(_ count: Int) -> Double {
        return min(600.0, 15.0 * pow(2.0, Double(max(0, count - 1))))
    }

    public mutating func request(_ names: [String], urgent: Bool) {
        if urgent {
            self.pending.removeAll(where: { names.contains($0) })
            self.pending.insert(contentsOf: names, at: 0)
        } else {
            for name in names where !self.pending.contains(name) {
                self.pending.append(name)
            }
        }
    }

    public mutating func takeAll(where isReady: (String) -> Bool) -> [String] {
        let ready = self.pending.filter(isReady)
        self.pending.removeAll(where: { ready.contains($0) })
        return ready
    }

    public func nextIndex(at now: Double) -> Int? {
        return self.pending.firstIndex(where: { name in
            guard let failure = self.failures[name] else {
                return true
            }
            return now - failure.at >= Self.backoff(failure.count)
        })
    }

    public func retryDelay(at now: Double) -> Double? {
        return self.pending.compactMap { name -> Double? in
            guard let failure = self.failures[name] else {
                return nil
            }
            return failure.at + Self.backoff(failure.count) - now
        }.min().map { max(1.0, $0) }
    }

    public mutating func start(at index: Int) -> String {
        return self.pending.remove(at: index)
    }

    public mutating func succeed(_ name: String) {
        self.failures.removeValue(forKey: name)
    }

    public mutating func fail(_ names: [String], at now: Double) {
        for name in names {
            let count = (self.failures[name]?.count ?? 0) + 1
            self.failures[name] = (count, now)
            if !self.pending.contains(name) {
                self.pending.append(name)
            }
        }
    }

    public mutating func forgetFailures() {
        self.failures.removeAll()
    }
}

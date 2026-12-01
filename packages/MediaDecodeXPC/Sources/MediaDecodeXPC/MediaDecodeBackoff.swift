import Foundation

public struct MediaDecodeBackoff {
    public let initial: TimeInterval
    public let maximum: TimeInterval
    public private(set) var attempt = 0

    public init(initial: TimeInterval, maximum: TimeInterval) {
        self.initial = max(0, initial)
        self.maximum = max(self.initial, maximum)
    }

    public static func delay(attempt: Int, initial: TimeInterval, maximum: TimeInterval, jitter: Double) -> TimeInterval {
        let base = min(maximum, initial * pow(2, Double(min(max(0, attempt), 30))))
        return base * (0.75 + 0.5 * min(1, max(0, jitter)))
    }

    public mutating func next(jitter: Double = Double.random(in: 0 ... 1)) -> TimeInterval {
        let value = Self.delay(attempt: attempt, initial: initial, maximum: maximum, jitter: jitter)
        attempt += 1
        return value
    }

    public mutating func reset() {
        attempt = 0
    }
}

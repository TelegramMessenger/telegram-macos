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

final class MediaDecodeRetry {
    private var backoff: MediaDecodeBackoff
    private var token: UInt64 = 0
    private(set) var work: DispatchWorkItem?

    init(initial: TimeInterval) {
        backoff = MediaDecodeBackoff(initial: initial, maximum: 0.032)
    }

    func reset() { backoff.reset() }

    func invalidate() -> DispatchWorkItem? {
        token &+= 1
        let previous = work
        work = nil
        return previous
    }

    func scheduleAndUnlock<Owner: AnyObject>(_ owner: Owner, lock: NSLock, pump: @escaping (Owner) -> Void) {
        let delay = backoff.next()
        let previous = invalidate()
        let current = token
        let work = DispatchWorkItem { [weak self, weak owner] in
            guard let self, let owner else { return }
            lock.lock()
            guard self.token == current else { lock.unlock(); return }
            self.work = nil
            lock.unlock()
            pump(owner)
        }
        self.work = work
        lock.unlock()
        previous?.cancel()
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay, execute: work)
    }
}

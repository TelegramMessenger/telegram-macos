import Foundation

public final class PortableMediaClock: PlatformMediaClock {
    private let now: () -> Double
    private let lock = NSLock()
    private var speed = 0.0
    private var anchorSeconds = 0.0
    private var anchorTime: Double
    private var reached = 0.0
    private var limit: Double?
    private var isStalled = false

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        anchorTime = now()
    }

    public var nativeClock: AnyObject { self }
    public var seconds: Double { lock.withLock { current() } }
    public var rate: Double { lock.withLock { isStalled ? 0 : speed } }
    public var requestedRate: Double { lock.withLock { speed } }
    var estimate: Double { lock.withLock { running() } }

    public func setRate(_ rate: Double) -> Bool { change(rate: rate, at: nil) }
    public func setTime(_ seconds: Double) { _ = change(rate: nil, at: seconds) }
    public func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool { change(rate: rate, at: seconds) }

    func change(rate: Double?, at seconds: Double?) -> Bool {
        lock.withLock {
            if let seconds, seconds.isFinite {
                (reached, limit, isStalled) = (seconds, nil, false)
                anchor(seconds)
            } else {
                anchor(current())
            }
            guard let rate, rate.isFinite else { return false }
            speed = max(0, rate)
            return true
        }
    }

    func follow(_ position: Double, until end: Double) {
        lock.withLock {
            anchor(position)
            (limit, isStalled) = (end, false)
        }
    }

    func correct(by difference: Double, until end: Double) {
        lock.withLock {
            anchor(running() + difference)
            (limit, isStalled) = (end, false)
        }
    }

    func hold() {
        lock.withLock {
            let value = current()
            anchor(value)
            (limit, isStalled) = (value, true)
        }
    }

    func stall() {
        lock.withLock { isStalled = true }
    }

    func release() {
        lock.withLock {
            anchor(current())
            (limit, isStalled) = (nil, false)
        }
    }

    private func anchor(_ seconds: Double) {
        anchorSeconds = seconds
        anchorTime = now()
    }

    private func running() -> Double {
        anchorSeconds + (now() - anchorTime) * speed
    }

    private func current() -> Double {
        let value = running()
        reached = max(reached, limit.map { min(value, $0) } ?? value)
        return reached
    }
}

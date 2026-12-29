import Foundation

public final class PortableMediaClock: PlatformMediaClock {
    private let now: () -> Double
    private let lock = NSLock()
    private let observers = PlatformObserverRegistry<() -> Void>()
    private var speed = 0.0
    private var anchorSeconds = 0.0
    private var anchorTime: Double
    private var reached = 0.0
    private var limit = Double.infinity

    public init(now: @escaping () -> Double = { PlatformClock.now }) {
        self.now = now
        anchorTime = now()
    }

    public var nativeClock: AnyObject { self }
    public var seconds: Double { lock.withLock { current() } }
    public var rate: Double { lock.withLock { limit.isFinite && current() >= limit ? 0 : speed } }
    public var requestedRate: Double { lock.withLock { speed } }

    public func observe(_ changed: @escaping () -> Void) -> PlatformObservation? { observers.register(changed) }
    public func setRate(_ rate: Double) -> Bool { apply(rate: rate, at: nil) }
    public func setTime(_ seconds: Double) { _ = apply(rate: nil, at: seconds) }
    public func setRate(_ rate: Double, anchoredAt seconds: Double) -> Bool { apply(rate: rate, at: seconds) }

    private func apply(rate: Double?, at seconds: Double?) -> Bool {
        defer { notifyObservers() }
        return change(rate: rate, at: seconds)
    }

    func notifyObservers() {
        observers.deliver(observers.lock.withLock { observers.entries.keys.sorted() }) { $0() }
    }

    func change(rate: Double?, at seconds: Double?) -> Bool {
        lock.withLock {
            if let seconds, seconds.isFinite {
                (reached, limit) = (seconds, .infinity)
                anchor(seconds)
            } else {
                anchor(current())
            }
            guard let rate, rate.isFinite else { return false }
            speed = max(0, rate)
            return true
        }
    }

    func follow(until end: Double, position: (Double) -> Double?) -> Bool {
        lock.withLock {
            let estimate = running()
            let resumed = end > limit && max(reached, estimate) >= limit
            guard let position = position(estimate) else { return false }
            anchor(position)
            limit = end
            return resumed
        }
    }

    func setHeld(_ held: Bool) {
        lock.withLock {
            let value = current()
            anchor(value)
            limit = held ? value : .infinity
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
        reached = max(reached, min(running(), limit))
        return reached
    }
}

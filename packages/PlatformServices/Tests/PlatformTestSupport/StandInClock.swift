import Foundation
import PlatformServices

public final class StandInClock {
    public struct Timer {
        public let id: Int, delay: Double, at: Double, action: () -> Void
    }

    public private(set) var timers: [Timer] = [], started = 0
    public var now: Double {
        get { lock.withLock { time } }
        set { lock.withLock { time = newValue } }
    }
    private let lock = NSLock()
    private var time: Double
    public var delays: [Double] { timers.map(\.delay) }

    public init(now: Double = 0) { time = now }

    public func schedule(_ delay: Double, _ action: @escaping () -> Void) -> PlatformObservation {
        started += 1
        let id = started
        timers.append(Timer(id: id, delay: delay, at: now + delay, action: action))
        return PlatformBlockObservation { [weak self] in self?.timers.removeAll { $0.id == id } }
    }

    public func take(_ delay: Double) -> (() -> Void)? { timers.firstIndex { $0.delay == delay }.map { timers.remove(at: $0).action } }

    public func run(_ seconds: Double) {
        let end = now + seconds
        while let next = timers.min(by: { ($0.at, $0.id) < ($1.at, $1.id) }), next.at <= end + 1e-9 {
            timers.removeAll { $0.id == next.id }
            now = max(now, next.at)
            next.action()
        }
        now = end
    }
}

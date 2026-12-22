public final class GIFLoopClock {
    public private(set) var ended = false
    private let duration: Double
    private var elapsed: Bool
    private var detach: (() -> Void)?
    private var stopped = false

    public init(duration: Double) {
        self.duration = duration
        elapsed = !duration.isFinite || duration <= 0
    }

    public var needsTimer: Bool { !stopped && !elapsed && detach == nil }

    public func install(attach: () -> Bool, arm: () -> Bool, remove: @escaping () -> Void) -> Bool {
        guard needsTimer, attach() else { return false }
        guard arm() else {
            remove()
            return false
        }
        detach = remove
        return true
    }

    public func nextCheck(position: Double, rate: Double) -> Double? {
        guard needsTimer else { return nil }
        guard position.isFinite else { return 0.25 }
        if position >= duration {
            elapsed = true
            return nil
        }
        guard rate.isFinite, rate > 0 else { return 0.25 }
        return min(0.25, max(0.005, (duration - position) / rate))
    }

    public func timerFired() {
        if !stopped && detach != nil { elapsed = true }
    }

    public func finishDecoding() { ended = true }

    public var readyToLoop: Bool { !stopped && ended && elapsed }

    public func stop() {
        stopped = true
        let remove = detach
        detach = nil
        remove?()
    }
}

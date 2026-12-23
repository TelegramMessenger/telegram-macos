import Foundation

public final class GIFPlaybackClock {
    private let now: () -> Double
    private var last: Double?
    private var elapsed = 0.0

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    public func resume() {
        if last == nil { last = now() }
    }

    public func pause() {
        advance()
        last = nil
    }

    public var seconds: Double {
        advance()
        return elapsed
    }

    private func advance() {
        guard let last else { return }
        let current = now()
        guard current.isFinite, !last.isFinite || current >= last else { return }
        self.last = current
        let next = elapsed + (current - last)
        if next.isFinite { elapsed = next }
    }
}

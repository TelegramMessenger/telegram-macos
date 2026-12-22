import Foundation
import PlatformServices

public final class WindowsIdleTime {
    private static let readingSkew: UInt32 = 60_000

    private let lastInput: () -> UInt32?
    private let ticks: () -> UInt64
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var ownInput: TimeInterval
    private var known: (reading: UInt32, tick: UInt64)?

    public init(lastInput: @escaping () -> UInt32?, ticks: @escaping () -> UInt64, clock: @escaping () -> TimeInterval = { PlatformClock.now }) {
        self.lastInput = lastInput
        self.ticks = ticks
        self.clock = clock
        ownInput = clock()
    }

    public var current: TimeInterval {
        lock.withLock {
            guard let milliseconds = systemIdleMilliseconds() else { return max(0, clock() - ownInput) }
            return TimeInterval(milliseconds) / 1000
        }
    }

    public func inputReceived() {
        lock.withLock { ownInput = clock() }
    }

    private func systemIdleMilliseconds() -> UInt64? {
        guard let reading = lastInput() else { return nil }
        let now = ticks()
        if let known = known, known.reading == reading, known.tick <= now { return now - known.tick }
        let low = UInt32(truncatingIfNeeded: now)
        let elapsed = reading &- low < Self.readingSkew ? 0 : UInt64(low &- reading)
        guard elapsed <= now else { return nil }
        known = (reading, now - elapsed)
        return elapsed
    }
}

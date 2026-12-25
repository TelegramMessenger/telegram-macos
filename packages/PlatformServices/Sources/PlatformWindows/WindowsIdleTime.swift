import Foundation
import PlatformServices

public final class WindowsIdleTime {
    private static let readingSkew: UInt32 = 60_000

    private let lastInput: () -> UInt32?
    private let ticks: () -> UInt64
    private let clock: DesktopIdleClock
    private var known: (reading: UInt32, tick: UInt64)?

    public init(lastInput: @escaping () -> UInt32?, ticks: @escaping () -> UInt64, clock: @escaping () -> TimeInterval = { PlatformClock.now }) {
        (self.lastInput, self.ticks, self.clock) = (lastInput, ticks, DesktopIdleClock(clock: clock))
    }

    public var current: TimeInterval { clock.secondsLocked { systemIdleMilliseconds() } }
    public func inputReceived() { clock.inputReceived() }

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

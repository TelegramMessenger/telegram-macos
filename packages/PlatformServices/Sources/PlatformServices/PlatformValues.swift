import Foundation

public enum PlatformClock {
    #if os(Windows)
    public static var now: TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
    #else
    public static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    #endif

    #if canImport(Darwin)
    public static var nowWithSleep: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
    #else
    private static let start = ContinuousClock.now
    public static var nowWithSleep: TimeInterval { (ContinuousClock.now - start) / .seconds(1) }
    #endif
}

public enum PlatformCurve: String { case linear, easeIn, easeOut, easeInOut, spring }

public struct PlatformCorners: OptionSet, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let topLeft = PlatformCorners(rawValue: 1)
    public static let topRight = PlatformCorners(rawValue: 1 << 1)
    public static let bottomLeft = PlatformCorners(rawValue: 1 << 2)
    public static let bottomRight = PlatformCorners(rawValue: 1 << 3)
    public static let top: PlatformCorners = [.topLeft, .topRight]
    public static let bottom: PlatformCorners = [.bottomLeft, .bottomRight]
    public static let all: PlatformCorners = [.top, .bottom]
}

package final class DesktopIdleClock {
    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var ownInput: TimeInterval

    package init(clock: @escaping () -> TimeInterval) { (now, ownInput) = (clock, clock()) }
    package func inputReceived() { lock.withLock { ownInput = now() } }
    package func seconds(from milliseconds: UInt64?) -> TimeInterval { milliseconds.map { TimeInterval($0) / 1000 } ?? lock.withLock { max(0, now() - ownInput) } }
    package func secondsLocked(_ read: () -> UInt64?) -> TimeInterval { lock.withLock { read().map { TimeInterval($0) / 1000 } ?? max(0, now() - ownInput) } }
}

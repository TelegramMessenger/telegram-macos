import Foundation
import PlatformServices

public protocol LinuxIdleTimeHost: DesktopInputHost {
    var idle: LinuxIdleTime { get }
}

public extension LinuxIdleTimeHost {
    var idleTime: TimeInterval { idle.current }
}

public final class LinuxIdleTime {
    private let mutter: () -> UInt64?
    private let screenSaver: () -> UInt32?
    private let clock: DesktopIdleClock

    public init(isWaylandSession: Bool, mutter: @escaping () -> UInt64?, screenSaver: @escaping () -> UInt32?, clock: @escaping () -> TimeInterval = { PlatformClock.now }) {
        (self.mutter, self.screenSaver, self.clock) = (mutter, isWaylandSession ? { nil } : screenSaver, DesktopIdleClock(clock: clock))
    }

    public var current: TimeInterval { clock.seconds(from: mutter() ?? screenSaver().map(UInt64.init)) }
    public func inputReceived() { clock.inputReceived() }
}

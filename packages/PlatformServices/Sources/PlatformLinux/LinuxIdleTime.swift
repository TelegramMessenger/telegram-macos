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
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var ownInput: TimeInterval

    public init(isWaylandSession: Bool, mutter: @escaping () -> UInt64?, screenSaver: @escaping () -> UInt32?, clock: @escaping () -> TimeInterval = { PlatformClock.now }) {
        self.mutter = mutter
        self.screenSaver = isWaylandSession ? { nil } : screenSaver
        self.clock = clock
        ownInput = clock()
    }

    public var current: TimeInterval {
        if let milliseconds = mutter() ?? screenSaver().map(UInt64.init) {
            return TimeInterval(milliseconds) / 1000
        }
        return lock.withLock { max(0, clock() - ownInput) }
    }

    public func inputReceived() {
        lock.withLock { ownInput = clock() }
    }
}

import Foundation
import PlatformServices

public protocol LinuxWindowWatchHost: LinuxApplicationHost, DesktopWindowWatchHost {
    func windowWatch(for window: AnyObject) -> LinuxWindowWatch?
}

public extension LinuxWindowWatchHost {
    func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching? { windowWatch(for: window) }
}

public extension DesktopWindowStateSnapshot where Scale == Double {
    var mapped: Bool { shown }

    init(focused: Bool, mapped: Bool, minimized: Bool = false, occluded: Bool = false, scale: Double = 1) {
        self.init(focused: focused, shown: mapped, minimized: minimized, occluded: occluded, scale: scale.isFinite && scale > 0 ? scale : 1)
    }
}

public final class LinuxWindowWatch: DesktopWindowWatch<Double> {
    public init(_ initial: Snapshot = Snapshot(focused: false, mapped: false), detach: (() -> Void)? = nil) {
        super.init(initial: initial, detach: detach)
    }
}

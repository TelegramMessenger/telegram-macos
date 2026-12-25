import Foundation
import PlatformServices

public protocol LinuxWindowWatchHost: LinuxApplicationHost, DesktopWindowWatchHost {
    func windowWatch(for window: AnyObject) -> LinuxWindowWatch?
}

public extension LinuxWindowWatchHost {
    func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching? { windowWatch(for: window) }
}

public final class LinuxWindowWatch: DesktopWindowWatch<Double> {
    public struct Snapshot: Equatable {
        let raw: DesktopWindowStateSnapshot<Double>

        public var focused: Bool { raw.focused }
        public var mapped: Bool { raw.shown }
        public var minimized: Bool { raw.minimized }
        public var occluded: Bool { raw.occluded }
        public var scale: Double { raw.scale }
        public var state: PlatformWindowState { raw.state }

        public init(focused: Bool, mapped: Bool, minimized: Bool = false, occluded: Bool = false, scale: Double = 1.0) {
            let validScale = scale.isFinite && scale > 0 ? scale : 1.0
            raw = DesktopWindowStateSnapshot(focused: focused, shown: mapped, minimized: minimized, occluded: occluded, scale: validScale)
        }
    }

    public init(_ initial: Snapshot = Snapshot(focused: false, mapped: false), detach: (() -> Void)? = nil) {
        super.init(initial: initial.raw, detach: detach)
    }

    public func update(_ snapshot: Snapshot) { commit(snapshot.raw) }
}

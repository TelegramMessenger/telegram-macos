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

    public enum LifecycleEvent: Equatable {
        case focus(Bool)
        case map(focused: Bool)
        case unmap
        case minimize(Bool, focused: Bool)
        case occlude(Bool)
        case scale(Double)
        case close
    }

    public init(_ initial: Snapshot = Snapshot(focused: false, mapped: false), detach: (() -> Void)? = nil) {
        super.init(initial: initial.raw, detach: detach)
    }

    public func update(_ snapshot: Snapshot) { commit(snapshot.raw) }

    public func apply(_ event: LifecycleEvent) {
        guard !isClosed else { return }
        let base = latestSnapshot
        switch event {
        case let .focus(isFocused):
            update(Snapshot(focused: isFocused, mapped: base.shown, minimized: base.minimized, occluded: base.occluded, scale: base.scale))
        case let .map(focused):
            update(Snapshot(focused: focused, mapped: true, minimized: false, occluded: base.occluded, scale: base.scale))
        case .unmap:
            update(Snapshot(focused: false, mapped: false, minimized: base.minimized, occluded: base.occluded, scale: base.scale))
        case let .minimize(minimized, focused):
            update(Snapshot(focused: minimized ? false : focused, mapped: base.shown, minimized: minimized, occluded: base.occluded, scale: base.scale))
        case let .occlude(occluded):
            update(Snapshot(focused: base.focused, mapped: base.shown, minimized: base.minimized, occluded: occluded, scale: base.scale))
        case let .scale(scale):
            guard scale.isFinite && scale > 0 else { return }
            update(Snapshot(focused: base.focused, mapped: base.shown, minimized: base.minimized, occluded: base.occluded, scale: scale))
        case .close:
            close()
        }
    }
}

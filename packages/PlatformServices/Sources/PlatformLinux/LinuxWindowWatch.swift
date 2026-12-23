import Foundation
import PlatformServices

public protocol LinuxWindowWatchHost: LinuxApplicationHost {
    func windowWatch(for window: AnyObject) -> LinuxWindowWatch?
}

public extension LinuxWindowWatchHost {
    func windowState(_ window: AnyObject) -> PlatformWindowState {
        windowWatch(for: window)?.state ?? PlatformWindowState()
    }

    func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        windowWatch(for: window)?.observe(events, handler) ?? PlatformBlockObservation {}
    }
}

public struct LinuxWindowSnapshot: DesktopWindowSnapshot {
    public let focused: Bool
    public let mapped: Bool
    public let minimized: Bool
    public let occluded: Bool
    public let scale: Double
    public let state: PlatformWindowState

    public init(focused: Bool, mapped: Bool, minimized: Bool = false, occluded: Bool = false, scale: Double = 1.0) {
        let validScale = scale.isFinite && scale > 0 ? scale : 1.0
        self.focused = focused
        self.mapped = mapped
        self.minimized = minimized
        self.occluded = occluded
        self.scale = validScale
        state = PlatformWindowState(
            isKey: focused && mapped && !minimized,
            isVisible: mapped && !minimized && !occluded,
            isMinimized: minimized,
            isOrderedIn: mapped
        )
    }
}

public final class LinuxWindowWatch: DesktopWindowWatch<LinuxWindowSnapshot> {
    public typealias Snapshot = LinuxWindowSnapshot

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
        super.init(initial)
        if let detach { attach(PlatformBlockObservation(detach)) }
    }

    public func apply(_ event: LifecycleEvent) {
        let base = latest
        switch event {
        case let .focus(isFocused):
            update(Snapshot(focused: isFocused, mapped: base.mapped, minimized: base.minimized, occluded: base.occluded, scale: base.scale))
        case let .map(focused):
            update(Snapshot(focused: focused, mapped: true, minimized: false, occluded: base.occluded, scale: base.scale))
        case .unmap:
            update(Snapshot(focused: false, mapped: false, minimized: base.minimized, occluded: base.occluded, scale: base.scale))
        case let .minimize(minimized, focused):
            update(Snapshot(focused: minimized ? false : focused, mapped: base.mapped, minimized: minimized, occluded: base.occluded, scale: base.scale))
        case let .occlude(occluded):
            update(Snapshot(focused: base.focused, mapped: base.mapped, minimized: base.minimized, occluded: occluded, scale: base.scale))
        case let .scale(scale):
            guard scale.isFinite && scale > 0 else { return }
            update(Snapshot(focused: base.focused, mapped: base.mapped, minimized: base.minimized, occluded: base.occluded, scale: scale))
        case .close:
            close()
        }
    }
}

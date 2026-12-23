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

public final class LinuxWindowWatch {
    public struct Snapshot: Equatable {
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

    public enum LifecycleEvent: Equatable {
        case focus(Bool)
        case map(focused: Bool)
        case unmap
        case minimize(Bool, focused: Bool)
        case occlude(Bool)
        case scale(Double)
        case close
    }

    private struct Observer {
        let events: [PlatformWindowEvent]
        let handler: (PlatformWindowEvent) -> Void
    }

    private var current: Snapshot
    private var pending: Snapshot?
    private var delivering = false
    private var closed = false
    private var observers: [Int: Observer] = [:]
    private var nextID = 0
    private var native: PlatformObservation?

    public init(_ initial: Snapshot = Snapshot(focused: false, mapped: false), detach: (() -> Void)? = nil) {
        current = initial
        if let detach {
            native = PlatformBlockObservation(detach)
        }
    }

    deinit {
        native?.cancel()
        native = nil
    }

    public var state: PlatformWindowState {
        closed ? PlatformWindowState() : current.state
    }

    public var scale: Double {
        current.scale
    }

    public func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        guard !closed, !events.isEmpty else { return PlatformBlockObservation {} }
        nextID += 1
        let id = nextID
        observers[id] = Observer(events: events, handler: handler)
        return PlatformBlockObservation { [weak self] in
            _ = self?.observers.removeValue(forKey: id)
        }
    }

    public func update(_ snapshot: Snapshot) {
        guard !closed else { return }
        pending = snapshot
        drain()
    }

    public func apply(_ event: LifecycleEvent) {
        guard !closed else { return }
        let base = pending ?? current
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

    public func close() {
        guard !closed else { return }
        closed = true
        pending = nil
        native?.cancel()
        native = nil
        drain()
    }

    private func drain() {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while let next = pending {
            pending = nil
            let previous = current
            guard next != previous else { continue }
            current = next
            let ids = observers.keys.sorted()
            if previous.state.isKey != next.state.isKey { send(.focus, to: ids) }
            if previous.state.isMinimized != next.state.isMinimized { send(.minimization, to: ids) }
            if previous.state.isVisible != next.state.isVisible { send(.occlusion, to: ids) }
            if previous.scale != next.scale { send(.scale, to: ids) }
        }
        if closed {
            send(.close, to: observers.keys.sorted())
            var retired: [Int: Observer] = [:]
            swap(&observers, &retired)
        }
    }

    private func send(_ event: PlatformWindowEvent, to ids: [Int]) {
        for id in ids {
            if closed && event != .close { return }
            if let observer = observers[id], observer.events.contains(event) {
                observer.handler(event)
            }
        }
    }
}

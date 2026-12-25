import Dispatch
import Foundation

public struct DesktopWindowStateSnapshot<Scale: Equatable>: Equatable {
    public let focused: Bool
    public let shown: Bool
    public let minimized: Bool
    public let occluded: Bool
    public let scale: Scale
    public let state: PlatformWindowState

    public init(focused: Bool, shown: Bool, minimized: Bool = false, occluded: Bool = false, scale: Scale) {
        self.focused = focused
        self.shown = shown
        self.minimized = minimized
        self.occluded = occluded
        self.scale = scale
        state = PlatformWindowState(isKey: focused && shown && !minimized, isVisible: shown && !minimized && !occluded,
                                    isMinimized: minimized, isOrderedIn: shown)
    }
}

public protocol DesktopWindowWatching: AnyObject {
    var state: PlatformWindowState { get }
    func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation
}

public protocol DesktopWindowWatchHost: DesktopApplicationHost {
    func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching?
}

public extension DesktopWindowWatchHost {
    func windowState(_ window: AnyObject) -> PlatformWindowState {
        desktopWindowWatch(for: window)?.state ?? PlatformWindowState()
    }

    func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        desktopWindowWatch(for: window)?.observe(events, handler) ?? PlatformBlockObservation {}
    }
}

open class DesktopWindowWatch<Scale: Equatable>: DesktopWindowWatching {
    private typealias Observer = (events: [PlatformWindowEvent], handler: (PlatformWindowEvent) -> Void)

    private var current: DesktopWindowStateSnapshot<Scale>
    private var pending: DesktopWindowStateSnapshot<Scale>?
    private var delivering = false
    private var closed = false
    private var observers: [Int: Observer] = [:]
    private var nextID = 0
    private var native: PlatformObservation?
    public private(set) var lastFocus: UInt64 = 0

    public init(initial: DesktopWindowStateSnapshot<Scale>, detach: (() -> Void)? = nil) {
        current = initial
        if let detach { native = PlatformBlockObservation(detach) }
        noteFocus()
    }

    deinit {
        let detached = native
        native = nil
        detached?.cancel()
    }

    public var state: PlatformWindowState { closed ? PlatformWindowState() : current.state }
    public var scale: Scale { current.scale }
    public var latestSnapshot: DesktopWindowStateSnapshot<Scale> { pending ?? current }
    public var isClosed: Bool { closed }

    public final func keep(_ observation: PlatformObservation?) {
        if closed { observation?.cancel(); return }
        guard native !== observation else { return }
        let previous = native
        native = observation
        previous?.cancel()
    }

    public func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        guard !closed, !events.isEmpty else { return PlatformBlockObservation {} }
        nextID += 1
        let id = nextID
        observers[id] = (events, handler)
        return PlatformBlockObservation { [weak self] in _ = self?.observers.removeValue(forKey: id) }
    }

    public final func commit(_ snapshot: DesktopWindowStateSnapshot<Scale>) {
        guard !closed else { return }
        pending = snapshot
        drain()
    }

    open func willClose() {}

    public func close() {
        guard !closed else { return }
        closed = true
        willClose()
        pending = nil
        let detached = native
        native = nil
        detached?.cancel()
        drain()
    }

    private func noteFocus() {
        if current.state.isKey { lastFocus = DispatchTime.now().uptimeNanoseconds }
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
            if previous.state.isKey != next.state.isKey { noteFocus(); send(.focus, to: ids) }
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
            if let observer = observers[id], observer.events.contains(event) { observer.handler(event) }
        }
    }
}

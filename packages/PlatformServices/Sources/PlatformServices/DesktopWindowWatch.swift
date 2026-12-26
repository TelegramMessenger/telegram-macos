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
    public typealias Snapshot = DesktopWindowStateSnapshot<Scale>
    private var current: Snapshot
    private var pending: Snapshot?
    private let observers = PlatformWindowObservers()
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

    public var state: PlatformWindowState { isClosed ? PlatformWindowState() : current.state }
    public var scale: Scale { current.scale }
    public var latestSnapshot: Snapshot { pending ?? current }
    public var isClosed: Bool { observers.isClosed }

    public final func keep(_ observation: PlatformObservation?) {
        if isClosed { observation?.cancel(); return }
        guard native !== observation else { return }
        let previous = native
        native = observation
        previous?.cancel()
    }

    public func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        observers.add(events, handler)
    }

    public final func update(_ snapshot: Snapshot) { commit(snapshot) }

    public final func commit(_ snapshot: Snapshot) {
        guard !isClosed else { return }
        pending = snapshot
        observers.deliver(advance)
    }

    open func willClose() {}

    public func close() {
        guard !isClosed else { return }
        observers.close()
        willClose()
        pending = nil
        let detached = native
        native = nil
        detached?.cancel()
        observers.deliver(advance)
    }

    private func noteFocus() {
        if current.state.isKey { lastFocus = DispatchTime.now().uptimeNanoseconds }
    }

    private func advance() -> [PlatformWindowEvent]? {
        while let next = pending {
            pending = nil
            let previous = current
            guard next != previous else { continue }
            current = next
            if previous.state.isKey != next.state.isKey { noteFocus() }
            return next.state.events(since: previous.state) + (previous.scale == next.scale ? [] : [.scale])
        }
        return nil
    }
}

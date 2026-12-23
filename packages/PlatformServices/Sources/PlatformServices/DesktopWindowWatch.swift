import Foundation

public protocol DesktopWindowSnapshot: Equatable {
    var state: PlatformWindowState { get }
    var scale: Double { get }
}

open class DesktopWindowWatch<Snapshot: DesktopWindowSnapshot> {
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

    public init(_ initial: Snapshot) { current = initial }

    deinit { native?.cancel() }

    public func attach(_ observation: PlatformObservation) { native = observation }

    public var latest: Snapshot { pending ?? current }
    public var state: PlatformWindowState { closed ? PlatformWindowState() : current.state }
    public var scale: Double { current.scale }

    public func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        guard !closed, !events.isEmpty else { return PlatformBlockObservation {} }
        nextID += 1
        let id = nextID
        observers[id] = Observer(events: events, handler: handler)
        return PlatformBlockObservation { [weak self] in _ = self?.observers.removeValue(forKey: id) }
    }

    public func update(_ snapshot: Snapshot) {
        guard !closed else { return }
        pending = snapshot
        drain()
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
            if let observer = observers[id], observer.events.contains(event) { observer.handler(event) }
        }
    }
}

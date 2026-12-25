import Foundation

public final class PlatformWindowObservers {
    private struct Observer {
        let events: [PlatformWindowEvent]
        let handler: (PlatformWindowEvent) -> Void
    }

    private var observers: [Int: Observer] = [:]
    private var nextID = 0
    private var delivering = false
    public private(set) var isClosed = false

    public init() {}

    public func add(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        guard !isClosed, !events.isEmpty else { return PlatformBlockObservation {} }
        nextID += 1
        let id = nextID
        observers[id] = Observer(events: events, handler: handler)
        return PlatformBlockObservation { [weak self] in _ = self?.observers.removeValue(forKey: id) }
    }

    public func close() { isClosed = true }

    public func deliver(_ next: () -> [PlatformWindowEvent]?) {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while !isClosed, let events = next() {
            let ids = observers.keys.sorted()
            for event in events { send(event, to: ids) }
        }
        if isClosed {
            send(.close, to: observers.keys.sorted())
            var retired: [Int: Observer] = [:]
            swap(&observers, &retired)
        }
    }

    private func send(_ event: PlatformWindowEvent, to ids: [Int]) {
        for id in ids {
            if isClosed && event != .close { return }
            if let observer = observers[id], observer.events.contains(event) { observer.handler(event) }
        }
    }
}

public extension PlatformWindowState {
    func events(since previous: PlatformWindowState) -> [PlatformWindowEvent] {
        var events: [PlatformWindowEvent] = []
        if isKey != previous.isKey { events.append(.focus) }
        if isMinimized != previous.isMinimized { events.append(.minimization) }
        if isVisible != previous.isVisible { events.append(.occlusion) }
        return events
    }
}

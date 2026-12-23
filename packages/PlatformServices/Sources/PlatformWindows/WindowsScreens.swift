import Foundation
import PlatformServices

public protocol WindowsDisplaySource: AnyObject {
    func currentMonitors() -> [WindowsMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsScreens: PlatformScreens {
    private final class Delivery {}

    private let source: WindowsDisplaySource
    private let lock = NSLock()
    private var layout: WindowsDisplayLayout
    private var currentDelivery = Delivery()
    private var observers: [UInt64: () -> Void] = [:]
    private var nextObserverID: UInt64 = 1
    private var sourceObservation: PlatformObservation?

    public init(source: WindowsDisplaySource) {
        self.source = source
        self.layout = WindowsDisplayLayout([])
        self.sourceObservation = source.observeDisplayChanges { [weak self] in
            self?.refresh()
        }
        refresh()
    }

    deinit {
        sourceObservation?.cancel()
    }

    public var main: PlatformScreen? { all.first }

    public var all: [PlatformScreen] { lock.withLock { layout.screens } }

    public func currentLayout() -> WindowsDisplayLayout {
        lock.lock()
        defer { lock.unlock() }
        return layout
    }

    public func screen(for window: WindowsRect) -> PlatformScreen? {
        lock.lock()
        defer { lock.unlock() }
        return layout.screen(for: window)
    }

    public func frame(of window: WindowsRect) -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        return layout.frame(of: window)
    }

    public func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64
        lock.lock()
        id = nextObserverID
        nextObserverID &+= 1
        if nextObserverID == 0 { nextObserverID = 1 }
        observers[id] = handler
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeObserver(id: id)
        }
    }

    public func refresh() {
        let updated = WindowsDisplayLayout(source.currentMonitors())
        let (delivery, snapshot): (Delivery, [UInt64: () -> Void]) = lock.withLock {
            guard updated != layout else { return (currentDelivery, [:]) }
            layout = updated
            currentDelivery = Delivery()
            return (currentDelivery, observers)
        }
        for (id, handler) in snapshot {
            let (current, active) = lock.withLock { (currentDelivery === delivery, observers[id] != nil) }
            guard current else { return }
            if active { handler() }
        }
    }

    private func removeObserver(id: UInt64) {
        lock.lock()
        observers.removeValue(forKey: id)
        lock.unlock()
    }
}

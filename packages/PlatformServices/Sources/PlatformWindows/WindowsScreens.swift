import Foundation
import PlatformServices

public protocol WindowsDisplaySource: AnyObject {
    func currentMonitors() -> [WindowsMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsScreens: PlatformScreens {
    private let source: WindowsDisplaySource
    private let lock = NSLock()
    private var layout: WindowsDisplayLayout
    private var refreshGeneration: UInt64 = 0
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

    public var main: PlatformScreen? {
        lock.lock()
        defer { lock.unlock() }
        return layout.screens.first
    }

    public var all: [PlatformScreen] {
        lock.lock()
        defer { lock.unlock() }
        return layout.screens
    }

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
        let generation = lock.withLock {
            refreshGeneration &+= 1
            return refreshGeneration
        }
        let updated = WindowsDisplayLayout(source.currentMonitors())
        let handlers: [() -> Void] = lock.withLock {
            guard generation == refreshGeneration, updated != layout else { return [] }
            layout = updated
            return Array(observers.values)
        }
        for handler in handlers {
            handler()
        }
    }

    private func removeObserver(id: UInt64) {
        _ = lock.withLock { observers.removeValue(forKey: id) }
    }
}

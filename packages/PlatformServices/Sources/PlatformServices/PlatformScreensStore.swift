import Foundation

public final class PlatformScreensStore<Layout: Equatable>: PlatformScreens, PlatformWindowInspecting, PlatformWindowStacking {
    private let readLayout: () -> Layout
    private let readScreens: (Layout) -> [PlatformScreen]
    private let readWindow: ((Int, Layout) -> PlatformWindowInfo?)?
    private let readWindowNumber: ((CGPoint, Int, Layout) -> Int)?
    private let lock = NSLock()
    private var layout: Layout
    private var refreshGeneration: UInt64 = 0
    private var layoutGeneration: UInt64 = 0
    private var observers: [UInt64: () -> Void] = [:]
    private var nextObserverID: UInt64 = 1
    private var sourceObservation: PlatformObservation?

    public init(
        initial: Layout,
        readLayout: @escaping () -> Layout,
        readScreens: @escaping (Layout) -> [PlatformScreen],
        readWindow: ((Int, Layout) -> PlatformWindowInfo?)? = nil,
        readWindowNumber: ((CGPoint, Int, Layout) -> Int)? = nil,
        observeChanges: (@escaping () -> Void) -> PlatformObservation
    ) {
        self.layout = initial
        self.readLayout = readLayout
        self.readScreens = readScreens
        self.readWindow = readWindow
        self.readWindowNumber = readWindowNumber
        self.sourceObservation = observeChanges { [weak self] in
            self?.refresh()
        }
        refresh()
    }

    deinit {
        sourceObservation?.cancel()
    }

    public var main: PlatformScreen? {
        all.first
    }

    public var all: [PlatformScreen] {
        readScreens(currentLayout())
    }

    public func inspectWindow(number: Int) -> PlatformWindowInfo? {
        readWindow?(number, currentLayout())
    }

    public func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int {
        readWindowNumber?(screenPoint, number, currentLayout()) ?? 0
    }

    public func currentLayout() -> Layout {
        lock.lock()
        defer { lock.unlock() }
        return layout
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
        let updated = readLayout()
        let (delivery, handlers): (UInt64, [UInt64: () -> Void]) = lock.withLock {
            guard generation == refreshGeneration, updated != layout else { return (layoutGeneration, [:]) }
            layout = updated
            layoutGeneration &+= 1
            return (layoutGeneration, observers)
        }
        for (id, handler) in handlers {
            let (isCurrent, isObserved) = lock.withLock { (layoutGeneration == delivery, observers[id] != nil) }
            guard isCurrent else { return }
            if isObserved { handler() }
        }
    }

    private func removeObserver(id: UInt64) {
        lock.lock()
        let removed = observers.removeValue(forKey: id)
        lock.unlock()
        withExtendedLifetime(removed) {}
    }
}

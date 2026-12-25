import Foundation

public final class PlatformScreensStore<Layout: Equatable>: PlatformScreens, PlatformWindowInspecting {
    private let readLayout: () -> Layout
    private let readScreens: (Layout) -> [PlatformScreen]
    private let readWindow: ((Int, Layout) -> PlatformWindowInfo?)?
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
        observeChanges: (@escaping () -> Void) -> PlatformObservation
    ) {
        self.layout = initial
        self.readLayout = readLayout
        self.readScreens = readScreens
        self.readWindow = readWindow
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

public protocol DesktopDisplayLayout: Equatable {
    associatedtype WindowRect
    var screens: [PlatformScreen] { get }
    func screen(for window: WindowRect) -> PlatformScreen?
    func frame(of window: WindowRect) -> CGRect?
}

public extension PlatformScreensStore where Layout: DesktopDisplayLayout {
    func screen(for window: Layout.WindowRect) -> PlatformScreen? { currentLayout().screen(for: window) }
    func frame(of window: Layout.WindowRect) -> CGRect? { currentLayout().frame(of: window) }

    package convenience init(initial: Layout, readLayout: @escaping () -> Layout, readWindow: ((Int, Layout) -> PlatformWindowInfo?)?,
                             observeChanges: (@escaping () -> Void) -> PlatformObservation) {
        self.init(initial: initial, readLayout: readLayout, readScreens: \.screens, readWindow: readWindow, observeChanges: observeChanges)
    }
}

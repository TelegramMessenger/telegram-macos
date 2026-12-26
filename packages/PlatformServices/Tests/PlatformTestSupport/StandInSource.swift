import PlatformServices

open class StandInSource<State> {
    public var state: State, beforeObserving: (() -> Void)?, duringRead: (() -> Void)?
    public private(set) var cancelled = 0
    private var handlers: [() -> Void] = []

    public init(_ state: State) { self.state = state }

    public func read() -> State {
        let snapshot = state, change = duringRead
        duringRead = nil
        change?()
        return snapshot
    }

    public func observe(_ handler: @escaping () -> Void) -> PlatformObservation {
        beforeObserving?()
        handlers.append(handler)
        return PlatformBlockObservation { [weak self] in self?.cancelled += 1 }
    }

    public func emitChange(_ updated: State? = nil) {
        if let updated { state = updated }
        handlers.forEach { $0() }
    }
}

open class StandInAccessibilitySource<State>: StandInSource<State> {
    public private(set) var announcements: [String] = []

    public func announce(_ text: String) { announcements.append(text) }
}

open class StandInDisplaySource<Monitor>: StandInSource<[Monitor]> {
    public func currentMonitors() -> [Monitor] { read() }
    public func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { observe(handler) }
}

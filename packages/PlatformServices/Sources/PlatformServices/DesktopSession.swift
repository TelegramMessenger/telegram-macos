import Foundation

public struct DesktopSessionFlags {
    public var isSleeping = false
    public var isActive = true
    public var isLocked = false
    public var areDisplaysAsleep = false

    public init() {}

    public var isAvailable: Bool { isActive && !isLocked }

    func events(since previous: DesktopSessionFlags) -> [PlatformWorkspaceEvent] {
        var events: [PlatformWorkspaceEvent] = []
        if isSleeping != previous.isSleeping { events.append(isSleeping ? .willSleep : .didWake) }
        if areDisplaysAsleep != previous.areDisplaysAsleep { events.append(areDisplaysAsleep ? .screensDidSleep : .screensDidWake) }
        if isLocked != previous.isLocked { events.append(isLocked ? .screenDidLock : .screenDidUnlock) }
        if isAvailable != previous.isAvailable { events.append(isAvailable ? .sessionDidBecomeActive : .sessionDidResignActive) }
        return events
    }
}

public protocol DesktopSessionTracking {
    associatedtype Signal
    init()
    var flags: DesktopSessionFlags { get }
    mutating func apply(_ signal: Signal)
}

public extension DesktopSessionTracking {
    mutating func receive(_ signal: Signal) -> [PlatformWorkspaceEvent] {
        let previous = flags
        apply(signal)
        return flags.events(since: previous)
    }
}

public final class DesktopSessionCenter<State: DesktopSessionTracking> {
    public typealias Handler = (State.Signal, _ handled: @escaping () -> Void) -> Void

    private let bus: AnyObject
    private let deliver: (@escaping () -> Void) -> Void
    private let receiving = NSRecursiveLock()
    private let observers = DesktopObservers<State, PlatformWorkspaceEvent>(State())
    private var observation: PlatformObservation?

    public init(bus: AnyObject, observing: (@escaping Handler) -> PlatformObservation, deliver: @escaping (@escaping () -> Void) -> Void) {
        self.bus = bus
        self.deliver = deliver
        observation = observing { [weak self] signal, handled in
            guard let self = self else { return handled() }
            self.receive(signal, handled: handled)
        }
    }

    deinit { observation?.cancel() }

    public var isSessionAvailable: Bool { observers.read { $0.flags.isAvailable } }

    public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        observers.observe(event, handler)
    }

    private func receive(_ signal: State.Signal, handled: @escaping () -> Void) {
        receiving.lock()
        defer { receiving.unlock() }
        let ids = observers.change { $0.receive(signal) }
        guard !ids.isEmpty else { return handled() }
        deliver { [weak observers] in
            observers?.notify(ids)
            handled()
        }
    }
}

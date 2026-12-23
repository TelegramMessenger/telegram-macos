import Foundation
import PlatformServices

public enum DesktopSessionSignal: Equatable {
    case sleeping(Bool)
    case active(Bool)
    case locked(Bool)
    case screenSaver(Bool)
    case displaysAsleep(Bool)
    case loginServiceLost
    case screenSaverServiceLost
    case displayServiceLost
}

public protocol DesktopSessionBus: AnyObject {
    func observe(_ handler: @escaping (DesktopSessionSignal, _ handled: @escaping () -> Void) -> Void) -> PlatformObservation
}

struct DesktopSessionState {
    private var isSleeping = false
    private var isActive = true
    private var isLocked = false
    private var awaitsUnlock = false
    private var isScreenSaverActive = false
    private var areDisplaysAsleep = false

    private var isScreenLocked: Bool { isLocked || isScreenSaverActive }
    var isAvailable: Bool { isActive && !isScreenLocked }

    mutating func receive(_ signal: DesktopSessionSignal) -> [PlatformWorkspaceEvent] {
        let previous = self
        switch signal {
        case let .sleeping(value):
            isSleeping = value
        case let .active(value):
            isActive = value
        case let .locked(value):
            if value { awaitsUnlock = false }
            if !awaitsUnlock { isLocked = value }
        case let .screenSaver(value):
            isScreenSaverActive = value
            if !value, awaitsUnlock { (isLocked, awaitsUnlock) = (false, false) }
        case let .displaysAsleep(value):
            areDisplaysAsleep = value
        case .loginServiceLost:
            isSleeping = false
            awaitsUnlock = isLocked
        case .screenSaverServiceLost:
            isScreenSaverActive = false
        case .displayServiceLost:
            areDisplaysAsleep = false
        }
        var events: [PlatformWorkspaceEvent] = []
        if isSleeping != previous.isSleeping { events.append(isSleeping ? .willSleep : .didWake) }
        if areDisplaysAsleep != previous.areDisplaysAsleep { events.append(areDisplaysAsleep ? .screensDidSleep : .screensDidWake) }
        if isScreenLocked != previous.isScreenLocked { events.append(isScreenLocked ? .screenDidLock : .screenDidUnlock) }
        if isAvailable != previous.isAvailable { events.append(isAvailable ? .sessionDidBecomeActive : .sessionDidResignActive) }
        return events
    }
}

public final class DesktopSessionEvents {
    private struct Observer {
        let event: PlatformWorkspaceEvent
        let handler: () -> Void
    }

    private let bus: DesktopSessionBus
    private let deliver: (@escaping () -> Void) -> Void
    private let receiving = NSRecursiveLock()
    private let lock = NSLock()
    private var state = DesktopSessionState()
    private var observers: [UInt64: Observer] = [:]
    private var lastID: UInt64 = 0
    private var observation: PlatformObservation?

    public init(bus: DesktopSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.deliver = deliver
        observation = self.bus.observe { [weak self] signal, handled in
            guard let self = self else { return handled() }
            self.receive(signal, handled: handled)
        }
    }

    deinit { observation?.cancel() }

    public var isSessionAvailable: Bool { lock.withLock { state.isAvailable } }

    public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64 = lock.withLock {
            lastID += 1
            observers[lastID] = Observer(event: event, handler: handler)
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    private func remove(_ id: UInt64) {
        let removed = lock.withLock { observers.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }

    private func receive(_ signal: DesktopSessionSignal, handled: @escaping () -> Void) {
        receiving.lock()
        defer { receiving.unlock() }
        let ids: [UInt64] = lock.withLock {
            state.receive(signal).flatMap { event in observers.filter { $0.value.event == event }.keys.sorted() }
        }
        guard !ids.isEmpty else { return handled() }
        deliver { [weak self] in
            ids.forEach { self?.notify($0) }
            handled()
        }
    }

    private func notify(_ id: UInt64) {
        lock.withLock { observers[id]?.handler }?()
    }
}

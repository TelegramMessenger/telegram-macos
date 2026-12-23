import Dispatch
import Foundation
import PlatformServices

public enum WindowsSessionSignal: Equatable {
    case suspend
    case resume
    case displayPower(on: Bool)
    case sessionLocked(Bool)
    case sessionConnected(Bool)
    case notificationLost

    public static func powerBroadcast(wParam: UInt32, displayPowerState: UInt32? = nil) -> WindowsSessionSignal? {
        switch wParam {
        case 0x0004:
            return .suspend
        case 0x0007, 0x0012:
            return .resume
        case 0x8013:
            guard let state = displayPowerState else { return nil }
            switch state {
            case 0:
                return .displayPower(on: false)
            case 1, 2:
                return .displayPower(on: true)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    public static func sessionChange(wParam: UInt32) -> WindowsSessionSignal? {
        switch wParam {
        case 0x1, 0x3:
            return .sessionConnected(true)
        case 0x2, 0x4:
            return .sessionConnected(false)
        case 0x7:
            return .sessionLocked(true)
        case 0x8:
            return .sessionLocked(false)
        default:
            return nil
        }
    }
}

public protocol WindowsSessionBus: AnyObject {
    func observe(_ handler: @escaping (WindowsSessionSignal, _ handled: @escaping () -> Void) -> Void) -> PlatformObservation
}

struct WindowsSessionState {
    private var isSleeping = false
    private var isConnected = true
    private var isLocked = false
    private var awaitsUnlock = false
    private var areDisplaysAsleep = false

    var isAvailable: Bool { isConnected && !isLocked }

    mutating func receive(_ signal: WindowsSessionSignal) -> [PlatformWorkspaceEvent] {
        let previous = self
        switch signal {
        case .suspend:
            isSleeping = true
        case .resume:
            isSleeping = false
        case let .displayPower(on):
            areDisplaysAsleep = !on
        case let .sessionLocked(value):
            if value { awaitsUnlock = false }
            if !awaitsUnlock { isLocked = value }
        case let .sessionConnected(value):
            isConnected = value
        case .notificationLost:
            isSleeping = false
            areDisplaysAsleep = false
            awaitsUnlock = isLocked
        }
        var emitted: [PlatformWorkspaceEvent] = []
        if isSleeping != previous.isSleeping {
            emitted.append(isSleeping ? .willSleep : .didWake)
        }
        if areDisplaysAsleep != previous.areDisplaysAsleep {
            emitted.append(areDisplaysAsleep ? .screensDidSleep : .screensDidWake)
        }
        if isLocked != previous.isLocked {
            emitted.append(isLocked ? .screenDidLock : .screenDidUnlock)
        }
        if isAvailable != previous.isAvailable {
            emitted.append(isAvailable ? .sessionDidBecomeActive : .sessionDidResignActive)
        }
        return emitted
    }
}

public final class WindowsSessionEvents {
    private struct Observer {
        let event: PlatformWorkspaceEvent
        let handler: () -> Void
    }

    private let bus: WindowsSessionBus
    private let deliver: (@escaping () -> Void) -> Void
    private let receiving = NSRecursiveLock()
    private let lock = NSLock()
    private var state = WindowsSessionState()
    private var observers: [UInt64: Observer] = [:]
    private var lastID: UInt64 = 0
    private var observation: PlatformObservation?

    public init(bus: WindowsSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.deliver = deliver
        observation = self.bus.observe { [weak self] signal, handled in
            guard let self else { return handled() }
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

    private func receive(_ signal: WindowsSessionSignal, handled: @escaping () -> Void) {
        receiving.lock()
        defer { receiving.unlock() }
        let ids: [UInt64] = lock.withLock {
            let events = state.receive(signal)
            guard !events.isEmpty else { return [] }
            return events.flatMap { event in
                observers.filter { $0.value.event == event }.keys.sorted()
            }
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

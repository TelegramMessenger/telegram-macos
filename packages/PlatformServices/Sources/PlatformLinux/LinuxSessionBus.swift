import Foundation
import PlatformServices

public enum LinuxSessionService: CaseIterable {
    case login
    case screenSaver
    case display
}

public enum LinuxSessionChange {
    case prepareForSleep(Bool)
    case screenSaver(Bool)
    case properties(LinuxSessionService, changed: [String], invalidated: [String])
    case owner(LinuxSessionService, isRunning: Bool)
}

public protocol LinuxSessionHost: AnyObject {
    func readLoginSession(_ reply: @escaping ([String: Bool]?) -> Void)
    func readScreenSaver(_ reply: @escaping (Bool?) -> Void)
    func readPowerSaveMode(_ reply: @escaping (Int32?) -> Void)
    func inhibitSleep(_ reply: @escaping (PlatformObservation?) -> Void)
    func observe(_ handler: @escaping (LinuxSessionChange) -> Void) -> PlatformObservation
}

public final class LinuxSessionBus: DesktopSessionBus {
    private let host: LinuxSessionHost

    public init(host: LinuxSessionHost) { self.host = host }

    public func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
        let watch = LinuxSessionWatch(host: host, handler: handler)
        watch.start()
        return PlatformBlockObservation { watch.cancel() }
    }
}

private final class LinuxSleepDelay {
    private let lock = NSLock()
    private var inhibitor: PlatformObservation?
    private var isReleased = false

    func hold(_ inhibitor: PlatformObservation?) {
        let isLate: Bool = lock.withLock {
            if !isReleased { self.inhibitor = inhibitor }
            return isReleased
        }
        if isLate { inhibitor?.cancel() }
    }

    func release() {
        let inhibitor: PlatformObservation? = lock.withLock {
            defer { (self.inhibitor, isReleased) = (nil, true) }
            return self.inhibitor
        }
        inhibitor?.cancel()
    }
}

private final class LinuxSessionWatch {
    private static let properties: Set<String> = ["Active", "LockedHint", "PowerSaveMode"]

    private let host: LinuxSessionHost
    private let lock = NSRecursiveLock()
    private var handler: ((DesktopSessionSignal, @escaping () -> Void) -> Void)?
    private var changes: PlatformObservation?
    private var delay: LinuxSleepDelay?
    private var isSleeping = false
    private var requests: [LinuxSessionService: UInt64] = [:]

    init(host: LinuxSessionHost, handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) {
        self.host = host
        self.handler = handler
    }

    func start() {
        changes = host.observe { [weak self] in self?.receive($0) }
        delaySleep()
        LinuxSessionService.allCases.forEach(read)
    }

    func cancel() {
        let (changes, delay): (PlatformObservation?, LinuxSleepDelay?) = lock.withLock {
            defer { (handler, self.changes, self.delay) = (nil, nil, nil) }
            return (self.changes, self.delay)
        }
        changes?.cancel()
        delay?.release()
    }

    private func receive(_ change: LinuxSessionChange) {
        switch change {
        case .prepareForSleep(true):
            lock.withLock {
                let delay = isSleeping ? nil : self.delay
                isSleeping = true
                handler?(.sleeping(true)) { delay?.release() }
            }
        case .prepareForSleep(false):
            lock.withLock { handler?(.sleeping(false)) {} }
            delaySleep()
        case let .screenSaver(isActive):
            report([.screenSaver(isActive)], for: .screenSaver, request: nextRequest(for: .screenSaver))
        case let .properties(service, changed, invalidated):
            if (changed + invalidated).contains(where: Self.properties.contains) { read(service) }
        case .owner(let service, isRunning: true):
            if service == .login { delaySleep() }
            read(service)
        case .owner(let service, isRunning: false):
            let lost: DesktopSessionSignal
            switch service {
            case .login: lost = .loginServiceLost
            case .screenSaver: lost = .screenSaverServiceLost
            case .display: lost = .displayServiceLost
            }
            report([lost], for: service, request: nextRequest(for: service))
        }
    }

    private func delaySleep() {
        let next = LinuxSleepDelay()
        let previous: LinuxSleepDelay? = lock.withLock {
            guard handler != nil else { return next }
            defer { (delay, isSleeping) = (next, false) }
            return delay
        }
        previous?.release()
        host.inhibitSleep(next.hold)
    }

    private func read(_ service: LinuxSessionService) {
        let request = nextRequest(for: service)
        let reply: ([DesktopSessionSignal?]) -> Void = { [weak self] signals in
            self?.report(signals.compactMap { $0 }, for: service, request: request)
        }
        switch service {
        case .login:
            host.readLoginSession { session in
                let isActive = session?["Active"], isLocked = session?["LockedHint"]
                let active = isActive.map(DesktopSessionSignal.active), locked = isLocked.map(DesktopSessionSignal.locked)
                reply(isActive == false ? [active, locked] : [locked, active])
            }
        case .screenSaver:
            host.readScreenSaver { reply([$0.map(DesktopSessionSignal.screenSaver)]) }
        case .display:
            host.readPowerSaveMode { mode in
                switch mode {
                case 0: reply([.displaysAsleep(false)])
                case 1, 2, 3: reply([.displaysAsleep(true)])
                default: break
                }
            }
        }
    }

    private func nextRequest(for service: LinuxSessionService) -> UInt64 {
        lock.withLock {
            let request = requests[service, default: 0] + 1
            requests[service] = request
            return request
        }
    }

    private func report(_ signals: [DesktopSessionSignal], for service: LinuxSessionService, request: UInt64) {
        lock.withLock {
            guard requests[service] == request else { return }
            for signal in signals { handler?(signal) {} }
        }
    }
}

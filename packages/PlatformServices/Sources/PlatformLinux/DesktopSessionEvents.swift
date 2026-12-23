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

public struct DesktopSessionState: DesktopSessionTracking {
    public private(set) var flags = DesktopSessionFlags()
    private var isLocked = false
    private var awaitsUnlock = false
    private var isScreenSaverActive = false

    public init() {}

    public mutating func apply(_ signal: DesktopSessionSignal) {
        switch signal {
        case let .sleeping(value):
            flags.isSleeping = value
        case let .active(value):
            flags.isActive = value
        case let .locked(value):
            if value { awaitsUnlock = false }
            if !awaitsUnlock { isLocked = value }
        case let .screenSaver(value):
            isScreenSaverActive = value
            if !value, awaitsUnlock { (isLocked, awaitsUnlock) = (false, false) }
        case let .displaysAsleep(value):
            flags.areDisplaysAsleep = value
        case .loginServiceLost:
            flags.isSleeping = false
            awaitsUnlock = isLocked
        case .screenSaverServiceLost:
            isScreenSaverActive = false
        case .displayServiceLost:
            flags.areDisplaysAsleep = false
        }
        flags.isLocked = isLocked || isScreenSaverActive
    }
}

public typealias DesktopSessionEvents = DesktopSessionCenter<DesktopSessionState>

public extension DesktopSessionCenter where State == DesktopSessionState {
    convenience init(bus: DesktopSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, observing: bus.observe, deliver: deliver)
    }
}

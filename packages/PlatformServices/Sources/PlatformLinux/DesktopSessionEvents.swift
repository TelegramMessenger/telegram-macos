import Dispatch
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

public typealias DesktopSessionEvents = DesktopSessionEventStream<DesktopSessionSignal>

public extension DesktopSessionEvents {
    convenience init(bus: DesktopSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, observe: bus.observe, translate: Self.translate, deliver: deliver)
    }

    private static func translate(_ signal: DesktopSessionSignal) -> DesktopSessionChange {
        switch signal {
        case let .sleeping(value): return .sleeping(value)
        case let .active(value): return .active(value)
        case let .locked(value): return .locked(value)
        case let .screenSaver(value): return .screenSaver(value)
        case let .displaysAsleep(value): return .displaysAsleep(value)
        case .loginServiceLost: return .loginServiceLost
        case .screenSaverServiceLost: return .screenSaverServiceLost
        case .displayServiceLost: return .displayServiceLost
        }
    }
}

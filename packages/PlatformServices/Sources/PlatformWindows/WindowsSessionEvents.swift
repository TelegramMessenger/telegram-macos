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
}

public protocol WindowsSessionBus: AnyObject {
    func observe(_ handler: @escaping (WindowsSessionSignal, _ handled: @escaping () -> Void) -> Void) -> PlatformObservation
}

public typealias WindowsSessionEvents = DesktopSessionEventStream<WindowsSessionSignal>

public extension WindowsSessionEvents {
    convenience init(bus: WindowsSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, observe: bus.observe, translate: Self.translate, deliver: deliver)
    }

    private static func translate(_ signal: WindowsSessionSignal) -> DesktopSessionChange {
        switch signal {
        case .suspend: return .sleeping(true)
        case .resume: return .sleeping(false)
        case let .displayPower(on): return .displaysAsleep(!on)
        case let .sessionLocked(value): return .locked(value)
        case let .sessionConnected(value): return .active(value)
        case .notificationLost: return .notificationLost
        }
    }
}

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

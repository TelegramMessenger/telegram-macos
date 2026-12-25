import Dispatch
import PlatformServices

public typealias DesktopSessionSignal = DesktopSessionChange

public protocol DesktopSessionBus: AnyObject {
    func observe(_ handler: @escaping (DesktopSessionSignal, _ handled: @escaping () -> Void) -> Void) -> PlatformObservation
}

public typealias DesktopSessionEvents = DesktopSessionEventStream<DesktopSessionSignal>

public extension DesktopSessionEvents {
    convenience init(bus: DesktopSessionBus, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, observe: bus.observe, translate: { $0 }, deliver: deliver)
    }
}

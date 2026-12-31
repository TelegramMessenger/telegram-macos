import Foundation
import PlatformServices

public protocol PortalInhibitBus: AnyObject {
    func inhibitIdle(token: String, reason: String, reply: @escaping (_ handle: String?) -> Void)
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
    func close(handle: String)
}

public final class PortalDisplayAwake {
    private let bus: PortalInhibitBus

    public init(bus: PortalInhibitBus) {
        self.bus = bus
    }

    public func request(reason: String) -> PlatformObservation {
        let token = "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let lock = NSLock()
        var held: String?
        var cancelled = false
        bus.inhibitIdle(token: token, reason: reason) { [weak bus] handle in
            let late = lock.withLock {
                guard !cancelled else { return handle }
                held = handle
                return nil
            }
            if let late { bus?.close(handle: late) }
        }
        return PlatformBlockObservation { [bus] in
            let handle = lock.withLock {
                cancelled = true
                defer { held = nil }
                return held
            }
            if let handle { bus.close(handle: handle) }
        }
    }
}

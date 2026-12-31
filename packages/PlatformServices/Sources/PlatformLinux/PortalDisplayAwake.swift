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
        var held: String?
        bus.inhibitIdle(token: token, reason: reason) { held = $0 }
        return PlatformBlockObservation { [bus] in
            if let held { bus.close(handle: held) }
        }
    }
}

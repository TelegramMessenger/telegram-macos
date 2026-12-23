import PlatformServices

public final class LinuxNetworkManagerBus: PortalNetworkBus {
    public enum Change {
        case properties(changed: [String], invalidated: [String])
        case owner
    }

    private let read: (@escaping ([String: UInt32]?) -> Void) -> Void
    private let observe: (@escaping (Change) -> Void) -> PlatformObservation

    public init(readProperties: @escaping (@escaping ([String: UInt32]?) -> Void) -> Void,
                observe: @escaping (@escaping (Change) -> Void) -> PlatformObservation) {
        self.read = readProperties
        self.observe = observe
    }

    public func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) {
        read { properties in
            guard let properties else { return reply(nil) }
            let connectivity: UInt32
            switch properties["State"] {
            case 10, 20, 30, 40, 50: connectivity = PortalNetworkStatus.localOnly
            case 60: connectivity = 2
            case 70: connectivity = 4
            default: return reply(nil)
            }
            let metered = properties["Metered"]
            reply(PortalNetworkStatus(isAvailable: connectivity != PortalNetworkStatus.localOnly,
                                      isMetered: metered != 2 && metered != 4, connectivity: connectivity))
        }
    }

    public func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
        observe { change in
            switch change {
            case .owner: handler()
            case let .properties(changed, invalidated):
                if (changed + invalidated).contains(where: { $0 == "State" || $0 == "Metered" }) { handler() }
            }
        }
    }
}

import Foundation
import PlatformServices

public struct PortalNetworkStatus: Equatable {
    public static let localOnly: UInt32 = 1

    public let isAvailable: Bool
    public let isMetered: Bool
    public let connectivity: UInt32

    public init(isAvailable: Bool, isMetered: Bool, connectivity: UInt32) {
        self.isAvailable = isAvailable
        self.isMetered = isMetered
        self.connectivity = connectivity
    }

    var path: PlatformNetworkPath {
        PlatformNetworkPath(isConnected: isAvailable && connectivity != Self.localOnly, isMetered: isMetered)
    }
}

public protocol PortalNetworkBus: AnyObject {
    func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void)
    func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class PortalNetwork: PlatformNetwork {
    private let bus: PortalNetworkBus

    public init(bus: PortalNetworkBus) { self.bus = bus }

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformNetworkWatch(queue: queue, handler: handler)
        let read: () -> Void = { [weak watch, bus] in
            watch?.refresh { reply in bus.readNetworkStatus { reply($0?.path ?? .unknown) } }
        }
        watch.follow(bus.onNetworkChange(read))
        read()
        return watch
    }
}

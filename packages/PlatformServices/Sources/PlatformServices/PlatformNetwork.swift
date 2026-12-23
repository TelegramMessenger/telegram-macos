import Foundation

public struct PlatformNetworkPath: Equatable {
    public let isConnected, isMetered: Bool
    public let address: Data?
    public var hasWayOut: Bool { isConnected || address != nil }

    public init(isConnected: Bool, isMetered: Bool, address: Data? = nil) {
        (self.isConnected, self.isMetered, self.address) = (isConnected, isMetered, address)
    }

    public static let unknown = PlatformNetworkPath(isConnected: true, isMetered: true)
}

public protocol PlatformNetwork: AnyObject {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation
}

final class UnknownNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler)
        watch.refresh { $0(.unknown) }
        return watch
    }
}

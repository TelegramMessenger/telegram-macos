import Foundation

public struct PlatformNetworkPath: Equatable {
    public let isConnected, isMetered: Bool

    public init(isConnected: Bool, isMetered: Bool) {
        (self.isConnected, self.isMetered) = (isConnected, isMetered)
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

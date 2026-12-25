import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PlatformServices

public struct WindowsConnectivity: OptionSet, Equatable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let ipv4LocalNetwork = WindowsConnectivity(rawValue: 0x20)
    public static let ipv4Internet = WindowsConnectivity(rawValue: 0x40)
    public static let ipv6LocalNetwork = WindowsConnectivity(rawValue: 0x200)
    public static let ipv6Internet = WindowsConnectivity(rawValue: 0x400)
    static let routed: WindowsConnectivity = [.ipv4LocalNetwork, .ipv4Internet, .ipv6LocalNetwork, .ipv6Internet]
}

public struct WindowsConnectionCost: OptionSet, Equatable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let fixed = WindowsConnectionCost(rawValue: 0x2)
    public static let variable = WindowsConnectionCost(rawValue: 0x4)
    public static let overDataLimit = WindowsConnectionCost(rawValue: 0x10000)
    public static let roaming = WindowsConnectionCost(rawValue: 0x40000)
    static let metered: WindowsConnectionCost = [.fixed, .variable, .overDataLimit, .roaming]
}

public struct WindowsNetworkState: Equatable {
    public let connectivity: WindowsConnectivity
    public let cost: WindowsConnectionCost

    public init(connectivity: WindowsConnectivity, cost: WindowsConnectionCost) {
        self.connectivity = connectivity
        self.cost = cost
    }

    func path(from address: Data?) -> PlatformNetworkPath {
        PlatformNetworkPath(isConnected: !connectivity.isDisjoint(with: .routed), isMetered: !cost.isDisjoint(with: .metered), address: address)
    }
}

public protocol WindowsNetworkSource: AnyObject {
    func currentNetworkState() -> WindowsNetworkState?
    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsNetwork: PlatformNetwork {
    private let source: WindowsNetworkSource
    private let address: () -> Data?

    public init(source: WindowsNetworkSource, address: @escaping () -> Data? = { nil }) { (self.source, self.address) = (source, address) }

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler)
        let read: () -> Void = { [weak watch, source, address] in
            watch?.refresh { reply in queue.async { reply(source.currentNetworkState()?.path(from: address()) ?? .unknown) } }
        }
        watch.follow(source.observeNetworkChanges(read))
        read()
        return watch
    }
}

#if canImport(FoundationNetworking)
public extension WindowsNetwork {
    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { PlatformSession.make(configuration, handlers: handlers) }
}
#endif

import Foundation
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

    var path: PlatformNetworkPath {
        PlatformNetworkPath(isConnected: !connectivity.isDisjoint(with: .routed), isMetered: !cost.isDisjoint(with: .metered))
    }
}

public protocol WindowsNetworkSource: AnyObject {
    func currentNetworkState() -> WindowsNetworkState?
    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class WindowsNetwork: PlatformNetwork {
    private let source: WindowsNetworkSource

    public init(source: WindowsNetworkSource) { self.source = source }

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformNetworkWatch(queue: queue, handler: handler)
        let read: () -> Void = { [weak watch, source] in
            watch?.refresh { reply in queue.async { reply(source.currentNetworkState()?.path ?? .unknown) } }
        }
        watch.follow(source.observeNetworkChanges(read))
        read()
        return watch
    }
}

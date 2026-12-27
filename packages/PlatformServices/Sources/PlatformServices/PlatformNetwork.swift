import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PlatformNetworkPath: Equatable {
    public let isConnected, isMetered: Bool
    public let address: Data?
    public var hasWayOut: Bool { isConnected || address != nil }

    public init(isConnected: Bool, isMetered: Bool, address: Data? = nil) {
        (self.isConnected, self.isMetered, self.address) = (isConnected, isMetered, address)
    }

    public static let unknown = PlatformNetworkPath(isConnected: true, isMetered: true)
}

public struct PlatformSessionHandlers {
    public var redirect: (URLRequest) -> URLRequest? = { _ in nil }
    public var respond: (URLResponse) -> Bool = { _ in false }
    public var receive: (Data) -> Bool = { _ in false }
    public var complete: (Error?) -> Void = { _ in }
    public var open: (URLRequest?) -> Void = { _ in }
    public var close: (Int) -> Void = { _ in }

    public init() {}
}

public protocol PlatformNetwork: AnyObject {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation
    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession?
}

public extension PlatformNetwork {
    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { nil }
}

final class UnknownNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler)
        watch.refresh { $0(.unknown) }
        return watch
    }
}

open class PortableNetwork: PlatformNetwork {
    public init() {}

    open func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { UnknownNetwork().observePath(on: queue, handler) }

    #if canImport(FoundationNetworking)
    public func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { PortableNetworkSession.make(configuration, handlers: handlers) }
    #endif
}

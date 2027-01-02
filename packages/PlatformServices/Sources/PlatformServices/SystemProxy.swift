import Foundation

public struct SystemProxyEndpoint: Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }
}

public enum SystemProxyResolution: Equatable, Hashable, Sendable {
    case direct
    case socks5(SystemProxyEndpoint)
    case http(SystemProxyEndpoint)
    case unavailable
}

public protocol PlatformSystemProxy: Sendable {
    func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void)
    func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation?
}

public extension PlatformSystemProxy {
    func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? { nil }
}

public struct NoopSystemProxy: PlatformSystemProxy, Sendable {
    public init() {}

    public func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
        completion(.direct)
    }
}

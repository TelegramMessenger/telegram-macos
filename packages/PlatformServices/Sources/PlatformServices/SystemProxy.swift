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
    case unavailable
}

public struct SystemProxySettings: Equatable, Sendable {
    public let autoDetect: Bool
    public let autoConfigURL: String?
    public let proxy: String?
    public let proxyBypass: String?

    public init(
        autoDetect: Bool = false,
        autoConfigURL: String? = nil,
        proxy: String? = nil,
        proxyBypass: String? = nil
    ) {
        self.autoDetect = autoDetect
        self.autoConfigURL = autoConfigURL
        self.proxy = proxy
        self.proxyBypass = proxyBypass
    }
}

public protocol PlatformSystemProxy: Sendable {
    func currentSettings() -> SystemProxySettings
    func resolve(for url: URL) -> SystemProxyResolution
    func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void)
}

public extension PlatformSystemProxy {
    func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
        completion(resolve(for: url))
    }

    func resolve(host: String, port: UInt16 = 443, scheme: String = "https") -> SystemProxyResolution {
        guard let url = Self.makeURL(host: host, port: port, scheme: scheme) else {
            return .unavailable
        }
        return resolve(for: url)
    }

    func resolve(
        host: String,
        port: UInt16 = 443,
        scheme: String = "https",
        completion: @escaping @Sendable (SystemProxyResolution) -> Void
    ) {
        guard let url = Self.makeURL(host: host, port: port, scheme: scheme) else {
            completion(.unavailable)
            return
        }
        resolve(for: url, completion: completion)
    }

    private static func makeURL(host: String, port: UInt16, scheme: String) -> URL? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            return nil
        }
        let formattedHost: String
        if trimmedHost.contains(":") && !trimmedHost.hasPrefix("[") {
            formattedHost = "[\(trimmedHost)]"
        } else {
            formattedHost = trimmedHost
        }
        return URL(string: "\(scheme)://\(formattedHost):\(port)/")
    }
}

public struct NoopSystemProxy: PlatformSystemProxy, Sendable {
    public init() {}

    public func currentSettings() -> SystemProxySettings {
        SystemProxySettings()
    }

    public func resolve(for url: URL) -> SystemProxyResolution {
        .direct
    }

    public func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
        completion(.direct)
    }
}

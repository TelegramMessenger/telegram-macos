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
}

public extension PlatformSystemProxy {
    func resolve(host: String, port: UInt16 = 443, scheme: String = "https") -> SystemProxyResolution {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            return .direct
        }
        let formattedHost: String
        if trimmedHost.contains(":") && !trimmedHost.hasPrefix("[") {
            formattedHost = "[\(trimmedHost)]"
        } else {
            formattedHost = trimmedHost
        }
        guard let url = URL(string: "\(scheme)://\(formattedHost):\(port)/") else {
            return .direct
        }
        return resolve(for: url)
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
}

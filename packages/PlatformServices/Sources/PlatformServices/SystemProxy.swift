import Foundation
import TelegramRust

public struct SystemProxyEndpoint: Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    package init?(socks text: String, needsScheme: Bool = false) {
        self.init(op: 0, text: text, needsScheme: needsScheme)
    }

    package init?(http text: String, needsScheme: Bool = false) {
        self.init(op: 1, text: text, needsScheme: needsScheme)
    }

    private init?(op: UInt64, text: String, needsScheme: Bool) {
        guard !text.isEmpty else { return nil }
        var req: [UInt8] = [needsScheme ? 1 : 0]
        req.append(contentsOf: text.utf8)
        guard let raw = telegram_proxy_rules_endpoint(op, req, req.count).bytes, raw.count >= 3, raw[0] == 1 else {
            return nil
        }
        let port = UInt16(raw[1]) | (UInt16(raw[2]) << 8)
        self.init(host: String(decoding: raw[3...], as: UTF8.self), port: port)
    }

    package static func strippingUserInfo(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        let utf8 = Array(value.utf8)
        guard let raw = telegram_proxy_rules_endpoint(2, utf8, utf8.count).bytes, !raw.isEmpty, raw[0] == 1 else {
            return value
        }
        return String(decoding: raw[1...], as: UTF8.self)
    }
}

package struct SystemProxyTarget: Sendable {
    package let scheme: String
    package let host: String
    package let port: UInt16?

    package init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty, var host = url.host else { return nil }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        guard !host.isEmpty else { return nil }
        self.scheme = ["ws": "http", "wss": "https"][scheme] ?? scheme
        self.host = host
        port = url.port.map { UInt16(exactly: $0) } ?? ["http": 80, "https": 443][self.scheme]
    }

    package var name: String {
        let name = host.lowercased()
        return name.hasSuffix(".") ? String(name.dropLast()) : name
    }

    package func uri(port: Int?) -> String {
        "\(scheme)://\(IPAddressText.bracketed(host))\(port.map { ":\($0)" } ?? "")/"
    }
}

package enum IPAddressText {
    package static let loopback6: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]

    package static func bracketed(_ host: String) -> String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    package static func bytes(_ text: String) -> [UInt8]? {
        guard !text.isEmpty else { return nil }
        let utf8 = Array(text.utf8)
        var out = [UInt8](repeating: 0, count: 17)
        guard telegram_proxy_rules_check(0, utf8, utf8.count, &out, 17) == TELEGRAM_RUST_DONE, out[0] > 0 else { return nil }
        return Array(out[1 ..< 1 + Int(out[0])])
    }

    package static func cidr(_ text: String) -> ([UInt8], Int)? {
        guard !text.isEmpty else { return nil }
        let utf8 = Array(text.utf8)
        var out = [UInt8](repeating: 0, count: 18)
        guard telegram_proxy_rules_check(1, utf8, utf8.count, &out, 18) == TELEGRAM_RUST_DONE, out[0] > 0 else { return nil }
        return (Array(out[2 ..< 2 + Int(out[0])]), Int(out[1]))
    }

    package static func matches(_ address: [UInt8], network: [UInt8], prefix: Int) -> Bool {
        guard address.count <= 255, network.count <= 255 else { return false }
        var req: [UInt8] = [UInt8(address.count)]
        req.append(contentsOf: address)
        req.append(UInt8(network.count))
        req.append(contentsOf: network)
        let bits = UInt64(bitPattern: Int64(prefix))
        for shift in stride(from: 0, to: 64, by: 8) { req.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        var out: [UInt8] = [0]
        return telegram_proxy_rules_check(2, req, req.count, &out, 1) == TELEGRAM_RUST_DONE && out[0] == 1
    }

    package static func version6(_ text: String) -> [UInt8]? {
        bytes(text).flatMap { $0.count == 16 ? $0 : nil }
    }
}

package extension StringProtocol {
    var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

public enum SystemProxyResolution: Equatable, Hashable, Sendable {
    case direct
    case socks5(SystemProxyEndpoint)
    case http(SystemProxyEndpoint)
    case unavailable

    package init(http: SystemProxyEndpoint?, skipsProxy: Bool) {
        self = http.map(Self.http) ?? (skipsProxy ? .unavailable : .direct)
    }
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
    func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation?
}

public extension PlatformSystemProxy {
    func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
        completion(resolve(for: url))
    }

    func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? { nil }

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
        guard let trimmedHost = host.trimmedNonEmpty else {
            return nil
        }
        return URL(string: "\(scheme)://\(IPAddressText.bracketed(trimmedHost)):\(port)/")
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

import Foundation

public struct SystemProxyEndpoint: Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    package init?(socks text: String, needsScheme: Bool = false) {
        let mark = text.range(of: "://")
        if let mark {
            guard ["socks", "socks5", "socks5h"].contains(text[..<mark.lowerBound].lowercased()) else { return nil }
        } else if needsScheme {
            return nil
        }
        let rest = text[(mark?.upperBound ?? text.startIndex)...]
        guard rest.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              rest.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var address = rest.prefix { !"/?#".contains($0) }
        if let at = address.lastIndex(of: "@") { address = address[at...].dropFirst() }
        let host: Substring
        let tail: Substring
        if address.hasPrefix("[") {
            guard let close = address.firstIndex(of: "]") else { return nil }
            host = address[..<close].dropFirst()
            tail = address[close...].dropFirst()
            guard IPAddressText.version6(String(host)) != nil else { return nil }
        } else {
            host = address.prefix { $0 != ":" }
            tail = address[host.endIndex...]
            guard !host.isEmpty, !host.contains("["), !host.contains("]") else { return nil }
        }
        if tail.isEmpty {
            self.init(host: String(host), port: 1080)
        } else {
            guard tail.hasPrefix(":"), let port = UInt16(portText: tail.dropFirst()) else { return nil }
            self.init(host: String(host), port: port)
        }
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
}

package enum IPAddressText {
    package static func bytes(_ text: String) -> [UInt8]? { version4(text) ?? version6(text) }

    package static func version6(_ text: String) -> [UInt8]? {
        let sides = text.components(separatedBy: "::")
        guard text.contains(":"), sides.count <= 2,
              let left = groups(sides[0], mayEndInVersion4: sides.count == 1),
              let right = groups(sides.count == 2 ? sides[1] : "", mayEndInVersion4: true) else { return nil }
        let missing = 16 - left.count - right.count
        guard sides.count == 2 ? missing > 0 : missing == 0 else { return nil }
        return left + Array(repeating: 0, count: missing) + right
    }

    private static func version4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = parts.compactMap { part in UInt8(part).flatMap { String($0) == part ? $0 : nil } }
        return parts.count == 4 && bytes.count == 4 ? bytes : nil
    }

    private static func groups(_ side: String, mayEndInVersion4: Bool) -> [UInt8]? {
        guard !side.isEmpty else { return [] }
        let parts = side.split(separator: ":", omittingEmptySubsequences: false)
        var bytes: [UInt8] = []
        for (index, part) in parts.enumerated() {
            if mayEndInVersion4, index == parts.count - 1, let end = version4(String(part)) {
                bytes += end
            } else if part.count <= 4, part.allSatisfy(\.isHexDigit), let group = UInt16(part, radix: 16) {
                bytes += [UInt8(group >> 8), UInt8(group & 0xFF)]
            } else {
                return nil
            }
        }
        return bytes
    }
}

package extension UInt16 {
    init?(portText: some StringProtocol) {
        guard portText.allSatisfy({ $0.isASCII && $0.isNumber }), let port = UInt16(portText), port > 0 else { return nil }
        self = port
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

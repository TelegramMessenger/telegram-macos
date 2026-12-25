import Foundation

public struct SystemProxyEndpoint: Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    package init?(socks text: String, needsScheme: Bool = false) {
        self.init(text, schemes: ["socks", "socks5", "socks5h"], port: 1080, needsScheme: needsScheme)
    }

    package init?(http text: String, needsScheme: Bool = false) {
        guard Self.strippingUserInfo(text) == text else { return nil }
        self.init(text, schemes: ["http"], port: 80, needsScheme: needsScheme)
    }

    private init?(_ text: String, schemes: [String], port usual: UInt16, needsScheme: Bool) {
        let mark = text.range(of: "://")
        if let mark {
            guard schemes.contains(text[..<mark.lowerBound].lowercased()) else { return nil }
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
            self.init(host: String(host), port: usual)
        } else {
            guard tail.hasPrefix(":"), let port = UInt16(portText: tail.dropFirst()) else { return nil }
            self.init(host: String(host), port: port)
        }
    }
    package static func strippingUserInfo(_ value: String) -> String {
        let start = value.range(of: "://")?.upperBound ?? value.startIndex
        let authority = value[start...].prefix { !"/?#".contains($0) }
        guard let at = authority.lastIndex(of: "@") else { return value }
        return String(value[..<start] + value[at...].dropFirst())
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

    package static func bytes(_ text: String) -> [UInt8]? { version4(text) ?? version6(text) }

    package static func cidr(_ text: String) -> ([UInt8], Int)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let address = bytes(String(parts[0])),
              parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              let prefix = Int(parts[1]), prefix >= 0, prefix <= address.count * 8 else { return nil }
        return (address, prefix)
    }

    package static func matches(_ address: [UInt8], network: [UInt8], prefix: Int) -> Bool {
        guard address.count == network.count, prefix >= 0, prefix <= address.count * 8 else { return false }
        let full = prefix / 8, rest = prefix % 8
        if address.prefix(full) != network.prefix(full) { return false }
        if rest == 0 { return true }
        let mask = UInt8((0xFF << (8 - rest)) & 0xFF)
        return (address[full] & mask) == (network[full] & mask)
    }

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

import Dispatch
import Foundation
import PlatformServices

public enum PortalProxyReply: Equatable, Sendable {
    case proxies([String])
    case failed
    case missing
}

public protocol PortalProxyBus: AnyObject, Sendable {
    func lookUpProxies(for uri: String, _ reply: @escaping @Sendable (PortalProxyReply) -> Void)
}

public final class LinuxSystemProxy: PlatformSystemProxy, Sendable {
    private let bus: (any PortalProxyBus)?
    private let environment: @Sendable () -> [String: String]
    private let limit: TimeInterval
    private let queue: DispatchQueue

    public init(
        bus: (any PortalProxyBus)?,
        environment: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment },
        limit: TimeInterval = 30,
        queue: DispatchQueue = DispatchQueue(label: "org.telegram.LinuxSystemProxy", qos: .utility)
    ) {
        self.bus = bus
        self.environment = environment
        self.limit = limit
        self.queue = queue
    }

    public func currentSettings() -> SystemProxySettings {
        guard bus == nil else { return SystemProxySettings() }
        let values = environment()
        return SystemProxySettings(
            proxy: Self.proxyValue(for: "https", in: values).map(Self.strippingUserInfo),
            proxyBypass: Self.noProxyValue(in: values)
        )
    }

    public func resolve(for url: URL) -> SystemProxyResolution {
        let request = LinuxProxyRequest()
        start(request, for: url)
        return request.wait(limit)
    }

    public func resolve(for url: URL, completion: @escaping @Sendable (SystemProxyResolution) -> Void) {
        let request = LinuxProxyRequest { [queue] result in queue.async { completion(result) } }
        queue.asyncAfter(deadline: .now() + limit) { request.finish(.unavailable) }
        start(request, for: url)
    }

    private func start(_ request: LinuxProxyRequest, for url: URL) {
        guard let target = Self.target(for: url) else { return request.finish(.direct) }
        guard let bus else { return request.finish(Self.resolveEnvironment(target, environment())) }
        bus.lookUpProxies(for: target.uri) { [environment] reply in
            switch reply {
            case let .proxies(entries): request.finish(Self.resolvePortal(entries))
            case .failed: request.finish(.unavailable)
            case .missing: request.finish(Self.resolveEnvironment(target, environment()))
            }
        }
    }
}

private extension LinuxSystemProxy {
    struct Target: Sendable {
        let scheme: String
        let host: String
        let uri: String
        let effectivePort: UInt16?
    }

    static func target(for url: URL) -> Target? {
        guard let rawHost = url.host, !rawHost.isEmpty,
              let rawScheme = url.scheme?.lowercased(), !rawScheme.isEmpty else { return nil }
        let scheme: String
        switch rawScheme {
        case "ws": scheme = "http"
        case "wss": scheme = "https"
        default: scheme = rawScheme
        }
        var host = rawHost
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty else { return nil }
        let uriHost = host.contains(":") ? "[\(host)]" : host
        let port = url.port
        let portText = port.map { ":\($0)" } ?? ""
        let effectivePort: UInt16?
        if let port {
            effectivePort = UInt16(exactly: port)
        } else {
            switch scheme {
            case "https": effectivePort = 443
            case "http": effectivePort = 80
            default: effectivePort = nil
            }
        }
        return Target(scheme: scheme, host: host, uri: "\(scheme)://\(uriHost)\(portText)/", effectivePort: effectivePort)
    }

    static func resolvePortal(_ entries: [String]) -> SystemProxyResolution {
        var sawUnusable = false
        for raw in entries.prefix(64) {
            if raw.count > 2048 {
                sawUnusable = true
                continue
            }
            guard let (scheme, rest) = splitScheme(raw) else {
                sawUnusable = true
                continue
            }
            switch scheme {
            case "direct":
                if rest.isEmpty { return sawUnusable ? .unavailable : .direct }
                sawUnusable = true
            case "socks", "socks5", "socks5h":
                if let endpoint = parseEndpoint(rest, defaultPort: 1080) {
                    return .socks5(endpoint)
                }
                sawUnusable = true
            default:
                sawUnusable = true
            }
        }
        return .unavailable
    }

    static func resolveEnvironment(_ target: Target, _ values: [String: String]) -> SystemProxyResolution {
        if matchesNoProxy(values, target: target) { return .direct }
        guard let value = proxyValue(for: target.scheme, in: values) else { return .direct }
        guard let (scheme, rest) = splitScheme(value),
              scheme == "socks" || scheme == "socks5" || scheme == "socks5h",
              let endpoint = parseEndpoint(rest, defaultPort: 1080) else { return .unavailable }
        return .socks5(endpoint)
    }

    static func proxyValue(for scheme: String, in values: [String: String]) -> String? {
        let keys: [String]
        switch scheme {
        case "https": keys = ["https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"]
        case "http": keys = ["http_proxy", "all_proxy", "ALL_PROXY"]
        default: keys = ["all_proxy", "ALL_PROXY"]
        }
        for key in keys {
            if let raw = values[key] {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    static func noProxyValue(in values: [String: String]) -> String? {
        for key in ["no_proxy", "NO_PROXY"] {
            if let raw = values[key] {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    static func matchesNoProxy(_ values: [String: String], target: Target) -> Bool {
        guard let raw = noProxyValue(in: values) else { return false }
        for token in raw.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            if let (rule, port) = parseNoProxyRule(String(token)), noProxyRule(rule, port: port, matches: target) {
                return true
            }
        }
        return false
    }

    enum NoProxyRule {
        case any
        case address([UInt8])
        case network([UInt8], Int)
        case name(String)
    }

    static func parseNoProxyRule(_ token: String) -> (NoProxyRule, UInt16?)? {
        if token == "*" { return (.any, nil) }
        if token.hasPrefix("[") {
            guard let close = token.firstIndex(of: "]") else { return nil }
            let inside = String(token[token.index(after: token.startIndex)..<close])
            guard let address = parseIP(inside) else { return nil }
            let remainder = token[token.index(after: close)...]
            if remainder.isEmpty { return (.address(address), nil) }
            guard remainder.hasPrefix(":"), let port = parsePort(String(remainder.dropFirst())) else { return nil }
            return (.address(address), port)
        }
        var dotted = token
        if dotted.hasSuffix(".") { dotted.removeLast() }
        if let rule = parseNoProxyAddress(dotted) { return (rule, nil) }
        if let colon = token.lastIndex(of: ":") {
            let portText = String(token[token.index(after: colon)...])
            guard !portText.isEmpty, isASCIIDigits(portText), let port = parsePort(portText) else { return nil }
            let base = String(token[..<colon])
            if base.contains(":") && !base.contains("/") && parseIPv6(base) != nil { return nil }
            guard let rule = parseNoProxyBase(base) else { return nil }
            return (rule, port)
        }
        guard let rule = parseNoProxyBase(token) else { return nil }
        return (rule, nil)
    }

    static func parseNoProxyBase(_ raw: String) -> NoProxyRule? {
        var base = raw
        if base.hasSuffix(".") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        if base.contains("/") {
            guard let (address, prefix) = parseCIDR(base) else { return nil }
            return .network(address, prefix)
        }
        if let address = parseIP(base) { return .address(address) }
        guard !base.contains(":"), !base.contains("["), !base.contains("]"),
              !base.contains("@"), !base.contains(",") else { return nil }
        if base.hasPrefix(".") { base.removeFirst() }
        guard !base.isEmpty, !base.hasPrefix(".") else { return nil }
        return .name(base.lowercased())
    }

    static func parseNoProxyAddress(_ raw: String) -> NoProxyRule? {
        if raw.contains("/") {
            guard let (address, prefix) = parseCIDR(raw) else { return nil }
            return .network(address, prefix)
        }
        guard let address = parseIP(raw) else { return nil }
        return .address(address)
    }

    static func noProxyRule(_ rule: NoProxyRule, port: UInt16?, matches target: Target) -> Bool {
        if let port {
            guard let targetPort = target.effectivePort, targetPort == port else { return false }
        }
        var host = target.host.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") { host.removeLast() }
        switch rule {
        case .any:
            return true
        case .address(let bytes):
            return parseIP(host) == bytes
        case .network(let bytes, let prefix):
            guard let address = parseIP(host), address.count == bytes.count else { return false }
            return matchesPrefix(address, bytes, prefix: prefix)
        case .name(let name):
            guard parseIP(host) == nil else { return false }
            return host == name || host.hasSuffix("." + name)
        }
    }

    static func matchesPrefix(_ address: [UInt8], _ network: [UInt8], prefix: Int) -> Bool {
        let fullBytes = prefix / 8
        let remainingBits = prefix % 8
        for index in 0..<fullBytes where address[index] != network[index] {
            return false
        }
        if remainingBits > 0 {
            let mask = UInt8((0xFF << (8 - remainingBits)) & 0xFF)
            if (address[fullBytes] & mask) != (network[fullBytes] & mask) { return false }
        }
        return true
    }

    static func splitScheme(_ entry: String) -> (String, String)? {
        guard let range = entry.range(of: "://") else { return nil }
        let scheme = entry[..<range.lowerBound].lowercased()
        guard !scheme.isEmpty else { return nil }
        return (scheme, String(entry[range.upperBound...]))
    }

    static func parseEndpoint(_ rest: String, defaultPort: UInt16) -> SystemProxyEndpoint? {
        guard !rest.isEmpty, !containsWhitespaceOrControl(rest) else { return nil }
        let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        var authority = String(rest[..<authorityEnd])
        guard !authority.isEmpty else { return nil }
        if let at = authority.lastIndex(of: "@") {
            authority = String(authority[authority.index(after: at)...])
        }
        guard !authority.isEmpty else { return nil }
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            let inside = String(authority[authority.index(after: authority.startIndex)..<close])
            guard parseIPv6(inside) != nil else { return nil }
            let remainder = authority[authority.index(after: close)...]
            if remainder.isEmpty { return SystemProxyEndpoint(host: inside, port: defaultPort) }
            guard remainder.hasPrefix(":"), let port = parsePort(String(remainder.dropFirst())) else { return nil }
            return SystemProxyEndpoint(host: inside, port: port)
        }
        guard !authority.contains("["), !authority.contains("]") else { return nil }
        if let colon = authority.firstIndex(of: ":") {
            guard authority[authority.index(after: colon)...].firstIndex(of: ":") == nil else { return nil }
            let host = String(authority[..<colon])
            let portText = String(authority[authority.index(after: colon)...])
            guard isValidHost(host), let port = parsePort(portText) else { return nil }
            return SystemProxyEndpoint(host: host, port: port)
        }
        guard isValidHost(authority) else { return nil }
        return SystemProxyEndpoint(host: authority, port: defaultPort)
    }

    static func containsWhitespaceOrControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
        }
    }

    static func isValidHost(_ host: String) -> Bool {
        !host.isEmpty && !containsWhitespaceOrControl(host)
    }

    static func parsePort(_ text: String) -> UInt16? {
        guard isASCIIDigits(text), let value = Int(text), value >= 1, value <= 65535 else { return nil }
        return UInt16(value)
    }

    static func isASCIIDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func parseIP(_ text: String) -> [UInt8]? {
        parseIPv4(text) ?? parseIPv6(text)
    }

    static func parseIPv4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var bytes: [UInt8] = []
        for part in parts {
            guard isASCIIDigits(String(part)) else { return nil }
            if part.count > 1 && part[part.startIndex] == "0" { return nil }
            guard let value = Int(part), value >= 0, value <= 255 else { return nil }
            bytes.append(UInt8(value))
        }
        return bytes
    }

    static func parseIPv6(_ text: String) -> [UInt8]? {
        guard !text.isEmpty, text.contains(":") else { return nil }
        let sides = text.components(separatedBy: "::")
        guard sides.count <= 2 else { return nil }
        let groups: [UInt16]
        if sides.count == 1 {
            guard let parsed = parseIPv6Side(sides[0], allowIPv4Tail: true), parsed.count == 8 else { return nil }
            groups = parsed
        } else {
            guard let left = parseIPv6Side(sides[0], allowIPv4Tail: false),
                  let right = parseIPv6Side(sides[1], allowIPv4Tail: true) else { return nil }
            let missing = 8 - left.count - right.count
            guard missing > 0 else { return nil }
            groups = left + Array(repeating: UInt16(0), count: missing) + right
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        for group in groups {
            bytes.append(UInt8(group >> 8))
            bytes.append(UInt8(group & 0xFF))
        }
        return bytes
    }

    static func parseIPv6Side(_ side: String, allowIPv4Tail: Bool) -> [UInt16]? {
        if side.isEmpty { return [] }
        let tokens = side.split(separator: ":", omittingEmptySubsequences: false)
        var groups: [UInt16] = []
        groups.reserveCapacity(tokens.count)
        for (index, token) in tokens.enumerated() {
            guard !token.isEmpty else { return nil }
            if allowIPv4Tail && index == tokens.count - 1 && token.contains(".") {
                guard let ipv4 = parseIPv4(String(token)) else { return nil }
                groups.append((UInt16(ipv4[0]) << 8) | UInt16(ipv4[1]))
                groups.append((UInt16(ipv4[2]) << 8) | UInt16(ipv4[3]))
            } else {
                guard token.count <= 4, token.allSatisfy({ $0.isHexDigit }) else { return nil }
                guard let value = UInt16(String(token), radix: 16) else { return nil }
                groups.append(value)
            }
        }
        return groups
    }

    static func parseCIDR(_ text: String) -> ([UInt8], Int)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let addressText = String(parts[0])
        let prefixText = String(parts[1])
        guard let address = parseIP(addressText) else { return nil }
        let maximum = address.count == 4 ? 32 : 128
        guard isASCIIDigits(prefixText), let prefix = Int(prefixText), prefix >= 0, prefix <= maximum else { return nil }
        return (address, prefix)
    }

    static func strippingUserInfo(_ value: String) -> String {
        if let schemeEnd = value.range(of: "://") {
            let authorityStart = schemeEnd.upperBound
            let tail = value[authorityStart...]
            let authorityEnd = tail.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? value.endIndex
            guard let at = value[..<authorityEnd].lastIndex(of: "@"), at >= authorityStart else { return value }
            return String(value[..<authorityStart]) + String(value[value.index(after: at)...])
        }
        let authorityEnd = value.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? value.endIndex
        guard let at = value[..<authorityEnd].lastIndex(of: "@") else { return value }
        return String(value[value.index(after: at)...])
    }
}

private final class LinuxProxyRequest: @unchecked Sendable {
    private let lock = NSLock()
    private let isDone = DispatchSemaphore(value: 0)
    private var completion: (@Sendable (SystemProxyResolution) -> Void)?
    private var result: SystemProxyResolution?

    init(_ completion: (@Sendable (SystemProxyResolution) -> Void)? = nil) { self.completion = completion }

    func finish(_ value: SystemProxyResolution) {
        let completion: (@Sendable (SystemProxyResolution) -> Void)? = lock.withLock {
            guard result == nil else { return nil }
            result = value
            defer { self.completion = nil }
            return self.completion
        }
        isDone.signal()
        completion?(value)
    }

    func wait(_ limit: TimeInterval) -> SystemProxyResolution {
        _ = isDone.wait(timeout: .now() + limit)
        return lock.withLock { result } ?? .unavailable
    }
}

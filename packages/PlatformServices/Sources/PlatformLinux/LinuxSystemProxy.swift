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
        guard let target = SystemProxyTarget(url) else { return request.finish(.direct) }
        guard let bus else { return request.finish(Self.resolveEnvironment(target, environment())) }
        bus.lookUpProxies(for: Self.portalURI(target, port: url.port)) { [environment] reply in
            switch reply {
            case let .proxies(entries): request.finish(Self.resolvePortal(entries))
            case .failed: request.finish(.unavailable)
            case .missing: request.finish(Self.resolveEnvironment(target, environment()))
            }
        }
    }
}

private extension LinuxSystemProxy {
    static func portalURI(_ target: SystemProxyTarget, port: Int?) -> String {
        let host = target.host.contains(":") ? "[\(target.host)]" : target.host
        return "\(target.scheme)://\(host)\(port.map { ":\($0)" } ?? "")/"
    }

    static func resolvePortal(_ entries: [String]) -> SystemProxyResolution {
        var sawUnusable = false
        for entry in entries.prefix(64) {
            if entry.count <= 2048 {
                if entry.lowercased() == "direct://" { return sawUnusable ? .unavailable : .direct }
                if let endpoint = SystemProxyEndpoint(socks: entry, needsScheme: true) { return .socks5(endpoint) }
            }
            sawUnusable = true
        }
        return .unavailable
    }

    static func resolveEnvironment(_ target: SystemProxyTarget, _ values: [String: String]) -> SystemProxyResolution {
        if matchesNoProxy(values, target: target) { return .direct }
        guard let value = proxyValue(for: target.scheme, in: values) else { return .direct }
        return SystemProxyEndpoint(socks: value, needsScheme: true).map(SystemProxyResolution.socks5) ?? .unavailable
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

    static func matchesNoProxy(_ values: [String: String], target: SystemProxyTarget) -> Bool {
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
            guard let address = IPAddressText.bytes(inside) else { return nil }
            let remainder = token[token.index(after: close)...]
            if remainder.isEmpty { return (.address(address), nil) }
            guard remainder.hasPrefix(":"), let port = UInt16(portText: remainder.dropFirst()) else { return nil }
            return (.address(address), port)
        }
        var dotted = token
        if dotted.hasSuffix(".") { dotted.removeLast() }
        if let rule = parseNoProxyAddress(dotted) { return (rule, nil) }
        if let colon = token.lastIndex(of: ":") {
            guard let port = UInt16(portText: token[colon...].dropFirst()) else { return nil }
            let base = String(token[..<colon])
            if base.contains(":") && !base.contains("/") && IPAddressText.version6(base) != nil { return nil }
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
        if let address = IPAddressText.bytes(base) { return .address(address) }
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
        guard let address = IPAddressText.bytes(raw) else { return nil }
        return .address(address)
    }

    static func noProxyRule(_ rule: NoProxyRule, port: UInt16?, matches target: SystemProxyTarget) -> Bool {
        if let port {
            guard target.port == port else { return false }
        }
        let host = target.name
        switch rule {
        case .any:
            return true
        case .address(let bytes):
            return IPAddressText.bytes(host) == bytes
        case .network(let bytes, let prefix):
            guard let address = IPAddressText.bytes(host), address.count == bytes.count else { return false }
            return matchesPrefix(address, bytes, prefix: prefix)
        case .name(let name):
            guard IPAddressText.bytes(host) == nil else { return false }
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

    static func parseCIDR(_ text: String) -> ([UInt8], Int)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let addressText = String(parts[0])
        let prefixText = String(parts[1])
        guard let address = IPAddressText.bytes(addressText) else { return nil }
        let maximum = address.count == 4 ? 32 : 128
        guard prefixText.allSatisfy({ $0.isASCII && $0.isNumber }), let prefix = Int(prefixText), prefix >= 0, prefix <= maximum else { return nil }
        return (address, prefix)
    }

    static func strippingUserInfo(_ value: String) -> String {
        let start = value.range(of: "://")?.upperBound ?? value.startIndex
        let authority = value[start...].prefix { !"/?#".contains($0) }
        guard let at = authority.lastIndex(of: "@") else { return value }
        return String(value[..<start] + value[at...].dropFirst())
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

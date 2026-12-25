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
            proxy: Self.proxyValue(for: "https", in: values).map(SystemProxyEndpoint.strippingUserInfo),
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

    public func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? {
        bus == nil ? nil : LinuxFileWatch(Self.settingsFiles(environment()), changed: changed)
    }

    private func start(_ request: LinuxProxyRequest, for url: URL) {
        guard let target = SystemProxyTarget(url) else { return request.finish(.direct) }
        guard let bus else { return request.finish(Self.resolveEnvironment(target, environment())) }
        bus.lookUpProxies(for: target.uri(port: url.port)) { [environment] reply in
            switch reply {
            case let .proxies(entries): request.finish(Self.resolvePortal(entries))
            case .failed: request.finish(.unavailable)
            case .missing: request.finish(Self.resolveEnvironment(target, environment()))
            }
        }
    }
}

private extension LinuxSystemProxy {
    static func settingsFiles(_ values: [String: String]) -> [String] {
        func folder(_ name: String) -> String? { values[name].flatMap { $0.hasPrefix("/") ? $0 : nil } }
        let settings = folder("XDG_CONFIG_HOME") ?? (folder("HOME") ?? NSHomeDirectory()) + "/.config"
        return ["/dconf/user", "/kioslaverc"].map { settings + $0 }
    }

    static func resolvePortal(_ entries: [String]) -> SystemProxyResolution {
        var http: SystemProxyEndpoint?, sawUnusable = false
        for entry in entries.prefix(64) {
            if entry.count <= 2048 {
                if entry.lowercased() == "direct://" { return SystemProxyResolution(http: http, skipsProxy: sawUnusable) }
                if let endpoint = SystemProxyEndpoint(socks: entry, needsScheme: true) { return .socks5(endpoint) }
                http = http ?? SystemProxyEndpoint(http: entry, needsScheme: true)
            }
            sawUnusable = true
        }
        return SystemProxyResolution(http: http, skipsProxy: true)
    }

    static func resolveEnvironment(_ target: SystemProxyTarget, _ values: [String: String]) -> SystemProxyResolution {
        if SystemProxyBypass.matches(target, list: noProxyValue(in: values), style: .environment) { return .direct }
        guard let value = proxyValue(for: target.scheme, in: values) else { return .direct }
        return SystemProxyEndpoint(socks: value, needsScheme: true).map(SystemProxyResolution.socks5) ?? SystemProxyResolution(http: SystemProxyEndpoint(http: value), skipsProxy: true)
    }

    static func proxyValue(for scheme: String, in values: [String: String]) -> String? {
        let keys: [String]
        switch scheme {
        case "https": keys = ["https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"]
        case "http": keys = ["http_proxy", "all_proxy", "ALL_PROXY"]
        default: keys = ["all_proxy", "ALL_PROXY"]
        }
        return firstValue(for: keys, in: values)
    }

    static func noProxyValue(in values: [String: String]) -> String? {
        firstValue(for: ["no_proxy", "NO_PROXY"], in: values)
    }

    static func firstValue(for keys: [String], in values: [String: String]) -> String? {
        for key in keys {
            if let value = values[key]?.trimmedNonEmpty { return value }
        }
        return nil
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

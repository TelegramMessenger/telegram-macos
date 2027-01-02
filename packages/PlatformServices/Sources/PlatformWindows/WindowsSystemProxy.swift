import Dispatch
import Foundation
import PlatformServices
import TelegramRust

public struct WindowsWinHTTPProxyResult: Equatable, Sendable {
    public let proxy: String?
    public let proxyBypass: String?

    public init(proxy: String? = nil, proxyBypass: String? = nil) {
        self.proxy = proxy
        self.proxyBypass = proxyBypass
    }
}

public protocol WindowsSystemProxyHost: Sendable {
    func currentUserProxyConfig() -> SystemProxySettings?
    func autoProxy(for url: String, autoDetect: Bool, autoConfigURL: String?) -> WindowsWinHTTPProxyResult?
    func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation?
}

public extension WindowsSystemProxyHost {
    func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
}

public final class WindowsSystemProxy: PlatformSystemProxy, Sendable {
    private let host: any WindowsSystemProxyHost
    private let queue: DispatchQueue

    public init(
        host: any WindowsSystemProxyHost,
        queue: DispatchQueue = DispatchQueue(
            label: "org.telegram.WindowsSystemProxy",
            qos: .userInitiated,
            attributes: .concurrent
        )
    ) {
        self.host = host
        self.queue = queue
    }

    private func currentSettings() -> SystemProxySettings {
        host.currentUserProxyConfig() ?? SystemProxySettings()
    }

    public func observeSettings(_ changed: @escaping @Sendable () -> Void) -> PlatformObservation? {
        var known = currentSettings()
        return host.observeSettings { [self] in
            let settings = currentSettings()
            guard settings != known else { return }
            known = settings
            changed()
        }
    }

    public func resolve(for url: URL) -> SystemProxyResolution {
        guard let settings = host.currentUserProxyConfig() else { return .direct }

        let autoConfigURL = settings.autoConfigURL?.trimmedNonEmpty

        if settings.autoDetect || autoConfigURL != nil {
            if let autoResult = host.autoProxy(
                for: url.absoluteString,
                autoDetect: settings.autoDetect,
                autoConfigURL: autoConfigURL
            ) {
                return Self.resolve(
                    url: url,
                    proxy: autoResult.proxy,
                    proxyBypass: autoResult.proxyBypass
                )
            }
            if autoConfigURL != nil, settings.proxy?.isEmpty ?? true {
                return .unavailable
            }
        }

        return Self.resolve(
            url: url,
            proxy: settings.proxy,
            proxyBypass: settings.proxyBypass
        )
    }

    public func resolve(
        for url: URL,
        completion: @escaping @Sendable (SystemProxyResolution) -> Void
    ) {
        queue.async { [self] in
            completion(self.resolve(for: url))
        }
    }

    private static func resolve(
        url: URL,
        proxy: String?,
        proxyBypass: String?
    ) -> SystemProxyResolution {
        guard let target = SystemProxyTarget(url),
              !SystemProxyBypass.matches(target, list: proxyBypass, style: .windows),
              let proxy else {
            return .direct
        }
        return parseProxyString(proxy, scheme: target.scheme)
    }

    public static func parseProxyString(_ raw: String, scheme: String = "https") -> SystemProxyResolution {
        var req: [UInt8] = []
        req.reserveCapacity(8 + scheme.utf8.count + raw.utf8.count)
        for text in [scheme, raw] {
            let len = UInt32(text.utf8.count)
            req.append(contentsOf: [UInt8(truncatingIfNeeded: len), UInt8(truncatingIfNeeded: len >> 8), UInt8(truncatingIfNeeded: len >> 16), UInt8(truncatingIfNeeded: len >> 24)])
            req.append(contentsOf: text.utf8)
        }
        guard let bytes = telegram_proxy_rules_endpoint(3, req, req.count).bytes, !bytes.isEmpty else {
            return .unavailable
        }
        switch bytes[0] {
        case 0: return .direct
        case 1 where bytes.count >= 3:
            return .socks5(SystemProxyEndpoint(host: String(decoding: bytes[3...], as: UTF8.self), port: UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)))
        case 2 where bytes.count >= 3:
            return .http(SystemProxyEndpoint(host: String(decoding: bytes[3...], as: UTF8.self), port: UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)))
        default: return .unavailable
        }
    }
}

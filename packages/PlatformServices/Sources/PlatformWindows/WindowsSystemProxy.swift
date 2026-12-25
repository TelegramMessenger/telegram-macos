import Dispatch
import Foundation
import PlatformServices
#if os(Windows)
import CWinHTTP
import WinSDK
#endif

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
    func defaultProxyConfig() -> WindowsWinHTTPProxyResult?
    func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation?
}

public extension WindowsSystemProxyHost {
    func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }

    func defaultProxyConfig() -> WindowsWinHTTPProxyResult? {
        nil
    }
}

public final class WindowsSystemProxy: PlatformSystemProxy, Sendable {
    public static let system = WindowsSystemProxy(host: makeSystemHost())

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

    public func currentSettings() -> SystemProxySettings {
        if let settings = host.currentUserProxyConfig() {
            return settings
        }
        if let fallback = host.defaultProxyConfig() {
            return SystemProxySettings(
                autoDetect: false,
                autoConfigURL: nil,
                proxy: fallback.proxy,
                proxyBypass: fallback.proxyBypass
            )
        }
        return SystemProxySettings()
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
        guard let settings = host.currentUserProxyConfig() else {
            guard let fallback = host.defaultProxyConfig() else {
                return .direct
            }
            return Self.resolve(url: url, proxy: fallback.proxy, proxyBypass: fallback.proxyBypass)
        }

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
        var http: SystemProxyEndpoint?, skipsProxy = false
        for rawEntry in raw.split(separator: ";") {
            guard let entry = rawEntry.trimmedNonEmpty else { continue }

            let tokens = entry.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let first = tokens.first else { continue }
            let directive = first.uppercased()

            if directive == "SOCKS5" || directive == "SOCKS" {
                if tokens.count >= 2, let endpoint = SystemProxyEndpoint(socks: tokens[1]) {
                    return .socks5(endpoint)
                }
                skipsProxy = true
                continue
            }

            if ["PROXY", "HTTP", "HTTPS", "SOCKS4", "SOCKS4A"].contains(directive) {
                if tokens.count >= 2, directive == "PROXY" || directive == "HTTP" { http = http ?? SystemProxyEndpoint(http: tokens[1]) }
                skipsProxy = true
                continue
            }

            for token in tokens {
                if token.uppercased() == "DIRECT" {
                    return SystemProxyResolution(http: http, skipsProxy: skipsProxy)
                }

                if let equalsIndex = token.firstIndex(of: "=") {
                    let kind = token[..<equalsIndex].lowercased()
                    let value = String(token[token.index(after: equalsIndex)...])
                    let isSocks = kind == "socks" || kind == "socks5" || kind == "socks5h"
                    if isSocks, let endpoint = SystemProxyEndpoint(socks: value) {
                        return .socks5(endpoint)
                    }
                    if kind == scheme { http = http ?? SystemProxyEndpoint(http: value) }
                    skipsProxy = skipsProxy || isSocks || kind == scheme
                    continue
                }

                if let endpoint = SystemProxyEndpoint(socks: token, needsScheme: true) {
                    return .socks5(endpoint)
                }
                http = http ?? SystemProxyEndpoint(http: token)
                skipsProxy = true
            }
        }

        return SystemProxyResolution(http: http, skipsProxy: skipsProxy)
    }

    private static func makeSystemHost() -> any WindowsSystemProxyHost {
        #if os(Windows)
        WinHTTPSystemProxyHost()
        #else
        UnavailableWindowsSystemProxyHost()
        #endif
    }
}

private struct UnavailableWindowsSystemProxyHost: WindowsSystemProxyHost {
    func currentUserProxyConfig() -> SystemProxySettings? { nil }
    func autoProxy(for url: String, autoDetect: Bool, autoConfigURL: String?) -> WindowsWinHTTPProxyResult? { nil }
    func defaultProxyConfig() -> WindowsWinHTTPProxyResult? { nil }
}

#if os(Windows)
private struct WinHTTPSystemProxyHost: WindowsSystemProxyHost {
    private final class ProxyResolverWaiter: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        var succeeded = false
    }

    private final class ProxyResolverRegistry: @unchecked Sendable {
        static let shared = ProxyResolverRegistry()

        private let lock = NSLock()
        private var nextID: UInt = 1
        private var waiters: [UInt: ProxyResolverWaiter] = [:]

        func register(_ waiter: ProxyResolverWaiter) -> DWORD_PTR {
            lock.lock()
            defer { lock.unlock() }
            var id = nextID
            nextID &+= 1
            if nextID == 0 {
                nextID = 1
            }
            while waiters[id] != nil {
                id &+= 1
                if id == 0 {
                    id = 1
                }
            }
            waiters[id] = waiter
            return DWORD_PTR(id)
        }

        func complete(id: DWORD_PTR, succeeded: Bool) {
            let waiter: ProxyResolverWaiter?
            lock.lock()
            waiter = waiters.removeValue(forKey: UInt(id))
            lock.unlock()
            guard let waiter else { return }
            waiter.succeeded = succeeded
            waiter.semaphore.signal()
        }

        func remove(id: DWORD_PTR) {
            lock.lock()
            _ = waiters.removeValue(forKey: UInt(id))
            lock.unlock()
        }
    }

    func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation? {
        WindowsRegistryWatch(#"Software\Microsoft\Windows\CurrentVersion\Internet Settings"#)?.follow(changed)
    }

    func currentUserProxyConfig() -> SystemProxySettings? {
        var config = WINHTTP_CURRENT_USER_IE_PROXY_CONFIG()
        guard WinHttpGetIEProxyConfigForCurrentUser(&config) else { return nil }
        defer {
            if let ptr = config.lpszAutoConfigUrl { _ = GlobalFree(ptr) }
            if let ptr = config.lpszProxy { _ = GlobalFree(ptr) }
            if let ptr = config.lpszProxyBypass { _ = GlobalFree(ptr) }
        }
        return SystemProxySettings(
            autoDetect: config.fAutoDetect.boolValue,
            autoConfigURL: Self.decodeWideString(config.lpszAutoConfigUrl),
            proxy: Self.decodeWideString(config.lpszProxy),
            proxyBypass: Self.decodeWideString(config.lpszProxyBypass)
        )
    }

    func autoProxy(
        for url: String,
        autoDetect: Bool,
        autoConfigURL: String?
    ) -> WindowsWinHTTPProxyResult? {
        guard let session = "Telegram".withCString(encodedAs: UTF16.self, { userAgent in
            WinHttpOpen(
                userAgent,
                DWORD(WINHTTP_ACCESS_TYPE_NO_PROXY),
                nil,
                nil,
                DWORD(WINHTTP_FLAG_ASYNC)
            )
        }) else {
            return nil
        }
        defer { _ = WinHttpCloseHandle(session) }

        if let result = queryAutoProxy(
            session: session,
            url: url,
            autoDetect: autoDetect,
            autoConfigURL: autoConfigURL
        ) {
            return result
        }

        if autoDetect, let autoConfigURL {
            return queryAutoProxy(
                session: session,
                url: url,
                autoDetect: false,
                autoConfigURL: autoConfigURL
            )
        }
        return nil
    }

    func defaultProxyConfig() -> WindowsWinHTTPProxyResult? {
        var proxyInfo = WINHTTP_PROXY_INFO()
        guard WinHttpGetDefaultProxyConfiguration(&proxyInfo) else { return nil }
        defer {
            if let ptr = proxyInfo.lpszProxy { _ = GlobalFree(ptr) }
            if let ptr = proxyInfo.lpszProxyBypass { _ = GlobalFree(ptr) }
        }
        if proxyInfo.dwAccessType == DWORD(WINHTTP_ACCESS_TYPE_NO_PROXY) {
            return WindowsWinHTTPProxyResult(proxy: nil, proxyBypass: nil)
        }
        return WindowsWinHTTPProxyResult(
            proxy: Self.decodeWideString(proxyInfo.lpszProxy),
            proxyBypass: Self.decodeWideString(proxyInfo.lpszProxyBypass)
        )
    }

    private func queryAutoProxy(
        session: HINTERNET,
        url: String,
        autoDetect: Bool,
        autoConfigURL: String?
    ) -> WindowsWinHTTPProxyResult? {
        guard autoDetect || autoConfigURL != nil else {
            return nil
        }

        var resolver: HINTERNET?
        guard WinHttpCreateProxyResolver(session, &resolver) == DWORD(ERROR_SUCCESS),
              let resolver else {
            return nil
        }
        defer { _ = WinHttpCloseHandle(resolver) }

        let callback: WINHTTP_STATUS_CALLBACK = { _, rawContext, status, _, _ in
            guard rawContext != 0 else {
                return
            }
            if status == DWORD(WINHTTP_CALLBACK_STATUS_GETPROXYFORURL_COMPLETE) {
                ProxyResolverRegistry.shared.complete(id: rawContext, succeeded: true)
            } else if status == DWORD(WINHTTP_CALLBACK_STATUS_REQUEST_ERROR) {
                ProxyResolverRegistry.shared.complete(id: rawContext, succeeded: false)
            }
        }

        _ = WinHttpSetStatusCallback(
            resolver,
            callback,
            DWORD(WINHTTP_CALLBACK_STATUS_GETPROXYFORURL_COMPLETE) | DWORD(WINHTTP_CALLBACK_STATUS_REQUEST_ERROR),
            0
        )
        defer {
            _ = WinHttpSetStatusCallback(
                resolver,
                nil,
                DWORD(WINHTTP_CALLBACK_FLAG_ALL_NOTIFICATIONS),
                0
            )
        }

        return url.withCString(encodedAs: UTF16.self) { urlPointer in
            let invoke: (UnsafePointer<WCHAR>?) -> WindowsWinHTTPProxyResult? = { pacPointer in
                var options = WINHTTP_AUTOPROXY_OPTIONS()
                var flags: DWORD = 0
                if autoDetect {
                    flags |= DWORD(WINHTTP_AUTOPROXY_AUTO_DETECT)
                    options.dwAutoDetectFlags = DWORD(
                        WINHTTP_AUTO_DETECT_TYPE_DHCP | WINHTTP_AUTO_DETECT_TYPE_DNS_A
                    )
                }
                if let pacPointer {
                    flags |= DWORD(WINHTTP_AUTOPROXY_CONFIG_URL)
                    options.lpszAutoConfigUrl = pacPointer
                }
                options.dwFlags = flags
                options.fAutoLogonIfChallenged = false

                let waiter = ProxyResolverWaiter()
                let contextID = ProxyResolverRegistry.shared.register(waiter)
                defer { ProxyResolverRegistry.shared.remove(id: contextID) }

                let requestStatus = WinHttpGetProxyForUrlEx(
                    resolver,
                    urlPointer,
                    &options,
                    contextID
                )

                if requestStatus == DWORD(ERROR_IO_PENDING) {
                    let waitResult = waiter.semaphore.wait(timeout: .now() + .seconds(30))
                    guard waitResult == .success, waiter.succeeded else {
                        return nil
                    }
                } else if requestStatus != DWORD(ERROR_SUCCESS) {
                    return nil
                }

                var proxyResult = WINHTTP_PROXY_RESULT()
                guard WinHttpGetProxyResult(resolver, &proxyResult) == DWORD(ERROR_SUCCESS) else {
                    return nil
                }
                defer { WinHttpFreeProxyResult(&proxyResult) }

                return Self.formatProxyResult(proxyResult)
            }

            if let autoConfigURL {
                return autoConfigURL.withCString(encodedAs: UTF16.self) { pacPointer in
                    invoke(pacPointer)
                }
            }
            return invoke(nil)
        }
    }

    private static func formatProxyResult(_ proxyResult: WINHTTP_PROXY_RESULT) -> WindowsWinHTTPProxyResult? {
        guard proxyResult.cEntries > 0, let entriesPointer = proxyResult.pEntries else {
            return nil
        }

        let count = Int(proxyResult.cEntries)
        var formattedEntries: [String] = []
        formattedEntries.reserveCapacity(count)

        for index in 0..<count {
            let entry = entriesPointer[index]
            if entry.fBypass.boolValue || !entry.fProxy.boolValue {
                formattedEntries.append("DIRECT")
                continue
            }

            guard let rawHost = decodeWideString(entry.pwszProxy), entry.ProxyPort > 0 else {
                formattedEntries.append("PROXY")
                continue
            }

            let endpoint = "\(IPAddressText.bracketed(rawHost)):\(entry.ProxyPort)"
            switch entry.ProxyScheme {
            case INTERNET_SCHEME(INTERNET_SCHEME_SOCKS): formattedEntries.append("SOCKS \(endpoint)")
            case INTERNET_SCHEME(INTERNET_SCHEME_HTTPS): formattedEntries.append("HTTPS \(endpoint)")
            default: formattedEntries.append("PROXY \(endpoint)")
            }
        }

        return WindowsWinHTTPProxyResult(
            proxy: formattedEntries.joined(separator: "; "),
            proxyBypass: nil
        )
    }

    private static func decodeWideString(_ pointer: LPWSTR?) -> String? {
        guard let pointer else { return nil }
        let string = String(decodingCString: pointer, as: UTF16.self)
        return string.isEmpty ? nil : string
    }
}
#endif

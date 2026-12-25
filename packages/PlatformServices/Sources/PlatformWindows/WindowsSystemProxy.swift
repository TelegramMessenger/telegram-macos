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
}

public extension WindowsSystemProxyHost {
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

    public func resolve(for url: URL) -> SystemProxyResolution {
        guard let settings = host.currentUserProxyConfig() else {
            guard let fallback = host.defaultProxyConfig() else {
                return .direct
            }
            return Self.resolve(url: url, proxy: fallback.proxy, proxyBypass: fallback.proxyBypass)
        }

        let autoConfigURL = settings.autoConfigURL?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty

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
            if autoConfigURL != nil, settings.proxy?.nonEmpty == nil {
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
        if shouldBypass(url: url, bypassList: proxyBypass) {
            return .direct
        }
        guard let proxy else {
            return .direct
        }
        return parseProxyString(proxy, scheme: url.scheme?.lowercased() ?? "https")
    }

    public static func parseProxyString(_ raw: String, scheme: String = "https") -> SystemProxyResolution {
        var skipsProxy = false
        for rawEntry in raw.split(separator: ";") {
            let entry = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }

            let tokens = entry.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let first = tokens.first else { continue }
            let directive = first.uppercased()

            if directive == "SOCKS5" || directive == "SOCKS" {
                if tokens.count >= 2, let endpoint = parseEndpoint(tokens[1]) {
                    return .socks5(endpoint)
                }
                skipsProxy = true
                continue
            }

            if directive == "PROXY"
                || directive == "HTTP"
                || directive == "HTTPS"
                || directive == "SOCKS4"
                || directive == "SOCKS4A" {
                skipsProxy = true
                continue
            }

            for token in tokens {
                if token.uppercased() == "DIRECT" {
                    return skipsProxy ? .unavailable : .direct
                }

                if let equalsIndex = token.firstIndex(of: "=") {
                    let kind = token[..<equalsIndex].lowercased()
                    let value = String(token[token.index(after: equalsIndex)...])
                    let isSocks = kind == "socks" || kind == "socks5" || kind == "socks5h"
                    if isSocks, let endpoint = parseEndpoint(value) {
                        return .socks5(endpoint)
                    }
                    skipsProxy = skipsProxy || isSocks || kind == scheme
                    continue
                }

                if token.contains("://"), let endpoint = parseEndpoint(token) {
                    return .socks5(endpoint)
                }
                skipsProxy = true
            }
        }

        return skipsProxy ? .unavailable : .direct
    }

    public static func parseEndpoint(_ raw: String) -> SystemProxyEndpoint? {
        var authority = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authority.isEmpty else { return nil }

        if let schemeRange = authority.range(of: "://") {
            let scheme = authority[..<schemeRange.lowerBound].lowercased()
            guard scheme == "socks" || scheme == "socks5" || scheme == "socks5h" else {
                return nil
            }
            authority = String(authority[schemeRange.upperBound...])
            if let cutIndex = authority.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
                authority = String(authority[..<cutIndex])
            }
            if let atIndex = authority.lastIndex(of: "@") {
                authority = String(authority[authority.index(after: atIndex)...])
            }
        }

        guard !authority.isEmpty,
              !authority.contains(where: \.isWhitespace),
              !authority.contains("/"),
              !authority.contains("?"),
              !authority.contains("#") else {
            return nil
        }

        if authority.hasPrefix("[") {
            guard let closeBracket = authority.firstIndex(of: "]") else {
                return nil
            }
            let host = String(authority[authority.index(after: authority.startIndex)..<closeBracket])
            let remainder = authority[authority.index(after: closeBracket)...]
            guard !host.isEmpty,
                  remainder.hasPrefix(":"),
                  let port = parsePort(String(remainder.dropFirst())) else {
                return nil
            }
            return SystemProxyEndpoint(host: host, port: port)
        }

        guard let colonIndex = authority.firstIndex(of: ":"),
              colonIndex == authority.lastIndex(of: ":") else {
            return nil
        }

        let host = String(authority[..<colonIndex])
        let portString = String(authority[authority.index(after: colonIndex)...])
        guard !host.isEmpty, let port = parsePort(portString) else {
            return nil
        }
        return SystemProxyEndpoint(host: host, port: port)
    }

    public static func shouldBypass(url: URL, bypassList: String?) -> Bool {
        guard let bypassList = bypassList?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bypassList.isEmpty,
              let rawHost = url.host,
              !rawHost.isEmpty else {
            return false
        }

        let host = normalizeHost(rawHost)
        let scheme = url.scheme?.lowercased()
        let port = effectivePort(for: url)

        let rules = bypassList.split { $0 == ";" || $0.isWhitespace }
        for rawRule in rules {
            if matchesBypassRule(String(rawRule), host: host, scheme: scheme, port: port) {
                return true
            }
        }
        return false
    }

    private static func matchesBypassRule(
        _ rawRule: String,
        host: String,
        scheme: String?,
        port: UInt16?
    ) -> Bool {
        var rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rule.isEmpty else { return false }

        if rule == "<local>" {
            if host.contains(":") {
                return isIPv6Loopback(host)
            }
            return !host.contains(".")
        }

        if let schemeRange = rule.range(of: "://") {
            let ruleScheme = String(rule[..<schemeRange.lowerBound])
            guard scheme == ruleScheme else { return false }
            rule = String(rule[schemeRange.upperBound...])
        }

        if let slashIndex = rule.firstIndex(of: "/") {
            rule = String(rule[..<slashIndex])
        }

        var ruleHost = rule
        var rulePort: UInt16?

        if rule.hasPrefix("[") {
            guard let closeBracket = rule.firstIndex(of: "]") else { return false }
            ruleHost = String(rule[rule.index(after: rule.startIndex)..<closeBracket])
            let remainder = rule[rule.index(after: closeBracket)...]
            if !remainder.isEmpty {
                guard remainder.hasPrefix(":"),
                      let parsedPort = parsePort(String(remainder.dropFirst())) else {
                    return false
                }
                rulePort = parsedPort
            }
        } else if let colonIndex = rule.firstIndex(of: ":"),
                  colonIndex == rule.lastIndex(of: ":") {
            let candidatePort = String(rule[rule.index(after: colonIndex)...])
            if let parsedPort = parsePort(candidatePort) {
                ruleHost = String(rule[..<colonIndex])
                rulePort = parsedPort
            }
        }

        if let rulePort, port != rulePort {
            return false
        }

        if ruleHost.hasSuffix(".") {
            ruleHost.removeLast()
        }
        guard !ruleHost.isEmpty else { return false }

        if ruleHost.hasPrefix(".") {
            return host.hasSuffix(ruleHost)
        }

        if ruleHost.contains("*") || ruleHost.contains("?") {
            return wildcardMatch(pattern: ruleHost, text: host)
        }

        return host == ruleHost
    }

    private static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    private static func effectivePort(for url: URL) -> UInt16? {
        if let port = url.port {
            return UInt16(exactly: port)
        }
        switch url.scheme?.lowercased() {
        case "https":
            return 443
        case "http":
            return 80
        default:
            return nil
        }
    }

    private static func isIPv6Loopback(_ host: String) -> Bool {
        host == "::1"
            || host == "0:0:0:0:0:0:0:1"
            || host == "0000:0000:0000:0000:0000:0000:0000:0001"
    }

    private static func parsePort(_ string: String) -> UInt16? {
        guard !string.isEmpty,
              string.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = UInt16(string),
              port > 0 else {
            return nil
        }
        return port
    }

    private static func wildcardMatch(pattern: String, text: String) -> Bool {
        let p = Array(pattern)
        let t = Array(text)
        var pi = 0
        var ti = 0
        var starIndex: Int?
        var matchIndex = 0

        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                pi += 1
                ti += 1
            } else if pi < p.count && p[pi] == "*" {
                starIndex = pi
                matchIndex = ti
                pi += 1
            } else if let star = starIndex {
                pi = star + 1
                matchIndex += 1
                ti = matchIndex
            } else {
                return false
            }
        }

        while pi < p.count && p[pi] == "*" {
            pi += 1
        }

        return pi == p.count
    }

    private static func makeSystemHost() -> any WindowsSystemProxyHost {
        #if os(Windows)
        WinHTTPSystemProxyHost()
        #else
        UnavailableWindowsSystemProxyHost()
        #endif
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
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

            let host: String
            if rawHost.contains(":") && !(rawHost.hasPrefix("[") && rawHost.hasSuffix("]")) {
                host = "[\(rawHost)]"
            } else {
                host = rawHost
            }

            let endpoint = "\(host):\(entry.ProxyPort)"
            if entry.ProxyScheme == INTERNET_SCHEME(INTERNET_SCHEME_SOCKS) {
                formattedEntries.append("SOCKS \(endpoint)")
            } else {
                formattedEntries.append("PROXY \(endpoint)")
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

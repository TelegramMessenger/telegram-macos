import Foundation
import TelegramCore
import TelegramLinks

enum ProxyClipboardInput: Equatable {
    case telegram(String)
    case socks5(host: String, port: Int32, user: String?, password: String?)

    var server: ProxyServerSettings? {
        switch self {
        case let .telegram(link): return proxySettings(from: link).0.flatMap { !$0.host.isEmpty && (1 ... 65535).contains($0.port) ? $0 : nil }
        case let .socks5(host, port, user, password): return ProxyServerSettings(host: host, port: port, connection: .socks5(username: user, password: password))
        }
    }

    init?(_ clipboard: String) {
        guard clipboard.utf8.count <= 8192 else { return nil }
        let text = clipboard.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheme = "socks5://"
        if text.prefix(scheme.count).lowercased() == scheme {
            self.init(authority: text.dropFirst(scheme.count))
            return
        }
        guard let link = URLComponents(string: text), link.user == nil, link.password == nil,
              link.port == nil, link.fragment == nil, let host = link.host?.lowercased(),
              let query = link.percentEncodedQuery else { return nil }
        let telegram = link.scheme?.lowercased() == "tg" && link.path.isEmpty
        let shortLink = link.scheme?.lowercased() == "https" && isTelegramWebHost(host) && link.path.hasPrefix("/")
        let kind = telegram ? host : shortLink ? String(link.path.dropFirst()) : ""
        guard ["socks", "proxy", "webproxy"].contains(kind) else { return nil }
        self = .telegram("tg://" + kind + "?" + query)
    }

    private init?(authority: Substring) {
        let value = authority.last == "/" ? authority.dropLast() : authority
        guard !value.contains(where: { $0.isWhitespace || "/?#\\".contains($0) }) else { return nil }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count <= 2, let endpoint = parts.last, let colon = endpoint.lastIndex(of: ":") else { return nil }
        let digits = endpoint[endpoint.index(after: colon)...]
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let port = UInt16(digits), port > 0 else { return nil }
        let address = endpoint[..<colon]
        let host: String
        if address.first == "[", address.last == "]" {
            host = String(address.dropFirst().dropLast())
            guard Self.ipv6(host) else { return nil }
        } else {
            let labels = address.split(separator: ".", omittingEmptySubsequences: false)
            guard !address.isEmpty, address.utf8.count <= 253, labels.allSatisfy({ label in
                (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }) else { return nil }
            if address.allSatisfy({ $0.isNumber || $0 == "." }) {
                guard labels.count == 4, labels.allSatisfy({ label in
                    UInt8(label) != nil && (label.count == 1 || label.first != "0")
                }) else { return nil }
            }
            host = String(address)
        }
        var user: String?, password: String?
        if parts.count == 2 {
            let auth = parts[0].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = auth.first, let username = Self.credential(first),
                  !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            user = username
            if auth.count == 2 {
                guard let secret = Self.credential(auth[1]) else { return nil }
                password = secret
            }
        }
        self = .socks5(host: host, port: Int32(port), user: user, password: password)
    }

    private static func credential(_ value: Substring) -> String? {
        guard let decoded = value.removingPercentEncoding, (1...255).contains(decoded.utf8.count),
              decoded.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return decoded
    }

    private static func ipv6(_ host: String) -> Bool {
        let sides = host.components(separatedBy: "::")
        guard sides.count <= 2 else { return false }
        let groups = sides.filter { !$0.isEmpty }.flatMap { $0.split(separator: ":", omittingEmptySubsequences: false) }
        guard sides.count == 2 ? groups.count < 8 : groups.count == 8 else { return false }
        return groups.allSatisfy { (1...4).contains($0.count) && $0.allSatisfy(\.isHexDigit) }
    }
}

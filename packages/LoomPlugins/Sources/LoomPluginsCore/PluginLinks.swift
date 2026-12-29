import Foundation

package enum LoomPluginLinks {
    package static func grant(for url: URL, grants: Set<String>) -> String? {
        if url.scheme?.lowercased() == "tg" { return grants.contains("links:telegram") ? "links:telegram" : nil }
        guard let host = url.host?.lowercased() else { return nil }
        if telegramWebHost(host), grants.contains("links:telegram") { return "links:telegram" }
        let exact = "links:" + host
        if grants.contains(exact) { return exact }
        return grants.contains("links:*") ? "links:*" : nil
    }

    package static func isTelegram(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "tg" { return true }
        return url.host.map { telegramWebHost($0.lowercased()) } ?? false
    }

    static func telegramWebHost(_ host: String) -> Bool {
        ["t.me", "telegram.me", "telegram.dog"].contains(host)
    }

    package static func telegramLink(_ text: String, host: String, allowSlashPath: Bool = false, maxBytes: Int) -> URLComponents? {
        guard text.utf8.count <= maxBytes, let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "tg", parts.host?.lowercased() == host,
              parts.path.isEmpty || (allowSlashPath && parts.path == "/"),
              parts.fragment == nil, parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        return parts
    }

    package static func validatedExternalURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 2048,
              raw.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value != 92 }),
              let parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(),
              parts.user == nil, parts.password == nil,
              let url = parts.url else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = parts.host?.lowercased(), LoomPluginManifest.domain(host) else { return nil }
            return url
        case "tg":
            guard let command = parts.host?.lowercased(), (1...32).contains(command.utf8.count),
                  command.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45 }),
                  command != "plugin", parts.fragment == nil, parts.port == nil else { return nil }
            return url
        default:
            return nil
        }
    }
}

import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import TelegramCore

extension ProxyServerSettings {
    var kind: String {
        switch connection {
        case .socks5: return "socks5"
        case .mtp: return "mtp"
        case .web: return "web"
        }
    }

    var link: String {
        guard !host.isEmpty, port > 0 else { return "" }
        var link = URLComponents()
        (link.scheme, link.queryItems) = ("tg", [URLQueryItem(name: "server", value: host), URLQueryItem(name: "port", value: String(port))])
        switch connection {
        case let .mtp(secret) where !secret.isEmpty:
            link.host = "proxy"
            link.queryItems?.append(URLQueryItem(name: "secret", value: secret.map { String(format: "%02x", $0) }.joined()))
        case .mtp: return ""
        case let .socks5(user, password):
            link.host = "socks"
            if let user { link.queryItems?.append(URLQueryItem(name: "user", value: user)) }
            if let password { link.queryItems?.append(URLQueryItem(name: "pass", value: password)) }
        case .web: return webProxySettingsLink(self) ?? ""
        }
        return link.string?.replacingOccurrences(of: "+", with: "%2B") ?? ""
    }
}

struct ClientProxyDraft {
    let fields: LoomProxyFields
    let secret: String
    let password: String

    private var host: String { fields.host.trimmingCharacters(in: .whitespaces) }

    static func opened(_ server: ProxyServerSettings) -> (state: [String: Value], secret: String, password: String) {
        var state: [String: Value] = ["savedKind": .string(server.kind), "kind": .string(server.kind), "host": .string(server.webProxyAddress ?? server.host), "port": .string(String(server.port))]
        switch server.connection {
        case let .socks5(user, password):
            (state["username"], state["hasPassword"]) = (user.map { .string($0) } ?? .null, .bool(password != nil))
            return (state, "", password ?? "")
        case let .mtp(secret): return (state, MTProxySecret.parseData(secret)?.serializeToString() ?? "", "")
        case let .web(secret, _): return (state, webProxySecretString(secret), "")
        }
    }

    var server: ProxyServerSettings? {
        let port = Int32(fields.port) ?? 0, user = fields.username ?? "", password = fields.hasPassword ? password : ""
        switch fields.kind {
        case "web": return makeWebProxySettings(address: host, secret: secret)
        case "mtp": return MTProxySecret.parse(secret).map { ProxyServerSettings(host: host, port: port, connection: .mtp(secret: $0.serialize())) }
        default: return ProxyServerSettings(host: host, port: port, connection: user.isEmpty && password.isEmpty ? .socks5(username: nil, password: nil) : .socks5(username: user, password: password))
        }
    }

    static func mistake(_ field: String, _ kind: String) -> String {
        switch (field, kind) {
        case ("host", "web"): return "ProxySettings.Web.InvalidHost"
        case ("host", _): return "ProxySettings.Error.Server"
        case ("port", _): return "ProxySettings.Error.Port"
        case (_, "web"): return "ProxySettings.Web.InvalidSecret"
        default: return "ProxySettings.IncorrectSecret"
        }
    }

    func verdict(on saved: ProxyServerSettings?) -> Value {
        let isWeb = fields.kind == "web", address = isWeb && canonicalWebProxyAddress(host) != nil, key = isWeb ? parseWebProxySecret(secret) != nil : MTProxySecret.parse(secret) != nil
        return ["kind": .string(fields.kind), "host": .string(host), "port": .int(isWeb ? 443 : Int(fields.port) ?? 0), "changed": .bool(server?.link != saved?.link), "secretEmpty": .bool(secret.isEmpty),
                "passwordEmpty": .bool(password.isEmpty), "addressParsed": .bool(address), "secretParsed": .bool(key), "convertedAddressValid": .bool(address), "convertedSecretValid": .bool(key)]
    }
}

enum ClientProxyChange {
    case enable, disable, calls(Bool), connect(ProxyServerSettings), remove(ProxyServerSettings), save(ProxyServerSettings, over: ProxyServerSettings?)

    func apply(to settings: inout ProxySettings) {
        switch self {
        case .enable:
            settings.activeServer = settings.activeServer ?? settings.servers.first
            settings.enabled = settings.activeServer != nil
        case .disable: settings.enabled = false
        case let .calls(on): settings.useForCalls = on
        case let .connect(server): (settings.activeServer, settings.enabled) = (server, true)
        case let .remove(server):
            settings.servers.removeAll { $0 == server }
            if settings.activeServer == server { (settings.activeServer, settings.enabled) = (nil, false) }
        case let .save(server, saved):
            var seen = Set<ProxyServerSettings>()
            settings.servers = settings.servers.map { $0 == saved ? server : $0 }.filter { seen.insert($0).inserted }
            if !seen.contains(server) { settings.servers.append(server) }
            if saved == nil { (settings.activeServer, settings.enabled) = (server, true) } else if settings.activeServer == saved { settings.activeServer = server }
        }
    }
}

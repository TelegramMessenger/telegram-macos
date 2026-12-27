import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import SettingsState
import TelegramCore

private func proxyLinkValue(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

public extension ProxyServerSettings {
    var link: String {
        switch connection {
        case let .mtp(secret):
            return "tg://proxy?server=\(host)&port=\(port)&secret=" + secret.map { String(format: "%02x", $0) }.joined()
        case let .socks5(username, password):
            return "tg://socks?server=\(host)&port=\(port)" + (username.map { "&user=" + proxyLinkValue($0) } ?? "") + (password.map { "&pass=" + proxyLinkValue($0) } ?? "")
        case .web:
            return webProxySettingsLink(self) ?? ""
        }
    }

    var isEmpty: Bool {
        guard !host.isEmpty, port > 0 else { return true }
        switch connection {
        case let .mtp(secret):
            return secret.isEmpty
        case let .web(secret, path):
            return parseWebProxySecret(webProxySecretString(secret)) == nil || canonicalWebProxyAddress(path.isEmpty ? host : "\(host)/\(path)") == nil
        case .socks5:
            return false
        }
    }
}

extension ProxyServerSettings {
    fileprivate var typed: ProxyServerSettings {
        switch connection {
        case let .mtp(secret):
            return ProxyServerSettings(host: host, port: port, connection: .mtp(secret: Data((MTProxySecret.parseData(secret)?.serializeToString() ?? "").utf8)))
        case let .web(secret, path):
            return ProxyServerSettings(host: path.isEmpty ? host : "\(host)/\(path)", port: 443, connection: .web(secret: Data(webProxySecretString(secret).utf8), path: ""))
        case .socks5:
            return self
        }
    }

    fileprivate var parsed: ProxyServerSettings {
        switch connection {
        case let .mtp(secret):
            return ProxyServerSettings(host: host, port: port, connection: .mtp(secret: MTProxySecret.parse(String(data: secret, encoding: .utf8) ?? "")?.serialize() ?? Data()))
        case let .web(secret, _):
            let address = canonicalWebProxyAddress(host)
            return ProxyServerSettings(host: address?.host ?? host, port: 443, connection: .web(secret: parseWebProxySecret(String(data: secret, encoding: .utf8) ?? "") ?? Data(), path: address?.path ?? ""))
        case .socks5:
            return self
        }
    }

    public var loomKind: String { type.rawValue }
    public var loomId: String { "\(loomKind):\(host):\(port):\(typed.link)" }

    private var type: ProxyType {
        switch connection {
        case .socks5: return .socks5
        case .mtp: return .mtp
        case .web: return .web
        }
    }
}

public struct ProxyForm {
    public let state: [String: Value]
    public let secret, password: String
    private let original: String

    public init(_ saved: ProxyServerSettings?, prefill: ProxyServerSettings? = nil) {
        let server = (saved ?? prefill)?.typed ?? ProxyServerSettings(host: "", port: 0, connection: .socks5(username: nil, password: nil))
        var username: String?, passwordText: String?
        switch server.connection {
        case let .mtp(data), let .web(data, _): secret = String(data: data, encoding: .utf8) ?? ""
        case let .socks5(user, pass): (secret, username, passwordText) = ("", user, pass)
        }
        password = passwordText ?? ""
        let parsed = server.parsed
        original = saved == nil || parsed.isEmpty ? "" : parsed.link
        state = [
            "savedKind": saved.map { .string($0.loomKind) } ?? .null, "kind": .string(server.loomKind), "host": .string(server.host), "port": .string(server.port > 0 ? "\(server.port)" : ""),
            "username": username.map(Value.string) ?? .null, "hasPassword": .bool(passwordText != nil), "secretLength": .int((passwordText ?? secret).utf16.count),
        ]
    }

    private static func typed(_ fields: LoomProxyFields, _ secret: String, _ password: String) -> ProxyServerSettings {
        let type = ProxyType(rawValue: fields.kind) ?? .socks5, connection: ProxyServerConnection
        switch type {
        case .socks5: connection = .socks5(username: fields.username, password: fields.hasPassword ? password : nil)
        case .mtp: connection = .mtp(secret: Data(secret.utf8))
        case .web: connection = .web(secret: Data(secret.utf8), path: "")
        }
        return ProxyServerSettings(host: fields.host, port: type.port(fields.port), connection: connection)
    }

    public static func server(_ fields: LoomProxyFields, secret: String, password: String) -> ProxyServerSettings { typed(fields, secret, password).parsed }

    public static func link(_ fields: LoomProxyFields, secret: String, password: String) -> String {
        let server = server(fields, secret: secret, password: password)
        return server.isEmpty ? "" : server.link
    }

    public func check(_ values: LoomProxyFields, secret: String, password: String) -> Value {
        let current = Self.typed(values, secret, password), converted = current.parsed
        var fields: [String: Value] = ["kind": .string(current.loomKind), "host": .string(current.host), "port": .int(Int(current.port)), "changed": .bool((converted.isEmpty ? "" : converted.link) != original)]
        switch converted.connection {
        case let .mtp(data):
            (fields["secretEmpty"], fields["convertedSecretValid"]) = (.bool(secret.isEmpty), .bool(!data.isEmpty))
        case let .web(data, _):
            (fields["secretParsed"], fields["addressParsed"]) = (.bool(parseWebProxySecret(secret) != nil), .bool(canonicalWebProxyAddress(current.host) != nil))
            fields["convertedAddressValid"] = .bool(converted.webProxyAddress.flatMap(canonicalWebProxyAddress) != nil)
            fields["convertedSecretValid"] = .bool(parseWebProxySecret(webProxySecretString(data)) != nil)
        case let .socks5(_, password):
            fields["passwordEmpty"] = .bool(password?.isEmpty ?? true)
        }
        return .record(LoomRecord(fields))
    }
}

public func proxyServerRecord(_ server: ProxyServerSettings, id: String, settings: ProxySettings, network: String, status: ProxyServerStatus?, failure: ProxyFailure? = nil) -> Value {
    let availability: Value, active = server == settings.effectiveActiveServer
    var seconds = Value.null
    switch status {
    case .checking?: availability = "checking"
    case .notAvailable?: availability = "unavailable"
    case let .available(value)?: (availability, seconds) = ("available", .double(value))
    case nil: availability = .null
    }
    return [
        "id": .string(id), "kind": .string(server.loomKind), "host": .string(server.host), "port": .int(Int(server.port)), "address": .string(server.webProxyAddress ?? ""),
        "availability": availability, "seconds": seconds, "selected": .bool(server == settings.activeServer), "active": .bool(active), "network": active ? .string(network) : .null,
        "failure": failure.map { .string($0.textKey) } ?? .null,
    ]
}

public func proxyServersRecord(_ settings: ProxySettings, _ connection: ConnectionStatus, id: (ProxyServerSettings) -> String,
                               status: (ProxyServerSettings) -> ProxyServerStatus?, failure: (ProxyServerSettings) -> ProxyFailure? = { _ in nil }) -> Value {
    let network = proxyNetworkState(connection)
    func record(_ server: ProxyServerSettings) -> Value {
        proxyServerRecord(server, id: id(server), settings: settings, network: network, status: status(server), failure: failure(server))
    }
    return ["saved": .list(settings.servers.map(record)), "active": settings.effectiveActiveServer.map(record) ?? .null]
}

public func proxyNetworkState(_ connection: ConnectionStatus) -> String {
    switch connection {
    case .connecting: return "connecting"
    case .waitingForNetwork: return "waitingForNetwork"
    case .online: return "online"
    case .updating: return "updating"
    }
}

public func proxySettingsRecord(_ settings: ProxySettings) -> Value {
    [
        "enabled": .bool(settings.enabled), "selectedKind": settings.activeServer.map { .string($0.loomKind) } ?? .null,
        "serverCount": .int(settings.servers.count), "calls": .bool(settings.useForCalls),
    ]
}

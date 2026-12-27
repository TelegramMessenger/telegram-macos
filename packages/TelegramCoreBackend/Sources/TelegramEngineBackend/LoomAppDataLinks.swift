import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public static func connectProxy(_ server: ProxyServerSettings, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        _ = updateProxySettingsInteractively(accountManager: accountManager) { current in
            ProxySettings(enabled: true, servers: current.servers.contains(server) ? current.servers : current.servers + [server], activeServer: server, useForCalls: current.useForCalls)
        }.startStandalone()
    }

    public static func proxyServerRecord(_ server: ProxyServerSettings) -> Value {
        var record: [String: Value] = ["host": .string(server.host), "port": .integer(server.port)]
        switch server.connection {
        case let .socks5(username, password):
            record["kind"] = "socks5"
            record["username"] = username.map(Value.string)
            record["password"] = password.map(Value.string)
        case let .mtp(secret):
            record["kind"] = "mtp"
            record["secret"] = MTProxySecret.parseData(secret).map { .string($0.serializeToString()) }
        case let .web(secret, path):
            record["kind"] = "web"
            record["address"] = server.webProxyAddress.map(Value.string)
            record["secret"] = .string(webProxySecretString(secret))
            record["path"] = .string(path)
        }
        return .record(record)
    }
    public static func acceptsProxy(_ server: ProxyServerSettings) -> Bool { LoomAppData.proxyServer(proxyServerRecord(server)) != nil }
    public static func proxyServer(_ value: Value) -> ProxyServerSettings? {
        guard case let .record(fields) = value, let host = fields["host"]?.asString, let port = fields["port"]?.asInt else { return nil }
        switch fields["kind"]?.asString {
        case "socks5":
            return ProxyServerSettings(host: host, port: Int32(port), connection: .socks5(username: fields["username"]?.asString, password: fields["password"]?.asString))
        case "mtp":
            guard let secret = fields["secret"]?.asString.flatMap(MTProxySecret.parse)?.serialize() else { return nil }
            return ProxyServerSettings(host: host, port: Int32(port), connection: .mtp(secret: secret))
        case "web":
            return ProxyServerSettings(host: host, port: Int32(port), connection: .web(secret: dataWithHexString(fields["secret"]?.asString ?? ""), path: fields["path"]?.asString ?? ""))
        default: return nil
        }
    }
}

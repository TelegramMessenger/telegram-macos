import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientProxies: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private unowned let app: ClientApp
    private let network: Network
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let settings: Signal<ProxySettings, NoError>
    private let code = ClientCode()
    private var pages: [(screen: Screen, server: ProxyServerSettings?)] = []
    private var known: [String: ProxyServerSettings] = [:]
    private var ids: [ProxyServerSettings: String] = [:]
    private var link = ""

    init(_ app: ClientApp, network: Network) {
        (self.app, self.network, manager) = (app, network, app.session.manager)
        settings = app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
    }

    var summary: Signal<Value, NoError> {
        combineLatest(settings, network.connectionStatus) |> map { ["enabled": .bool($0.enabled), "servers": .int($0.servers.count), "status": .string(Self.name($1))] }
    }

    func show() { open("proxy.list", nil) }

    func close() {
        pages = []
        app.place(nil, "modal")
        app.show(["modal": .null])
    }

    func handle(_ name: String) -> Bool {
        guard let page = pages.last?.screen else { return false }
        switch name {
        case "modalClosed": back()
        case "modalPrimary": _ = page.send("done")
        default: return false
        }
        return true
    }

    private func back() {
        pages.removeLast()
        pages.isEmpty ? close() : present()
    }

    private func open(_ id: String, _ server: ProxyServerSettings?) {
        var state: [String: Value] = [:]
        if let server {
            state = ["savedKind": .string(Self.kind(server)), "kind": .string(Self.kind(server)), "host": .string(server.host), "port": .string(String(server.port))]
            if case let .socks5(user, password) = server.connection { (state["username"], state["hasPassword"]) = (user.map { .string($0) } ?? .null, .bool(password != nil)) }
        }
        do {
            let page = try app.screen(id, state: state, backend: { [weak self] _ in self }) { [weak self] libraries in
                libraries.implementAction("navigate.back") { _, _ in self?.back() }
                libraries.implementAction("ui.alert") { arguments, _ in self?.app.ask(ClientDialog(text: arguments.first?.asString ?? "", single: true)) { _ in } }
            }
            switch server?.connection {
            case let .mtp(secret): page.setText("proxy.secret", MTProxySecret.parseData(secret)?.serializeToString() ?? "")
            case let .socks5(_, password): page.setText("proxy.password", password ?? "")
            default: break
            }
            page.draw { [weak self] name, canvas, rect in self.map { name == "proxyCode" && $0.code.draw($0.link, canvas, rect, badge: false) } ?? false }
            pages.append((page, server))
            _ = page.send("appear")
            present()
        } catch {
            Log.warn("\(error)")
        }
    }

    private func present() {
        guard let page = pages.last?.screen else { return }
        let title = page.value("barTitle").asString.flatMap { $0.isEmpty ? nil : $0 } ?? page.title
        app.place(page, "modal")
        app.show(["modal": ["title": .string(app.strings.localized(title)), "button": .string(pages.count > 1 ? app.strings.localized("Navigation.Done") : ""), "destructive": false, "loading": false]])
    }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let values = read(request.fields) else { return {} }
        let disposable = (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
        return { disposable.dispose() }
    }

    private func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .proxySettings:
            return settings |> map { ["enabled": .bool($0.enabled), "selectedKind": $0.activeServer.map { .string(Self.kind($0)) } ?? .null, "serverCount": .int($0.servers.count), "calls": .bool($0.useForCalls)] }
        case .proxyServers:
            let statuses = ProxyServersStatuses(network: network, servers: settings |> map(\.servers))
            return combineLatest(settings, network.connectionStatus, statuses.statuses()) |> deliverOnMainQueue |> map { [weak self] settings, connection, found in
                func record(_ server: ProxyServerSettings) -> Value { self?.record(server, settings, Self.name(connection), found[server]) ?? .null }
                return withExtendedLifetime(statuses) { ["saved": .list(settings.servers.map(record)), "active": settings.effectiveActiveServer.map(record) ?? .null] }
            }
        case let .proxyPreview(kind, host, port, user, password, _):
            link = Self.link(draft(LoomProxyFields(kind, host, port, user, password)))
            return .single(["qr": .string(link.isEmpty ? "" : "proxyCode")])
        default: return nil
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case let .editProxy(id):
            if id.isEmpty || known[id] != nil { open("proxy.edit", known[id]) }
        case let .checkProxy(event, kind, host, port, user, password):
            guard kind != "web" else { return app.ask(ClientDialog(text: app.strings.localized("UserInfo.Entries.Unavailable"), single: true)) { _ in } }
            var fields: [String: Value] = ["kind": .string(kind), "host": .string(host), "port": .int(Int(port) ?? 0), "changed": true, "secretEmpty": .bool(text("proxy.secret").isEmpty), "passwordEmpty": .bool(text("proxy.password").isEmpty)]
            if case let .mtp(secret) = draft(LoomProxyFields(kind, host, port, user, password)).connection { fields["convertedSecretValid"] = .bool(!secret.isEmpty) }
            call.send(event, [.record(LoomRecord(fields))])
        case .clearProxySecrets: for key in ["proxy.secret", "proxy.password"] { pages.last?.screen.setText(key, "") }
        case let .copyProxyLink(kind, host, port, user, password): _ = Screen.copy(Self.link(draft(LoomProxyFields(kind, host, port, user, password))))
        case .enableProxy: update { settings in
            settings.activeServer = settings.activeServer ?? settings.servers.first
            settings.enabled = settings.activeServer != nil
        }
        case .disableProxy: update { $0.enabled = false }
        case let .proxyForCalls(on): update { $0.useForCalls = on }
        case let .connectProxy(id): if let server = known[id] { update { ($0.activeServer, $0.enabled) = (server, true) } }
        case let .removeProxy(id): if let server = known[id] { update { settings in
            settings.servers.removeAll { $0 == server }
            if settings.activeServer == server { (settings.activeServer, settings.enabled) = (nil, false) }
        } }
        case let .saveProxy(kind, host, port, user, password):
            let server = draft(LoomProxyFields(kind, host, port, user, password)), saved = pages.last?.server
            update({ settings in
                if let index = saved.flatMap(settings.servers.firstIndex(of:)) { settings.servers[index] = server } else if !settings.servers.contains(server) { settings.servers.append(server) }
                if saved == nil { (settings.activeServer, settings.enabled) = (server, true) } else if settings.activeServer == saved { settings.activeServer = server }
            }) { call.send("saved", []) }
        default: break
        }
    }

    private func update(_ change: @escaping (inout ProxySettings) -> Void, _ done: @escaping () -> Void = {}) {
        let _ = (updateProxySettingsInteractively(accountManager: manager) {
            var settings = $0
            change(&settings)
            return settings
        } |> deliverOnMainQueue).start(next: { _ in done() })
    }

    private func text(_ key: String) -> String { pages.last?.screen.text(key) ?? "" }

    private func draft(_ fields: LoomProxyFields) -> ProxyServerSettings {
        let user = fields.username ?? "", password = fields.hasPassword ? text("proxy.password") : ""
        let connection: ProxyServerConnection = fields.kind == "mtp" ? .mtp(secret: MTProxySecret.parse(text("proxy.secret"))?.serialize() ?? Data())
            : user.isEmpty && password.isEmpty ? .socks5(username: nil, password: nil) : .socks5(username: user, password: password)
        return ProxyServerSettings(host: fields.host.trimmingCharacters(in: .whitespaces), port: Int32(fields.port) ?? 0, connection: connection)
    }

    private func record(_ server: ProxyServerSettings, _ settings: ProxySettings, _ network: String, _ status: ProxyServerStatus?) -> Value {
        let id = ids[server] ?? "proxy\(ids.count + 1)", isActive = server == settings.effectiveActiveServer
        (ids[server], known[id]) = (id, server)
        var fields: [String: Value] = ["id": .string(id), "kind": .string(Self.kind(server)), "host": .string(server.host), "port": .int(Int(server.port)), "address": "", "selected": .bool(server == settings.activeServer),
                                       "active": .bool(isActive), "network": isActive ? .string(network) : .null]
        switch status {
        case .checking: fields["availability"] = "checking"
        case .notAvailable: fields["availability"] = "unavailable"
        case let .available(seconds): (fields["availability"], fields["seconds"]) = ("available", .double(seconds))
        case nil: break
        }
        return .record(LoomRecord(fields))
    }

    private static func kind(_ server: ProxyServerSettings) -> String {
        switch server.connection {
        case .socks5: return "socks5"
        case .mtp: return "mtp"
        case .web: return "web"
        }
    }

    private static func name(_ status: ConnectionStatus) -> String {
        switch status {
        case .waitingForNetwork: return "waitingForNetwork"
        case .connecting: return "connecting"
        case .updating: return "updating"
        case .online: return "online"
        }
    }

    private static func link(_ server: ProxyServerSettings) -> String {
        guard !server.host.isEmpty, server.port > 0 else { return "" }
        var link = URLComponents()
        (link.scheme, link.queryItems) = ("tg", [URLQueryItem(name: "server", value: server.host), URLQueryItem(name: "port", value: String(server.port))])
        switch server.connection {
        case let .mtp(secret) where !secret.isEmpty:
            link.host = "proxy"
            link.queryItems?.append(URLQueryItem(name: "secret", value: secret.map { String(format: "%02x", $0) }.joined()))
        case let .socks5(user, password):
            link.host = "socks"
            if let user { link.queryItems?.append(URLQueryItem(name: "user", value: user)) }
            if let password { link.queryItems?.append(URLQueryItem(name: "pass", value: password)) }
        default: return ""
        }
        return link.string?.replacingOccurrences(of: "+", with: "%2B") ?? ""
    }
}

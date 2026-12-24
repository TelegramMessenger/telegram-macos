import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SettingsRules
import SwiftSignalKit
import TelegramCore

final class ClientProxies: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private unowned let app: ClientApp
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let settings: Signal<ProxySettings, NoError>
    let connection: Signal<ConnectionStatus, NoError>
    private let check: ClientProxyWatch.Check
    private let code = ClientCode()
    private let servers = Promise<Value>()
    private var watch: ClientProxyWatch?
    private var pages: [(screen: Screen, server: ProxyServerSettings?)] = []
    private var known: [String: ProxyServerSettings] = [:]
    private var ids: [ProxyServerSettings: String] = [:]
    private var plan = ClientProxyPlan()
    private var mistake = ""
    private var link = ""

    init(_ app: ClientApp, network: Network) {
        (self.app, manager) = (app, app.session.manager)
        settings = app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
        connection = app.sample ? ClientSample.connection(settings) : network.connectionStatus
        check = app.sample ? ClientSample.check : ClientProxyWatch.check(network)
    }

    var summary: Signal<Value, NoError> {
        combineLatest(settings, connection) |> map { ["enabled": .bool($0.enabled), "servers": .int($0.servers.count), "status": .string(proxyNetworkState($1))] }
    }

    func show() {
        watch = ClientProxyWatch(settings, connection, check: check) { [weak self] in self?.update($0) }
        open("proxy.list", nil)
    }

    func offer(_ server: ProxyServerSettings) {
        func line(_ name: String, _ value: String) -> String { app.strings.localized(name) + ": " + value }
        var lines = [line("Proxy.Server", server.host), line("Proxy.Port", String(server.port))]
        if case let .socks5(user?, _) = server.connection { lines.append(line("Proxy.Username", user)) }
        let text = lines.joined(separator: "\n") + "\n\n" + app.strings.localized("Proxy.WarningInfo")
        app.ask(ClientDialog(title: app.strings.localized("Telegram.ProxySettingsViewController"), text: text, ok: app.strings.localized("Proxy.ForceEnable.Connect"))) { [weak self] in
            if $0 == "ok" { self?.change(.save(server, over: nil)) }
        }
    }

    func close() {
        (watch, pages, mistake) = (nil, [], "")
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
        mistake = ""
        pages.removeLast()
        pages.isEmpty ? close() : present()
    }

    private func open(_ id: String, _ server: ProxyServerSettings?) {
        let form = ProxyForm(server)
        do {
            let page = try app.screen(id, state: id == "proxy.edit" ? form.state : [:], backend: { [weak self] _ in self }) { [weak self] libraries in
                libraries.implementAction("navigate.back") { _, _ in self?.back() }
                libraries.implementAction("ui.shake") { arguments, _ in self?.point(at: arguments.first?.asString ?? "") }
                libraries.implementAction("ui.alert") { arguments, _ in self?.app.ask(ClientDialog(text: arguments.first?.asString ?? "", single: true)) { _ in } }
            }
            page.setText("proxy.secret", form.secret)
            page.setText("proxy.password", form.password)
            page.draw { [weak self] name, canvas, rect in self.map { name == "proxyCode" && $0.code.draw($0.link, canvas, rect, badge: false) } ?? false }
            pages.append((page, server))
            _ = page.send("appear")
            present()
        } catch {
            Log.warn("\(error)")
        }
    }

    private func point(at field: String) {
        guard mistake.isEmpty, let page = pages.last?.screen else { return }
        mistake = Self.mistake(field, page.value("kind").asString ?? "")
        _ = page.focus(on: field)
        present()
    }

    private func present() {
        guard let (page, edited) = pages.last else { return }
        let title = page.value("barTitle").asString.flatMap { $0.isEmpty ? nil : $0 } ?? page.title, server = pages.count > 1 ? edited : plan.settings.effectiveActiveServer
        let notice = mistake.isEmpty ? server.flatMap { server in plan.failure(of: server)?.text(server, app.strings) } ?? "" : app.strings.localized(mistake)
        app.place(page, "modal")
        app.show(["modal": ["title": .string(app.strings.localized(title)), "button": .string(pages.count > 1 ? app.strings.localized("Navigation.Done") : ""), "destructive": false, "loading": false, "notice": .string(notice)]])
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
            return settings |> map(proxySettingsRecord)
        case .proxyServers: return servers.get()
        case let .proxyPreview(kind, host, port, user, password, _):
            link = Self.link(typed(LoomProxyFields(kind, host, port, user, password), ProxyForm.server))
            if !mistake.isEmpty {
                mistake = ""
                present()
            }
            return .single(["qr": .string(link.isEmpty ? "" : "proxyCode")])
        default: return nil
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case let .editProxy(id):
            if id.isEmpty || known[id] != nil { open("proxy.edit", known[id]) }
        case let .checkProxy(event, kind, host, port, user, password):
            mistake = ""
            call.send(event, [typed(LoomProxyFields(kind, host, port, user, password), ProxyForm(pages.last?.server).check)])
            present()
        case .clearProxySecrets: for key in ["proxy.secret", "proxy.password"] { pages.last?.screen.setText(key, "") }
        case let .copyProxyLink(kind, host, port, user, password): _ = Screen.copy(Self.link(typed(LoomProxyFields(kind, host, port, user, password), ProxyForm.server)))
        case .enableProxy: change(.enable)
        case .disableProxy: change(.disable)
        case let .proxyForCalls(on): change(.calls(on))
        case let .connectProxy(id): if let server = known[id] { change(.connect(server)) }
        case let .removeProxy(id): if let server = known[id] { change(.remove(server)) }
        case let .saveProxy(kind, host, port, user, password):
            let server = typed(LoomProxyFields(kind, host, port, user, password), ProxyForm.server)
            if !server.isEmpty { change(.save(server, over: pages.last?.server)) { call.send("saved", []) } }
        default: break
        }
    }

    private func change(_ change: ClientProxyChange, _ done: @escaping () -> Void = {}) {
        let _ = (updateProxySettingsInteractively(accountManager: manager) {
            var settings = $0
            change.apply(to: &settings)
            return settings
        } |> deliverOnMainQueue).start(next: { _ in done() })
    }

    private func typed<Answer>(_ fields: LoomProxyFields, _ read: (LoomProxyFields, String, String) -> Answer) -> Answer {
        let page = pages.last?.screen
        return read(Self.trimmed(fields, password: page?.text("proxy.password") ?? ""), page?.text("proxy.secret") ?? "", page?.text("proxy.password") ?? "")
    }

    static func link(_ server: ProxyServerSettings) -> String {
        guard !server.isEmpty else { return "" }
        if case .web = server.connection { return server.link }
        let host = server.host.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~:[]"))) ?? server.host
        return ProxyServerSettings(host: host, port: server.port, connection: server.connection).link
    }

    static func trimmed(_ fields: LoomProxyFields, password: String) -> LoomProxyFields {
        let hasLogin = fields.username?.isEmpty == false || fields.hasPassword && !password.isEmpty
        return LoomProxyFields(fields.kind, fields.host.trimmingCharacters(in: .whitespaces), fields.port, hasLogin ? fields.username : nil, hasLogin && fields.hasPassword)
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

    private func update(_ plan: ClientProxyPlan) {
        self.plan = plan
        present()
        servers.set(.single(["saved": .list(plan.settings.servers.map { record($0, plan) }), "active": plan.settings.effectiveActiveServer.map { record($0, plan) } ?? .null]))
    }

    private func record(_ server: ProxyServerSettings, _ plan: ClientProxyPlan) -> Value {
        let id = ids[server] ?? "proxy\(ids.count + 1)", status: ProxyServerStatus
        (ids[server], known[id]) = (id, server)
        switch plan.results[server] {
        case let .works(seconds): status = .available(seconds)
        case .fails: status = .notAvailable
        case nil: status = .checking
        }
        return proxyServerRecord(server, id: id, settings: plan.settings, network: proxyNetworkState(plan.connection), status: status)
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

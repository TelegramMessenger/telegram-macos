import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SettingsRules
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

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
    private lazy var actions = LoomAppDataAppBackend(accountManager: manager, hooks: LoomAppDataAppHooks(
        theme: .never(), locale: .never(), info: { LoomAppInfo(name: "Telegram", version: ClientApp.version, build: "0", channel: "PORTABLE", liquidGlass: false) },
        copy: { text, _, _ in _ = Screen.copy(text) }, liteModeChanged: {},
        proxy: (observe: { _, _, _, _ in {} }, preview: { _, _, _ in {} }, resolve: { [weak self] _, id in self?.known[id] }, edit: { [weak self] _, server, _ in self?.open("proxy.edit", server) },
                check: { [weak self] _, fields in self?.verdict(fields) }, clear: { [weak self] _ in for key in ["proxy.secret", "proxy.password"] { self?.pages.last?.screen.setText(key, "") } },
                link: { [weak self] _, fields in (self?.server(fields)).map(Self.link) },
                draft: { [weak self] _, fields in (self?.server(fields)).flatMap { $0.isEmpty ? nil : (original: self?.pages.last?.server, server: $0) } }, parse: { _ in (nil, false) })), hostObject: { _, _ in nil })
    private var plan = ClientProxyPlan()
    private var mistake = ""
    private var link = ""

    init(_ app: ClientApp, network: Network) {
        (self.app, manager) = (app, app.session.manager)
        settings = app.session.manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
        connection = app.sample ? ClientSample.connection(settings) : network.connectionStatus
        check = app.sample ? ClientSample.check : ClientProxyWatch.check(network)
    }

    var saved: Signal<[ProxyServerSettings], NoError> { settings |> map(\.servers) }

    var summary: Signal<Value, NoError> {
        combineLatest(settings, connection) |> map { ["enabled": .bool($0.enabled), "servers": .int($0.servers.count), "status": .string(proxyNetworkState($1))] }
    }

    func show() {
        watch = ClientProxyWatch(settings, connection, check: check) { [weak self] in self?.update($0) }
        open("proxy.list", nil)
    }

    func offer(_ server: ProxyServerSettings) {
        let text = app.strings.localized, title = text("ProxySettings.Title")
        guard app.main == nil else { return app.sheet.show("proxy.alert", ["server": LoomAppDataAccountBackend.proxyServerRecord(server)], ClientSheet.Style(title: title, width: 280, closes: false), backend: self) }
        guard LoomAppDataAccountBackend.acceptsProxy(server) else { return }
        var address = "\(server.host):\(server.port)", warning = ""
        switch server.connection {
        case .socks5: break
        case .mtp: warning = "\n\n" + text("Proxy.ForceEnable.MTPDesc")
        case .web: (address, warning) = (server.webProxyAddress ?? address, "\n\n" + text("ProxySettings.Web.Warning.Text"))
        }
        app.ask(ClientDialog(title: title, text: address + "\n\n" + text("Proxy.ForceEnable.Text") + warning, ok: text("Proxy.ForceEnable.Connect"))) { [manager] in
            if $0 == "ok" { LoomAppDataAccountBackend.connectProxy(server, accountManager: manager) }
        }
    }

    private func ping(_ server: ProxyServerSettings) -> Signal<Value, NoError> {
        .single(["state": "checking"]) |> then(check(server) |> map { result in
            guard case let .works(seconds) = result else { return ["state": "unavailable"] }
            return ["state": "available", "seconds": .double(seconds)]
        })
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
        case let .proxyPing(server, checks):
            guard checks > 0, let server = LoomAppDataAccountBackend.proxyServer(.record(server)) else { return .single(.null) }
            return ping(server)
        case .theme:
            return .single(LoomAppData.appTheme(plainBackground: false, dark: Screen.theme == "Night", monochrome: false, name: Screen.theme ?? "", accent: "", bubbles: true, fontSize: 13, fontFamily: "system", liquidGlassEnabled: false,
                                                filter: LoomAppData.themeFilter(saturation: 1, tint: nil)))
        case let .proxyPreview(kind, host, port, user, password, _):
            link = Self.link(server(LoomProxyFields(kind, host, port, user, password)))
            if !mistake.isEmpty {
                mistake = ""
                present()
            }
            return .single(["qr": .string(link.isEmpty ? "" : "proxyCode")])
        default: return nil
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        guard case let .addProxy(server) = request.fields else { return actions.perform(request, call) }
        if let server = LoomAppDataAccountBackend.proxyServer(.record(server)) { LoomAppDataAccountBackend.connectProxy(server, accountManager: manager) }
    }

    private func verdict(_ fields: LoomProxyFields) -> Value {
        mistake = ""
        present()
        return typed(fields, ProxyForm(pages.last?.server).check)
    }

    private func server(_ fields: LoomProxyFields) -> ProxyServerSettings { typed(fields, ProxyForm.server) }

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

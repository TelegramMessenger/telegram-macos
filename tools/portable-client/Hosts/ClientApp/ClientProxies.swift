import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientProxies: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private unowned let app: ClientApp
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let settings: Signal<ProxySettings, NoError>
    private let connection: Signal<ConnectionStatus, NoError>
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
        combineLatest(settings, connection) |> map { ["enabled": .bool($0.enabled), "servers": .int($0.servers.count), "status": .string(Self.name($1))] }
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
        let opened = server.map(ClientProxyDraft.opened)
        do {
            let page = try app.screen(id, state: opened?.state ?? [:], backend: { [weak self] _ in self }) { [weak self] libraries in
                libraries.implementAction("navigate.back") { _, _ in self?.back() }
                libraries.implementAction("ui.shake") { arguments, _ in self?.point(at: arguments.first?.asString ?? "") }
                libraries.implementAction("ui.alert") { arguments, _ in self?.app.ask(ClientDialog(text: arguments.first?.asString ?? "", single: true)) { _ in } }
            }
            page.setText("proxy.secret", opened?.secret ?? "")
            page.setText("proxy.password", opened?.password ?? "")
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
        mistake = ClientProxyDraft.mistake(field, page.value("kind").asString ?? "")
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
            return settings |> map { ["enabled": .bool($0.enabled), "selectedKind": $0.activeServer.map { .string($0.kind) } ?? .null, "serverCount": .int($0.servers.count), "calls": .bool($0.useForCalls)] }
        case .proxyServers: return servers.get()
        case let .proxyPing(server, checks):
            guard checks > 0, let server = LoomAppDataAccountBackend.proxyServer(.record(server)) else { return .single(.null) }
            return ping(server)
        case .theme:
            return .single(LoomAppData.appTheme(plainBackground: false, dark: Screen.theme == "Night", monochrome: false, name: Screen.theme ?? "", accent: "", bubbles: true, fontSize: 13, fontFamily: "system", liquidGlassEnabled: false,
                                                filter: LoomAppData.themeFilter(saturation: 1, tint: nil)))
        case let .proxyPreview(kind, host, port, user, password, _):
            link = draft(LoomProxyFields(kind, host, port, user, password)).server?.link ?? ""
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
            call.send(event, [draft(LoomProxyFields(kind, host, port, user, password)).verdict(on: pages.last?.server)])
            present()
        case .clearProxySecrets: for key in ["proxy.secret", "proxy.password"] { pages.last?.screen.setText(key, "") }
        case let .copyProxyLink(kind, host, port, user, password): _ = Screen.copy(draft(LoomProxyFields(kind, host, port, user, password)).server?.link ?? "")
        case let .addProxy(server): if let server = LoomAppDataAccountBackend.proxyServer(.record(server)) { LoomAppDataAccountBackend.connectProxy(server, accountManager: manager) }
        case .enableProxy: change(.enable)
        case .disableProxy: change(.disable)
        case let .proxyForCalls(on): change(.calls(on))
        case let .connectProxy(id): if let server = known[id] { change(.connect(server)) }
        case let .removeProxy(id): if let server = known[id] { change(.remove(server)) }
        case let .saveProxy(kind, host, port, user, password):
            if let server = draft(LoomProxyFields(kind, host, port, user, password)).server { change(.save(server, over: pages.last?.server)) { call.send("saved", []) } }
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

    private func draft(_ fields: LoomProxyFields) -> ClientProxyDraft {
        let page = pages.last?.screen
        return ClientProxyDraft(fields: fields, secret: page?.text("proxy.secret") ?? "", password: page?.text("proxy.password") ?? "")
    }

    private func update(_ plan: ClientProxyPlan) {
        self.plan = plan
        present()
        servers.set(.single(["saved": .list(plan.settings.servers.map { record($0, plan) }), "active": plan.settings.effectiveActiveServer.map { record($0, plan) } ?? .null]))
    }

    private func record(_ server: ProxyServerSettings, _ plan: ClientProxyPlan) -> Value {
        let id = ids[server] ?? "proxy\(ids.count + 1)", isActive = server == plan.settings.effectiveActiveServer
        (ids[server], known[id]) = (id, server)
        var fields: [String: Value] = ["id": .string(id), "kind": .string(server.kind), "host": .string(server.host), "port": .int(Int(server.port)), "address": .string(server.webProxyAddress ?? ""),
                                       "selected": .bool(server == plan.settings.activeServer), "active": .bool(isActive), "network": isActive ? .string(Self.name(plan.connection)) : .null]
        switch plan.results[server] {
        case let .works(seconds): (fields["availability"], fields["seconds"]) = ("available", .double(seconds))
        case .fails: fields["availability"] = "unavailable"
        case nil: fields["availability"] = "checking"
        }
        return .record(LoomRecord(fields))
    }

    private static func name(_ status: ConnectionStatus) -> String {
        switch status {
        case .waitingForNetwork: return "waitingForNetwork"
        case .connecting: return "connecting"
        case .updating: return "updating"
        case .online: return "online"
        }
    }
}

import Foundation
import LoomTelegramAPI
import PlatformServices
import TelegramCore
import TelegramEngineBackend
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import TelegramUtils
import LoomApp
import SettingsRules
import SettingsState
import LoomUI

private extension LoomScreenArguments {
    var accountManager: AccountManager<TelegramAccountManagerTypes>? { native("accountManager") ?? context?.sharedContext.accountManager }
}

private extension AccountManager where Types == TelegramAccountManagerTypes {
    func changeProxies(_ change: @escaping (inout ProxySettings) -> Void, saved: @escaping () -> Void = {}) {
        _ = (updateProxySettingsInteractively(accountManager: self) { current in
            var settings = current
            change(&settings)
            return settings
        } |> deliverOnMainQueue).startStandalone(next: { _ in saved() })
    }
}

final class ProxyConnections: LoomAppDataHost, LoomBoundLibrary {
    private let network: Network, accountManager: AccountManager<TelegramAccountManagerTypes>
    private let push: ((LoomScreenHost) -> Void)?
    private var current = ProxySettings.defaultSettings
    private var byKey: [String: String] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let network = arguments.native("network", as: Network.self) ?? arguments.context?.account.network, let accountManager = arguments.accountManager else { return nil }
        (self.network, self.accountManager) = (network, accountManager)
        push = arguments.native("pushController")
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("proxy.connections") { self } }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let settings = accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map {
            $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        guard case .proxyServers = request.fields else { return (settings |> deliverOnMainQueue).start(next: { update(proxySettingsRecord($0)) }).dispose }
        if let check = ProxyCheckWatch.engine?(network) {
            var watch: ProxyCheckWatch? = ProxyCheckWatch(settings, network.connectionStatus, check: check) { [self] plan in
                current = plan.settings
                update(proxyServersRecord(plan.settings, plan.connection, id: id, status: plan.status, failure: plan.failure))
            }
            return { _ = watch; watch = nil }
        }
        let statuses = ProxyServersStatuses(network: network, servers: settings |> map { $0.servers })
        let disposable = combineLatest(queue: .mainQueue(), settings, network.connectionStatus, statuses.statuses()).start(next: { [self] settings, connection, values in
            current = settings
            update(proxyServersRecord(settings, connection, id: id, status: { values[$0] }))
        })
        return { disposable.dispose(); _ = statuses }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .importProxyClipboard:
            guard let server = Platform.current.pasteboard.string(forType: .string).flatMap(ProxyClipboardInput.init)?.server else { return call.send("proxyImportFailed", []) }
            edit(["prefill": server], call)
        case .editProxy(""): edit([:], call)
        case let .editProxy(id): if let server = server(id) { edit(["settings": server], call) }
        case .enableProxy: accountManager.changeProxies { settings in
            guard let first = settings.activeServer ?? settings.servers.first else { return }
            (settings.activeServer, settings.enabled) = (first, true)
        }
        case .disableProxy: accountManager.changeProxies { $0.enabled = false }
        case let .proxyForCalls(isOn): accountManager.changeProxies { $0.useForCalls = isOn }
        case let .connectProxy(id): if let server = server(id) { accountManager.changeProxies { ($0.activeServer, $0.enabled) = (server, true) } }
        case let .removeProxy(id): if let server = server(id) { accountManager.changeProxies { settings in
            if let place = settings.servers.firstIndex(of: server) { settings.servers.remove(at: place) }
            if settings.activeServer == server { (settings.activeServer, settings.enabled) = (nil, false) }
        } }
        default: break
        }
    }

    private func id(_ server: ProxyServerSettings) -> String {
        let key = server.loomId
        if let id = byKey[key] { return id }
        let id = "proxy\(byKey.count + 1)"
        byKey[key] = id
        return id
    }

    private func server(_ id: String) -> ProxyServerSettings? {
        (current.servers + [current.effectiveActiveServer].compactMap { $0 }).first { self.id($0) == id }
    }

    private func edit(_ native: [String: Any], _ call: LoomCall) {
        guard let environment = InputDataUIHooks.loomEnvironment(theme),
              let controller = LoomScreens.controller("proxy.edit", environment: environment, native: native.merging(["accountManager": accountManager]) { $1 }) as? LoomScreenHost else { return }
        if let window = call.ownerScreen?.window, LoomSkinHost.present("proxy.edit", controller: controller, in: window) { return }
        if let push { push(controller) }
        else if let navigation = call.ownerScreen?.navigationController { LoomScreens.open(controller, in: navigation) }
    }
}

final class ProxyOffer: LoomAppDataHost, LoomBoundLibrary {
    private let network: Network, accountManager: AccountManager<TelegramAccountManagerTypes>

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (network, accountManager) = (context.account.network, context.sharedContext.accountManager)
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("proxy.offer") { self } }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case let .proxyPing(record, checks) = request.fields, checks > 0, let server = LoomAppDataAccountBackend.proxyServer(.record(record)) else { update(.null); return {} }
        if case .web = server.connection { update(["state": "unavailable"]); return {} }
        update(["state": "checking"])
        return (network.proxyStatus(server) |> deliverOnMainQueue).start(next: { status in
            switch status {
            case .checking: update(["state": "checking"])
            case let .available(seconds): update(["state": "available", "seconds": .double(seconds)])
            case .notAvailable: update(["state": "unavailable"])
            }
        }).dispose
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        guard case let .addProxy(record) = request.fields, let server = LoomAppDataAccountBackend.proxyServer(.record(record)) else { return }
        LoomAppDataAccountBackend.connectProxy(server, accountManager: accountManager)
    }
}

private final class ProxyCredential {
    private let field = LoomSecretField()
    private var preload: ProxyPreload

    init(_ text: String) { preload = ProxyPreload(text) }
    var text: String? { preload.pending ?? (field.isAttached ? field.text : nil) }

    func bind(_ name: String, to view: any LoomSecretFieldHost, refresh: @escaping () -> Void) {
        preload.rebind()
        field.onAttach = { [weak self] in
            guard let self else { return }
            if let saved = preload.consume(), !saved.isEmpty { field.set(saved) }
            DispatchQueue.main.async(execute: refresh)
        }
        view.bindSecretField(name, field)
    }

    func clear() {
        preload.clear()
        field.clear()
    }
}

final class ProxyEditorDraft: LoomAppDataHost, LoomBoundLibrary {
    private let settings: ProxyServerSettings?, accountManager: AccountManager<TelegramAccountManagerTypes>
    private let form: ProxyForm
    private let secret, password: ProxyCredential
    private var qr = ProxyPreview()
    private weak var view: (any LoomSecretFieldHost)?
    private var refresh: (() -> Void)?
    private var generation = 0

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(form.state) { $1 }
        screen.images = makeProxyQRImages(draft: self)
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("proxy.editor") { self } }

    init?(_ arguments: LoomScreenArguments) {
        guard let accountManager = arguments.accountManager else { return nil }
        (settings, self.accountManager) = (arguments.native("settings"), accountManager)
        form = ProxyForm(settings, prefill: arguments.native("prefill"))
        (secret, password) = (ProxyCredential(form.secret), ProxyCredential(form.password))
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case let .checkProxy(event, kind, host, port, user, hasPassword):
            guard let typed = typed(kind) else { return call.send("proxyUnavailable", []) }
            call.send(event, [form.check(LoomProxyFields(kind, host, port, user, hasPassword), secret: typed.secret, password: typed.password)])
        case .clearProxySecrets:
            _ = qr.image(for: "")
            [secret, password].forEach { $0.clear() }
        case let .copyProxyLink(kind, host, port, user, hasPassword):
            guard let link = link(kind, LoomProxyFields(kind, host, port, user, hasPassword)) else { return call.send("proxyUnavailable", []) }
            if !link.isEmpty { Platform.current.pasteboard.copy(link) }
        case let .saveProxy(kind, host, port, user, hasPassword):
            guard let typed = typed(kind) else { return call.send("proxyUnavailable", []) }
            let server = ProxyForm.server(LoomProxyFields(kind, host, port, user, hasPassword), secret: typed.secret, password: typed.password)
            accountManager.changeProxies({ [original = settings] settings in
                guard let original else {
                    if !settings.servers.contains(server) { settings.servers.append(server) }
                    return (settings.activeServer, settings.enabled) = (server, true)
                }
                if let place = settings.servers.firstIndex(of: original) { settings.servers[place] = server } else { settings.servers.append(server) }
                if settings.activeServer == original { settings.activeServer = server }
            }, saved: { call.send("saved", []) })
        default: break
        }
    }

    private func typed(_ kind: String) -> (secret: String, password: String)? {
        let secret = secret.text, password = password.text
        return (kind == "socks5" ? password : secret) == nil ? nil : (secret ?? "", password ?? "")
    }
    private func link(_ kind: String, _ fields: LoomProxyFields) -> String? { typed(kind).map { ProxyForm.link(fields, secret: $0.secret, password: $0.password) } }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case let .proxyPreview(kind, host, port, user, hasPassword, _) = request.fields else { return {} }
        let fields = LoomProxyFields(kind, host, port, user, hasPassword)
        if let view = call.origin as? any LoomSecretFieldHost, view !== self.view {
            self.view = view
            let refresh: () -> Void = { [weak self] in self?.refresh?() }
            secret.bind("proxy.secret", to: view, refresh: refresh)
            password.bind("proxy.password", to: view, refresh: refresh)
        }
        generation += 1
        let current = generation
        refresh = { [weak self] in if let self { update(.record(["qr": .string(qr.image(for: link(kind, fields) ?? ""))])) } }
        refresh?()
        return { [weak self] in if self?.generation == current { self?.refresh = nil } }
    }

    func imageLink(_ name: String) -> String? { qr.link(for: name) }
}

func makeProxyQRImages(draft: ProxyEditorDraft) -> LoomImageSource {
    LoomChainedImageSource(.prefix(ProxyPreview.prefix), fallback: nil) { name, _, _, _, update in
        guard let link = draft.imageLink(name) else { return nil }
        update(QRCode.image(link, ink: theme.colors.text, paper: theme.colors.grayBackground, emblem: nil, side: 256), false)
        return LoomImageRequest(cancel: {})
    }
}

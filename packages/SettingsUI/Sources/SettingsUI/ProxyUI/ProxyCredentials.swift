import Foundation
import LoomTelegramAPI
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import TelegramUtils
import LoomCore
import SettingsRules
import SettingsState
import LoomUI

final class ProxyConnections: LoomBoundLibrary {
    let network: Network
    let push: ((LoomScreenHost) -> Void)?
    var current = ProxySettings.defaultSettings

    init?(_ arguments: LoomScreenArguments) {
        guard let network = arguments.native("network", as: Network.self) ?? arguments.context?.account.network else { return nil }
        self.network = network
        push = arguments.native("pushController")
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("proxy.connections") { self } }

    private var byKey: [String: String] = [:]

    func id(for server: ProxyServerSettings) -> String {
        let key = server.loomId
        if let id = byKey[key] { return id }
        let id = "proxy\(byKey.count + 1)"
        byKey[key] = id
        return id
    }
}

private final class ProxyCredential {
    private let field = LoomSecretField()
    private var preload: ProxyPreload

    init(_ text: String) { preload = ProxyPreload(text) }
    var text: String { preload.pending ?? field.text }

    func bind(_ name: String, to view: LoomView, refresh: @escaping () -> Void) {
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

final class ProxyEditorDraft: LoomBoundLibrary {
    let settings: ProxyServerSettings?
    private let form: ProxyForm
    private let secret, password: ProxyCredential
    private var qr = ProxyPreview()
    private weak var view: LoomView?
    private var refresh: (() -> Void)?
    private var generation = 0

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(form.state) { $1 }
        screen.images = makeProxyQRImages(draft: self)
    }

    init?(_ arguments: LoomScreenArguments) {
        settings = arguments.native("settings")
        form = ProxyForm(settings, prefill: arguments.native("prefill"))
        (secret, password) = (ProxyCredential(form.secret), ProxyCredential(form.password))
    }

    func clearSecrets() {
        _ = qr.image(for: "")
        secret.clear()
        password.clear()
    }

    func server(_ fields: LoomProxyFields) -> ProxyServerSettings { ProxyForm.server(fields, secret: secret.text, password: password.text) }
    func link(_ fields: LoomProxyFields) -> String { ProxyForm.link(fields, secret: secret.text, password: password.text) }
    func check(_ fields: LoomProxyFields) -> Value { form.check(fields, secret: secret.text, password: password.text) }

    func start(view: LoomView?, args: LoomProxyFields, update: @escaping (Value) -> Void) -> () -> Void {
        if let view = view, view !== self.view {
            self.view = view
            let refresh: () -> Void = { [weak self] in self?.refresh?() }
            secret.bind("proxy.secret", to: view, refresh: refresh)
            password.bind("proxy.password", to: view, refresh: refresh)
        }
        generation += 1
        let current = generation
        refresh = { [weak self] in
            guard let self else { return }
            update(.record(["qr": .string(qr.image(for: link(args)))]))
        }
        refresh?()
        return { [weak self] in
            guard let self = self, self.generation == current else { return }
            self.refresh = nil
        }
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

public enum ProxyLoomScreens {
    private static func connections(_ call: LoomCall) -> ProxyConnections? { call.ownerScreen?.hostObject("proxy.connections") }
    private static func editor(_ call: LoomCall) -> ProxyEditorDraft? { call.ownerScreen?.hostObject("proxy.editor") }

    public static func observe(_ call: LoomCall, settings: Signal<ProxySettings, NoError>, servers: Bool, send: @escaping (Value) -> Void) -> () -> Void {
        guard let list = connections(call) else { return {} }
        if !servers {
            let disposable = (settings |> deliverOnMainQueue).start(next: { send(proxySettingsRecord($0)) })
            return { disposable.dispose() }
        }
        if let check = ProxyCheckWatch.engine?(list.network) {
            var watch: ProxyCheckWatch? = ProxyCheckWatch(settings, list.network.connectionStatus, check: check) { plan in
                list.current = plan.settings
                send(proxyServersRecord(plan.settings, plan.connection, id: list.id, status: plan.status, failure: plan.failure))
            }
            return { _ = watch; watch = nil }
        }
        let statuses = ProxyServersStatuses(network: list.network, servers: settings |> map { $0.servers })
        let disposable = combineLatest(queue: .mainQueue(), settings, list.network.connectionStatus, statuses.statuses()).start(next: { settings, connection, values in
            list.current = settings
            send(proxyServersRecord(settings, connection, id: list.id, status: { values[$0] }))
        })
        return { disposable.dispose(); _ = statuses }
    }

    public static func resolve(_ call: LoomCall, id: String) -> ProxyServerSettings? {
        guard let list = connections(call) else { return nil }
        return (list.current.servers + [list.current.effectiveActiveServer].compactMap { $0 }).first { list.id(for: $0) == id }
    }

    public static func edit(_ call: LoomCall, server: ProxyServerSettings?, imported: Bool) {
        guard let list = connections(call), let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        let native: [String: Any] = server.map { [imported ? "prefill" : "settings": $0] } ?? [:]
        guard let controller = LoomScreens.controller("proxy.edit", environment: environment, native: native) as? LoomScreenHost else { return }
        if let window = call.ownerScreen?.window, LoomSkinHost.present("proxy.edit", controller: controller, in: window) { return }
        if let push = list.push { push(controller) }
        else if let navigation = call.ownerScreen?.navigationController { LoomScreens.open(controller, in: navigation) }
    }

    public static func preview(_ call: LoomCall, fields: LoomProxyFields, update: @escaping (Value) -> Void) -> () -> Void {
        editor(call)?.start(view: call.origin as? LoomView, args: fields, update: update) ?? {}
    }

    public static func check(_ call: LoomCall, fields: LoomProxyFields) -> Value? { editor(call)?.check(fields) }
    public static func clear(_ call: LoomCall) { editor(call)?.clearSecrets() }
    public static func link(_ call: LoomCall, fields: LoomProxyFields) -> String? { editor(call)?.link(fields) }
    public static func draft(_ call: LoomCall, fields: LoomProxyFields) -> (ProxyServerSettings?, ProxyServerSettings)? {
        guard let draft = editor(call) else { return nil }
        return (draft.settings, draft.server(fields))
    }
}

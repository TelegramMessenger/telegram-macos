import Foundation
import LoomTelegramAPI
import LoomAppKit
import TelegramCore
import SwiftSignalKit
import NetworkPrimitives
import TelegramTheme
import InputDataUI
import TelegramHelpers
import LoomCore
import SettingsState
import LoomUI

extension ProxyServerSettings {
    func withHexedStringData() -> ProxyServerSettings {
        switch self.connection {
        case let .mtp(secret):
            let data = MTProxySecret.parseData(secret)?.serializeToString().data(using: .utf8) ?? Data()
            return ProxyServerSettings(host: host, port: port, connection: .mtp(secret: data))
        case let .web(secret, path):
            let address = path.isEmpty ? host : "\(host)/\(path)"
            return ProxyServerSettings(host: address, port: 443, connection: .web(secret: webProxySecretString(secret).data(using: .utf8) ?? Data(), path: ""))
        default:
            return self
        }
    }

    func withDataHextString() -> ProxyServerSettings {
        switch self.connection {
        case let .mtp(secret):
            let data = MTProxySecret.parse(String(data: secret, encoding: .utf8) ?? "")?.serialize() ?? Data()
            return ProxyServerSettings(host: host, port: port, connection: .mtp(secret: data))
        case let .web(secret, _):
            let data = parseWebProxySecret(String(data: secret, encoding: .utf8) ?? "") ?? Data()
            let address = canonicalWebProxyAddress(host)
            return ProxyServerSettings(host: address?.host ?? host, port: 443, connection: .web(secret: data, path: address?.path ?? ""))
        default:
            return self
        }
    }

    var loomKind: String { ProxyType(connection).rawValue }

    var loomId: String { "\(loomKind):\(host):\(port):\(withHexedStringData().link)" }
}

extension ProxyType {
    init(_ connection: ProxyServerConnection) {
        self = switch connection {
        case .socks5: .socks5
        case .mtp: .mtp
        case .web: .web
        }
    }

    func connection(secret: String = "", username: String? = nil, password: String? = nil) -> ProxyServerConnection {
        switch self {
        case .socks5: .socks5(username: username, password: password)
        case .mtp: .mtp(secret: secret.data(using: .utf8) ?? Data())
        case .web: .web(secret: secret.data(using: .utf8) ?? Data(), path: "")
        }
    }
}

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

private func proxyServerRecord(_ server: ProxyServerSettings, id: String, settings: ProxySettings, network: String, status: ProxyServerStatus?) -> Value {
    let availability: Value
    var seconds = Value.null
    switch status {
    case .checking?: availability = .string("checking")
    case .notAvailable?: availability = .string("unavailable")
    case let .available(value)?:
        availability = .string("available")
        seconds = .double(value)
    case nil: availability = .null
    }
    let active = server == settings.effectiveActiveServer
    return .record([
        "id": .string(id), "kind": .string(server.loomKind), "host": .string(server.host),
        "port": .int(Int(server.port)), "address": .string(server.webProxyAddress ?? ""), "availability": availability, "seconds": seconds,
        "selected": .bool(server == settings.activeServer), "active": .bool(active), "network": active ? .string(network) : .null,
    ])
}

private func proxyNetworkState(_ connection: ConnectionStatus) -> String {
    switch connection {
    case .connecting: return "connecting"
    case .waitingForNetwork: return "waitingForNetwork"
    case .online: return "online"
    case .updating: return "updating"
    }
}

private func proxySettingsRecord(_ settings: ProxySettings) -> Value {
    return .record([
        "enabled": .bool(settings.enabled), "selectedKind": settings.activeServer.map { .string($0.loomKind) } ?? .null,
        "serverCount": .int(settings.servers.count), "calls": .bool(settings.useForCalls),
    ])
}

private func proxyServer(kind: String, host: String, port: String, secret: String, username: String?, password: String?) -> ProxyServerSettings {
    let type = ProxyType(rawValue: kind) ?? .socks5
    return ProxyServerSettings(host: host, port: type.port(port), connection: type.connection(secret: secret, username: username, password: password))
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
    let state: [String: Value]
    private let secret, password: ProxyCredential
    private let original: String
    private var qr = ProxyPreview()
    private weak var view: LoomView?
    private var refresh: (() -> Void)?
    private var generation = 0

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(state) { $1 }
        screen.images = makeProxyQRImages(draft: self)
    }

    init?(_ arguments: LoomScreenArguments) {
        settings = arguments.native("settings")
        let new = (settings ?? arguments.native("prefill"))?.withHexedStringData() ?? ProxyServerSettings(host: "", port: 0, connection: ProxyType.socks5.connection())
        var secretText = ""
        var username: String?
        var passwordText: String?
        switch new.connection {
        case let .mtp(data), let .web(data, _):
            secretText = String(data: data, encoding: .utf8) ?? ""
        case let .socks5(user, pass):
            username = user
            passwordText = pass
        }
        let kind = new.loomKind
        let port = new.port > 0 ? "\(new.port)" : ""
        let originalServer = proxyServer(kind: kind, host: new.host, port: port, secret: secretText, username: username, password: passwordText).withDataHextString()
        secret = ProxyCredential(secretText)
        password = ProxyCredential(passwordText ?? "")
        original = settings == nil || originalServer.isEmpty ? "" : originalServer.link
        state = [
            "savedKind": settings.map { .string($0.loomKind) } ?? .null,
            "kind": .string(kind),
            "host": .string(new.host),
            "port": .string(port),
            "username": username.map(Value.string) ?? .null,
            "hasPassword": .bool(passwordText != nil),
        ]
    }

    func clearSecrets() {
        _ = qr.image(for: "")
        secret.clear()
        password.clear()
    }

    func server(_ fields: LoomProxyFields) -> ProxyServerSettings {
        proxyServer(kind: fields.kind, host: fields.host, port: fields.port, secret: secret.text, username: fields.username, password: fields.hasPassword ? password.text : nil)
    }

    func link(_ args: LoomProxyFields) -> String {
        let server = self.server(args).withDataHextString()
        return server.isEmpty ? "" : server.link
    }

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

    func check(_ args: LoomProxyFields) -> Value {
        let current = server(args)
        let converted = current.withDataHextString()
        var fields: [String: Value] = ["kind": .string(current.loomKind), "host": .string(current.host), "port": .int(Int(current.port))]
        switch current.connection {
        case let .mtp(secret):
            fields["secretEmpty"] = .bool(secret.isEmpty)
        case let .web(secret, _):
            fields["secretParsed"] = .bool(parseWebProxySecret(String(data: secret, encoding: .utf8) ?? "") != nil)
            fields["addressParsed"] = .bool(canonicalWebProxyAddress(current.host) != nil)
        case let .socks5(_, password):
            fields["passwordEmpty"] = .bool(password?.isEmpty ?? true)
        }
        switch converted.connection {
        case let .mtp(secret):
            fields["convertedSecretValid"] = .bool(!secret.isEmpty)
        case let .web(secret, _):
            fields["convertedAddressValid"] = .bool(converted.webProxyAddress.flatMap(canonicalWebProxyAddress) != nil)
            fields["convertedSecretValid"] = .bool(parseWebProxySecret(webProxySecretString(secret)) != nil)
        case .socks5:
            break
        }
        let link = converted.isEmpty ? "" : converted.link
        fields["changed"] = .bool(link != original)
        return .record(fields)
    }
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
        let statuses = ProxyServersStatuses(network: list.network, servers: settings |> map { $0.servers })
        let disposable = combineLatest(queue: .mainQueue(), settings, list.network.connectionStatus, statuses.statuses()).start(next: { settings, connection, values in
            list.current = settings
            let network = proxyNetworkState(connection)
            func record(_ server: ProxyServerSettings) -> Value {
                proxyServerRecord(server, id: list.id(for: server), settings: settings, network: network, status: values[server])
            }
            send(["saved": .list(settings.servers.map(record)), "active": settings.effectiveActiveServer.map(record) ?? .null])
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
        if let window = call.ownerScreen?.loomView?.window as? Window, LoomSkinHost.present("proxy.edit", controller: controller, in: window) { return }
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
        return (draft.settings, draft.server(fields).withDataHextString())
    }
}

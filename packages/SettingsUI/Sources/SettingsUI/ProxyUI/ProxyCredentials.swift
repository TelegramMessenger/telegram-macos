import QuartzCore
import LoomTelegramAPI
import LoomAppKit
import TelegramCore
import SwiftSignalKit
import MtProtoKit
import TelegramTheme
import InputDataUI
import TelegramHelpers
import LoomCore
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

enum ProxyType: String {
    case socks5, mtp, web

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

final class ProxyConnections {
    let network: Network
    let push: ((LoomScreenHost) -> Void)?
    var current = ProxySettings.defaultSettings

    init(network: Network, push: ((LoomScreenHost) -> Void)?) {
        self.network = network
        self.push = push
    }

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
    return ProxyServerSettings(host: host, port: type == .web ? 443 : Int32(port) ?? 0, connection: type.connection(secret: secret, username: username, password: password))
}

final class ProxyEditorDraft {
    let settings: ProxyServerSettings?
    let secret = LoomSecretField()
    let password = LoomSecretField()
    let state: [String: Value]
    private let savedSecret: String
    private let savedPassword: String
    private let original: String
    private let qrPrefix = proxyQRImagePrefix + UUID().uuidString + ":"
    private weak var view: LoomView?
    private var secretPreloaded = false
    private var passwordPreloaded = false
    private var refresh: (() -> Void)?
    private var generation = 0
    private var qrId = 0
    private var currentLink = ""

    init(settings: ProxyServerSettings?, type: ProxyType, prefill: ProxyServerSettings? = nil) {
        self.settings = settings
        let new = (settings ?? prefill)?.withHexedStringData() ?? ProxyServerSettings(host: "", port: 0, connection: type.connection())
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
        savedSecret = secretText
        savedPassword = passwordText ?? ""
        original = settings == nil || originalServer.isEmpty ? "" : originalServer.link
        state = [
            "savedKind": settings.map { .string($0.loomKind) } ?? .null,
            "kind": .string(kind),
            "host": .string(new.host),
            "port": .string(port),
            "username": username.map(Value.string) ?? .null,
            "hasPassword": .bool(passwordText != nil),
        ]
        secret.onAttach = { [weak self] in
            self?.secretAttached()
        }
        password.onAttach = { [weak self] in
            self?.passwordAttached()
        }
    }

    private func secretAttached() {
        if !secretPreloaded {
            secretPreloaded = true
            if !savedSecret.isEmpty {
                secret.set(savedSecret)
            }
        }
        scheduleRefresh()
    }

    private func passwordAttached() {
        if !passwordPreloaded {
            passwordPreloaded = true
            if !savedPassword.isEmpty {
                password.set(savedPassword)
            }
        }
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        DispatchQueue.main.async { [weak self] in
            self?.refresh?()
        }
    }

    func clearSecrets() {
        secret.clear()
        password.clear()
    }

    func server(_ fields: LoomProxyFields) -> ProxyServerSettings {
        let secretText = secretPreloaded ? secret.text : savedSecret
        let passwordText = passwordPreloaded ? password.text : savedPassword
        return proxyServer(kind: fields.kind, host: fields.host, port: fields.port, secret: secretText, username: fields.username, password: fields.hasPassword ? passwordText : nil)
    }

    func link(_ args: LoomProxyFields) -> String {
        let server = self.server(args).withDataHextString()
        return server.isEmpty ? "" : server.link
    }

    func start(view: LoomView?, args: LoomProxyFields, update: @escaping (Value) -> Void) -> () -> Void {
        if let view = view, view !== self.view {
            self.view = view
            secretPreloaded = false
            passwordPreloaded = false
            view.bindSecretField("proxy.secret", secret)
            view.bindSecretField("proxy.password", password)
        }
        generation += 1
        let current = generation
        let publish: () -> Void = { [weak self] in
            guard let self = self else { return }
            update(self.preview(args))
        }
        refresh = publish
        publish()
        return { [weak self] in
            guard let self = self, self.generation == current else { return }
            self.refresh = nil
        }
    }

    private func preview(_ args: LoomProxyFields) -> Value {
        let link = self.link(args)
        if link != currentLink {
            currentLink = link
            qrId += 1
        }
        return .record(["qr": .string(link.isEmpty ? "" : qrPrefix + "\(qrId)")])
    }

    func imageLink(_ name: String) -> String? {
        guard !currentLink.isEmpty, name == qrPrefix + "\(qrId)" else { return nil }
        return currentLink
    }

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

private let proxyQRImagePrefix = "proxyqr:"

func makeProxyQRImages(draft: ProxyEditorDraft) -> LoomImageSource {
    LoomChainedImageSource(.prefix(proxyQRImagePrefix), fallback: nil) { name, _, _, _, update in
        guard let link = draft.imageLink(name) else { return nil }
        let disposable = (qrCode(string: link, color: theme.colors.text, backgroundColor: theme.colors.grayBackground, icon: .proxy)
            |> map { generator -> CGImage? in
                let imageSize = CGSize(width: 256, height: 256)
                let context = generator.1(TransformImageArguments(corners: LoomImageOptions(), imageSize: imageSize, boundingSize: imageSize))
                return context?.makeImage()
            }
            |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
        return LoomImageRequest(cancel: {
            disposable.dispose()
        })
    }
}

extension ProxyLoomScreens {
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

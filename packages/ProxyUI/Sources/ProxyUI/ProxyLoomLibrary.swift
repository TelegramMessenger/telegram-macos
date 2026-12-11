import Cocoa
import ModalAlerts
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import MtProtoKit
import Localization
import TelegramTheme
import InputDataUI
import ProxyUtils
import QRCodeUtils
import LoomCore
import LoomUI
import LoomTelegram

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

    var loomKind: String {
        switch connection {
        case .socks5: return "socks5"
        case .mtp: return "mtp"
        case .web: return "web"
        }
    }

    var loomId: String {
        return "\(loomKind):\(host):\(port):\(withHexedStringData().link)"
    }
}

public enum ProxyType {
    case socks5
    case mtp
    case web
    var defaultConnection: ProxyServerConnection {
        switch self {
        case .socks5:
            return .socks5(username: nil, password: nil)
        case .mtp:
            return .mtp(secret: Data())
        case .web:
            return .web(secret: Data(), path: "")
        }
    }
    var loomKind: String {
        switch self {
        case .socks5: return "socks5"
        case .mtp: return "mtp"
        case .web: return "web"
        }
    }
    var titleKey: String {
        switch self {
        case .socks5: return "ProxySettings.Socks5"
        case .mtp: return "ProxySettings.MTP"
        case .web: return "ProxySettings.WEB"
        }
    }
}

private func proxyServerList(_ settings: ProxySettings) -> [ProxyServerSettings] {
    var list: [ProxyServerSettings] = settings.servers.uniqueElements
    if let current = settings.effectiveActiveServer, !list.contains(current) {
        list.insert(current, at: 0)
    }
    return list
}

final class ProxyServerIds {
    private var byKey: [String: String] = [:]
    private var next = 0

    func id(for server: ProxyServerSettings) -> String {
        let key = server.loomId
        if let id = byKey[key] {
            return id
        }
        next += 1
        let id = "proxy\(next)"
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

func proxyType(_ connection: ProxyServerConnection) -> ProxyType {
    switch connection {
    case .socks5:
        return .socks5
    case .mtp:
        return .mtp
    case .web:
        return .web
    }
}

private func proxyServer(kind: String, host: String, port: String, secret: String, username: String?, password: String?) -> ProxyServerSettings {
    let portValue = Int32(port) ?? 0
    switch kind {
    case "mtp":
        return ProxyServerSettings(host: host, port: portValue, connection: .mtp(secret: secret.data(using: .utf8) ?? Data()))
    case "web":
        return ProxyServerSettings(host: host, port: 443, connection: .web(secret: secret.data(using: .utf8) ?? Data(), path: ""))
    default:
        return ProxyServerSettings(host: host, port: portValue, connection: .socks5(username: username, password: password))
    }
}

final class ProxyEditorDraft {
    let secret = LoomSecretField()
    let password = LoomSecretField()
    let state: [String: Value]
    private let savedSecret: String
    private let savedPassword: String
    private let original: String
    private let qrPrefix = ProxyQRImages.prefix + UUID().uuidString + ":"
    private weak var view: LoomView?
    private var secretPreloaded = false
    private var passwordPreloaded = false
    private var refresh: (() -> Void)?
    private var generation = 0
    private var qrId = 0
    private var currentLink = ""

    init(settings: ProxyServerSettings?, type: ProxyType) {
        let new = settings?.withHexedStringData() ?? ProxyServerSettings(host: "", port: 0, connection: type.defaultConnection)
        var secretText = ""
        var username: String?
        var passwordText: String?
        switch new.connection {
        case let .mtp(data):
            secretText = String(data: data, encoding: .utf8) ?? ""
        case let .web(data, _):
            secretText = String(data: data, encoding: .utf8) ?? ""
        case let .socks5(user, pass):
            username = user
            passwordText = pass
        }
        let kind = proxyType(new.connection).loomKind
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

    func server(_ args: [Value], from offset: Int) -> ProxyServerSettings {
        func arg(_ i: Int) -> String { offset + i < args.count ? args[offset + i].text : "" }
        let username = offset + 3 < args.count ? args[offset + 3].asString : nil
        let hasPassword = offset + 4 < args.count && args[offset + 4].isTruthy
        let secretText = secretPreloaded ? secret.text : savedSecret
        let passwordText = passwordPreloaded ? password.text : savedPassword
        return proxyServer(kind: arg(0), host: arg(1), port: arg(2), secret: secretText, username: username, password: hasPassword ? passwordText : nil)
    }

    func link(_ args: [Value], from offset: Int) -> String {
        let server = self.server(args, from: offset).withDataHextString()
        return server.isEmpty ? "" : server.link
    }

    func start(view: LoomView?, args: [Value], update: @escaping (Value) -> Void) -> () -> Void {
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

    private func preview(_ args: [Value]) -> Value {
        let link = self.link(args, from: 0)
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

    func check(_ args: [Value]) -> Value {
        let current = server(args, from: 1)
        let converted = current.withDataHextString()
        var fields: [String: Value] = ["kind": .string(current.loomKind), "host": .string(current.host), "port": .int(Int(current.port))]
        switch current.connection {
        case let .mtp(secret):
            fields["secretEmpty"] = .bool(secret.isEmpty)
        case let .web(secret, _):
            fields["secretParsed"] = .bool(parseWebProxySecret(String(data: secret, encoding: .utf8) ?? "") != nil)
            fields["addressParsed"] = .bool(canonicalWebProxyAddress(current.host) != nil)
        case .socks5:
            break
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

final class ProxyQRImages: LoomImageSource {
    static let prefix = "proxyqr:"

    private let draft: ProxyEditorDraft

    init(draft: ProxyEditorDraft) {
        self.draft = draft
    }

    func handles(_ name: String) -> Bool {
        return name.hasPrefix(ProxyQRImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let link = draft.imageLink(name) else { return nil }
        let disposable = (qrCode(string: link, color: theme.colors.text, backgroundColor: theme.colors.grayBackground, icon: .proxy)
            |> map { generator -> CGImage? in
                let imageSize = CGSize(width: 256, height: 256)
                let context = generator.1(TransformImageArguments(corners: ImageCorners(), imageSize: imageSize, boundingSize: imageSize, intrinsicInsets: NSEdgeInsets()))
                return context?.generateImage()
            }
            |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
        return LoomImageRequest(cancel: {
            disposable.dispose()
        })
    }
}

func proxyListLibrary(accountManager: AccountManager<TelegramAccountManagerTypes>, network: Network, pushController: @escaping (ViewController) -> Void) -> (LoomLibraries, Disposable) {
    let updateDisposable = MetaDisposable()
    let settingsSignal = proxySettings(accountManager: accountManager)
    let statuses = ProxyServersStatuses(network: network, servers: settingsSignal |> map { $0.servers })
    let current = Atomic<ProxySettings>(value: ProxySettings.defaultSettings)
    let ids = ProxyServerIds()

    func update(_ f: @escaping (ProxySettings) -> ProxySettings) {
        updateDisposable.set(updateProxySettingsInteractively(accountManager: accountManager, f).start())
    }
    func server(_ id: String) -> ProxyServerSettings? {
        return proxyServerList(current.with { $0 }).first { ids.id(for: $0) == id }
    }

    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementSource("proxy.settings") { _, _, send in
        let disposable = (settingsSignal |> deliverOnMainQueue).start(next: { settings in
            _ = current.swap(settings)
            send(proxySettingsRecord(settings))
        })
        return { disposable.dispose() }
    }
    libraries.implementSource("proxy.servers") { _, _, send in
        let disposable = (combineLatest(queue: .mainQueue(), settingsSignal, network.connectionStatus, statuses.statuses())).start(next: { settings, connection, statuses in
            _ = current.swap(settings)
            let network = proxyNetworkState(connection)
            send(.list(proxyServerList(settings).map { server in
                proxyServerRecord(server, id: ids.id(for: server), settings: settings, network: network, status: statuses[server])
            }))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("proxy.enable") { _, _ in
        update { current in
            if !current.enabled, let _ = current.activeServer {
                return current.withUpdatedEnabled(true)
            } else if let first = current.servers.first {
                return current.withUpdatedActiveServer(first).withUpdatedEnabled(true)
            } else {
                return current
            }
        }
    }
    libraries.implementAction("proxy.disable") { _, _ in
        update { $0.withUpdatedEnabled(false) }
    }
    libraries.implementAction("proxy.connect") { args, _ in
        guard let proxy = server(args.first?.text ?? "") else { return }
        update { $0.withUpdatedActiveServer(proxy).withUpdatedEnabled(true) }
    }
    libraries.implementAction("proxy.remove") { args, _ in
        guard let proxy = server(args.first?.text ?? "") else { return }
        update { $0.withRemovedServer(proxy) }
    }
    libraries.implementAction("proxy.useForCalls") { args, _ in
        let enable = args.first?.isTruthy ?? false
        update { $0.withUpdatedUseForCalls(enable) }
    }
    libraries.implementAction("proxy.edit") { args, _ in
        guard let environment = ProxyHooks.shared.loomUI() else { return }
        let id = args.first?.text ?? ""
        var native: [String: Any] = ["accountManager": accountManager]
        if let proxy = server(id) {
            native["settings"] = proxy
            native["type"] = proxyType(proxy.connection)
        } else {
            native["type"] = ProxyType.socks5
        }
        if let controller = LoomScreens.controller("proxy.edit", environment: environment, native: native) {
            pushController(controller)
        }
    }

    return (libraries, updateDisposable)
}

func proxyEditorLibrary(accountManager: AccountManager<TelegramAccountManagerTypes>, settings: ProxyServerSettings?, draft: ProxyEditorDraft) -> (LoomLibraries, Disposable) {
    let actionsDisposable = DisposableSet()
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.useFullHeaderConfirmations(fallbackWindow: nil)
    libraries.implementSource("proxy.preview") { args, call, update in
        return draft.start(view: call.origin as? LoomView, args: args, update: update)
    }
    libraries.implementAction("proxy.check") { args, call in
        call.send(args[0].text, [draft.check(args)])
    }
    libraries.implementAction("proxy.clearSecrets") { _, _ in
        draft.clearSecrets()
    }
    libraries.implementAction("proxy.copyLink") { args, _ in
        let link = draft.link(args, from: 0)
        guard !link.isEmpty else { return }
        copyToClipboard(link)
    }
    libraries.implementAction("proxy.save") { args, call in
        let server = draft.server(args, from: 0).withDataHextString()
        actionsDisposable.add((updateProxySettingsInteractively(accountManager: accountManager, { proxySetting in
            if let settings = settings {
                return proxySetting.withUpdatedServer(settings, with: server)
            } else {
                return proxySetting.withAddedServer(server).withUpdatedActiveServer(server).withUpdatedEnabled(true)
            }
        }) |> deliverOnMainQueue).start(next: { _ in
            call.send("saved", [])
        }))
    }
    return (libraries, actionsDisposable)
}

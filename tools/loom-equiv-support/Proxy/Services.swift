import Cocoa
import LoomCore
import LoomTelegram
import SwiftSignalKit

enum ProxyServerConnection: Hashable {
    case socks5(username: String?, password: String?)
    case mtp(secret: Data)
    case web(secret: Data, path: String)
}

struct ProxyServerSettings: Hashable {
    let host: String
    let port: Int32
    let connection: ProxyServerConnection

    var webProxyAddress: String? {
        guard case let .web(_, path) = connection else { return nil }
        return path.isEmpty ? host : host + "/" + path
    }

    var link: String {
        switch connection {
        case let .socks5(user, password):
            return "tg://socks?server=\(host)&port=\(port)" + (user.map { "&user=" + $0 } ?? "") + (password.map { "&pass=" + $0 } ?? "")
        case let .mtp(secret):
            return "tg://proxy?server=\(host)&port=\(port)&secret=" + webProxySecretString(secret)
        case let .web(secret, _):
            guard canonicalWebProxyAddress(webProxyAddress ?? "") != nil, secret.count == 16 else { return "" }
            return "https://t.me/webproxy?server=" + (webProxyAddress ?? "") + "&secret=" + webProxySecretString(secret)
        }
    }

    var isEmpty: Bool {
        if host.isEmpty || port == 0 { return true }
        switch connection {
        case .socks5: return false
        case let .mtp(secret): return secret.isEmpty
        case .web: return link.isEmpty
        }
    }
}

struct ProxySettings {
    var enabled = false
    var servers: [ProxyServerSettings] = []
    var activeServer: ProxyServerSettings?
    var useForCalls = false
    static let defaultSettings = ProxySettings()
    var effectiveActiveServer: ProxyServerSettings? { enabled ? activeServer : nil }
    func withUpdatedEnabled(_ enabled: Bool) -> Self {
        var updated = self
        updated.enabled = enabled
        return updated
    }

    func withUpdatedActiveServer(_ server: ProxyServerSettings) -> Self {
        var updated = self
        updated.activeServer = server
        return updated
    }

    func withUpdatedUseForCalls(_ useForCalls: Bool) -> Self {
        var updated = self
        updated.useForCalls = useForCalls
        return updated
    }

    func withAddedServer(_ server: ProxyServerSettings) -> Self {
        var updated = self
        if !servers.contains(server) { updated.servers.append(server) }
        return updated
    }

    func withRemovedServer(_ server: ProxyServerSettings) -> Self {
        var updated = self
        if let index = servers.firstIndex(of: server) { updated.servers.remove(at: index) }
        if activeServer == server {
            updated.activeServer = nil
            updated.enabled = false
        }
        return updated
    }

    func withUpdatedServer(_ old: ProxyServerSettings, with server: ProxyServerSettings) -> Self {
        var updated = self
        if let index = servers.firstIndex(of: old) {
            updated.servers[index] = server
        } else {
            updated.servers.append(server)
        }
        if activeServer == old { updated.activeServer = server }
        return updated
    }
}

extension Array where Element: Hashable {
    var uniqueElements: [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

func webProxySecretString(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

let fixtureSecret = Data(repeating: 7, count: 16)

func parseWebProxySecret(_ text: String) -> Data? { text == webProxySecretString(fixtureSecret) ? fixtureSecret : nil }

func canonicalWebProxyAddress(_ text: String) -> (host: String, path: String)? {
    let parts = text.split(separator: "/", maxSplits: 1)
    guard let host = parts.first, host.contains("."), !host.contains(" ") else { return nil }
    return (host.lowercased(), parts.count == 2 ? String(parts[1]) : "")
}

struct MTProxySecret {
    let bytes: Data
    static func parseData(_ bytes: Data) -> Self? { bytes == fixtureSecret ? Self(bytes: bytes) : nil }
    static func parse(_ text: String) -> Self? { parseWebProxySecret(text).flatMap(parseData) }
    func serializeToString() -> String { webProxySecretString(bytes) }
    func serialize() -> Data { bytes }
}

enum ConnectionStatus { case connecting, waitingForNetwork, online, updating }
enum ProxyServerStatus { case checking, notAvailable, available(Double) }

enum TelegramAccountManagerTypes {}
struct AccountManager<T> {
    var settings: ProxySettings
    let effect: (String, [Value]) -> Void
}

func proxySettings<T>(accountManager: AccountManager<T>) -> Signal<ProxySettings, NoError> {
    .single(accountManager.settings)
}

func updateProxySettingsInteractively<T>(accountManager: AccountManager<T>, _ update: @escaping (ProxySettings) -> ProxySettings) -> Signal<Bool, NoError> {
    let next = update(accountManager.settings)
    accountManager.effect("settings", [.bool(next.enabled), .bool(next.useForCalls), .string(next.activeServer?.host ?? ""), .list(next.servers.map { .string($0.host) })])
    return .single(true)
}

struct Network {
    let status: ConnectionStatus
    let probes: [ProxyServerSettings: ProxyServerStatus]
    var connectionStatus: Signal<ConnectionStatus, NoError> { .single(status) }
}
struct ProxyServersStatuses {
    let network: Network
    init(network: Network, servers: Signal<[ProxyServerSettings], NoError>) { self.network = network }
    func statuses() -> Signal<[ProxyServerSettings: ProxyServerStatus], NoError> { .single(network.probes) }
}

struct ViewController { let settings: ProxyServerSettings? }
enum ProxyHooks { static let shared = ProxyEnvironment() }
struct ProxyEnvironment { func loomUI() -> Self? { self } }
enum LoomScreens {
    static func controller(_ id: String, environment: ProxyEnvironment, native: [String: Any]) -> ViewController? {
        ViewController(settings: native["settings"] as? ProxyServerSettings)
    }
}

extension LoomLibraries { func useFullHeaderConfirmations(fallbackWindow: NSWindow?) {} }

func copyToClipboard(_ text: String) {}

enum QRIcon { case proxy }
struct ImageCorners {}
struct TransformImageArguments {
    let corners: ImageCorners
    let imageSize: CGSize
    let boundingSize: CGSize
    let intrinsicInsets: NSEdgeInsets
}
struct FixtureQRImage { func generateImage() -> CGImage? { nil } }
let theme = (colors: (text: NSColor.black, grayBackground: NSColor.gray), name: "Day")
func qrCode(string: String, color: NSColor, backgroundColor: NSColor, icon: QRIcon) -> Signal<(Int, (TransformImageArguments) -> FixtureQRImage?), NoError> { .never() }

struct UUID { let uuidString = "00000000-0000-4000-8000-000000000000" }

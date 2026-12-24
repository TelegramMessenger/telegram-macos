import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    private static let key = Data(0 ..< 16)
    private static let proxies: [(server: ProxyServerSettings, result: ClientProxyResult)] = [
        (ProxyServerSettings(host: "relay.example.com", port: 443, connection: .web(secret: key, path: "office")), .works(0.084)),
        (ProxyServerSettings(host: "proxy.example.org", port: 443, connection: .mtp(secret: Data([0xee]) + key + Data("www.example.org".utf8))), .works(0.137)),
        (ProxyServerSettings(host: "socks.example.net", port: 1080, connection: .socks5(username: "sample", password: "sample")), .fails(.login)),
    ]

    static let proxySettings = ProxySettings(enabled: true, servers: proxies.map(\.server), activeServer: proxies[0].server, useForCalls: false)

    static func check(_ server: ProxyServerSettings) -> Signal<ClientProxyResult, NoError> { .single(proxies.first { $0.server == server }?.result ?? .fails(.name)) }

    private static let isConnected = Signal<Bool, NoError> { subscriber in
        let observation = Platform.current.network.observePath(on: .main) { subscriber.putNext($0.hasWayOut) }
        return ActionDisposable { observation.cancel() }
    }

    static func connection(_ settings: Signal<ProxySettings, NoError>) -> Signal<ConnectionStatus, NoError> {
        combineLatest(queue: .mainQueue(), settings, isConnected) |> mapToSignal { settings, isConnected in
            guard isConnected else { return .single(.waitingForNetwork) }
            guard let server = settings.effectiveActiveServer else { return .single(.online(proxyAddress: nil)) }
            return check(server) |> map { result in
                if case .works = result { return .online(proxyAddress: server.host) }
                return .connecting(proxyAddress: server.host, proxyHasConnectionIssues: true)
            }
        }
    }
}

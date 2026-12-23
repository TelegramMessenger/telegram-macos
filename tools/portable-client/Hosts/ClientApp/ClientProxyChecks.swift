import ClientNative
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore
import WebProxyTransport

enum ClientProxyFailure: Int32, CaseIterable {
    case name = 1, unreachable, silent, certificate, secure, login, secret, answer, lost, telegram

    func text(_ server: ProxyServerSettings, _ strings: Environment) -> String {
        strings.formatted("ProxySettings.Error.\(String(describing: self).capitalized)", [.string(server.webProxyAddress ?? server.host)]) ?? ""
    }
}

enum ClientProxyResult: Equatable {
    case works(Double)
    case fails(ClientProxyFailure)
}

struct ClientProxyPlan {
    private(set) var settings = ProxySettings.defaultSettings
    private(set) var connection = ConnectionStatus.waitingForNetwork
    private(set) var results: [ProxyServerSettings: ClientProxyResult] = [:]
    private var running = Set<ProxyServerSettings>()

    var servers: Set<ProxyServerSettings> { Set(settings.servers).union(settings.effectiveActiveServer.map { [$0] } ?? []) }

    var isConnected: Bool {
        switch connection {
        case .online, .updating: return true
        case .connecting, .waitingForNetwork: return false
        }
    }

    mutating func update(_ settings: ProxySettings, _ connection: ConnectionStatus) -> Set<ProxyServerSettings> {
        let before = (server: self.settings.effectiveActiveServer, isConnected: isConnected), active = settings.effectiveActiveServer
        (self.settings, self.connection) = (settings, connection)
        let servers = servers
        (results, running) = (results.filter { servers.contains($0.key) }, running.intersection(servers))
        var due = servers.filter { results[$0] == nil }
        if let active, case .fails? = results[active], active != before.server || isConnected && !before.isConnected { due.insert(active) }
        due.subtract(running)
        running.formUnion(due)
        return due
    }

    mutating func retry() -> Set<ProxyServerSettings> {
        guard let active = settings.effectiveActiveServer, !isConnected, running.insert(active).inserted else { return [] }
        return [active]
    }

    func failure(of server: ProxyServerSettings?) -> ClientProxyFailure? {
        guard let server, case let .fails(failure)? = results[server], server != settings.effectiveActiveServer || !isConnected else { return nil }
        return failure
    }

    mutating func finish(_ server: ProxyServerSettings, _ result: ClientProxyResult) {
        if running.remove(server) != nil { results[server] = result }
    }
}

final class ClientProxyWatch {
    typealias Check = (ProxyServerSettings) -> Signal<ClientProxyResult, NoError>

    private var plan = ClientProxyPlan()
    private let check: Check
    private let changed: (ClientProxyPlan) -> Void
    private let facts = MetaDisposable()
    private var checks: [ProxyServerSettings: Disposable] = [:]
    private var pulse: SwiftSignalKit.Timer?

    init(_ settings: Signal<ProxySettings, NoError>, _ connection: Signal<ConnectionStatus, NoError>, every pause: Double = 5, check: @escaping Check, changed: @escaping (ClientProxyPlan) -> Void) {
        (self.check, self.changed) = (check, changed)
        facts.set((combineLatest(settings, connection) |> deliverOnMainQueue).start(next: { [weak self] settings, connection in
            guard let self else { return }
            self.run(self.plan.update(settings, connection))
        }))
        pulse = SwiftSignalKit.Timer(timeout: pause, repeat: true, completion: { [weak self] in
            guard let self else { return }
            self.run(self.plan.retry())
        }, queue: .mainQueue())
        pulse?.start()
    }

    deinit {
        pulse?.invalidate()
        facts.dispose()
        checks.values.forEach { $0.dispose() }
    }

    private func run(_ servers: Set<ProxyServerSettings>) {
        for server in checks.keys where !plan.servers.contains(server) { checks.removeValue(forKey: server)?.dispose() }
        changed(plan)
        for server in servers {
            checks[server]?.dispose()
            checks[server] = (check(server) |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else { return }
                self.plan.finish(server, result)
                self.changed(self.plan)
            })
        }
    }

    static func check(_ network: Network) -> Check {
        { server in
            Signal { subscriber in
                Thread.detachNewThread {
                    subscriber.putNext(ask(server, id: network.datacenterId + (network.context.isTestingEnvironment ? 10_000 : 0), at: network.context.addressSetForDatacenter(withId: network.datacenterId)))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    static func goal(_ addresses: MTDatacenterAddressSet) -> String? {
        let known = addresses.addressList.compactMap { $0 as? MTDatacenterAddress }
        guard let datacenter = known.first(where: { !$0.isIpv6() }) ?? known.first, let ip = datacenter.ip else { return nil }
        return datacenter.isIpv6() ? "[\(ip)]:\(datacenter.port)" : "\(ip):\(datacenter.port)"
    }

    static func ask(_ server: ProxyServerSettings, id: Int, at addresses: MTDatacenterAddressSet) -> ClientProxyResult {
        guard let address = goal(addresses).map({ Array($0.utf8) }) else { return .fails(.telegram) }
        var (kind, place, user, key) = (Int32(0), server.host, [UInt8](), [UInt8]())
        switch server.connection {
        case let .socks5(name, password): (user, key) = (Array((name ?? "").utf8), Array((password ?? "").utf8))
        case let .mtp(secret): (kind, key) = (1, [UInt8](secret))
        case let .web(secret, path): (kind, key, place) = (2, [UInt8](secret), WebProxyConfiguration(host: server.host, path: path, secret: secret)?.bridgeAddress ?? "")
        }
        let time = pc_proxy_check(kind, Array(place.utf8), place.utf8.count, UInt16(clamping: server.port), user, user.count, key, key.count, Int16(clamping: id), address, address.count)
        return time < 0 ? .fails(ClientProxyFailure(rawValue: -time) ?? .lost) : .works(Double(time) / 1000)
    }
}

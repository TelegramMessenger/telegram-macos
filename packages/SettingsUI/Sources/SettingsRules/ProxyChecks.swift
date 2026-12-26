import Foundation
import SwiftSignalKit
import TelegramCore

public enum ProxyFailure: Int32, CaseIterable {
    case name = 1, unreachable, silent, certificate, secure, login, secret, answer, lost, telegram

    public var textKey: String { "ProxySettings.Error.\(String(describing: self).capitalized)" }
}

public enum ProxyCheckResult: Equatable {
    case works(Double)
    case fails(ProxyFailure)

    public init(answer milliseconds: Int32) {
        self = milliseconds < 0 ? .fails(milliseconds == .min ? .lost : ProxyFailure(rawValue: -milliseconds) ?? .lost) : .works(Double(milliseconds) / 1000)
    }
}

public struct ProxyCheckPlan {
    public private(set) var settings = ProxySettings.defaultSettings
    public private(set) var connection = ConnectionStatus.waitingForNetwork
    public private(set) var results: [ProxyServerSettings: ProxyCheckResult] = [:]
    private var running = Set<ProxyServerSettings>()

    public init() {}

    public var servers: Set<ProxyServerSettings> { Set(settings.servers).union(settings.effectiveActiveServer.map { [$0] } ?? []) }
    fileprivate var retryServer: ProxyServerSettings? { isConnected ? nil : settings.effectiveActiveServer }

    private var isConnected: Bool {
        switch connection {
        case .online, .updating: return true
        case .connecting, .waitingForNetwork: return false
        }
    }

    public mutating func update(_ settings: ProxySettings, _ connection: ConnectionStatus) -> Set<ProxyServerSettings> {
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

    public mutating func retry() -> Set<ProxyServerSettings> {
        guard let active = retryServer, running.insert(active).inserted else { return [] }
        return [active]
    }

    public mutating func finish(_ server: ProxyServerSettings, _ result: ProxyCheckResult) {
        if running.remove(server) != nil { results[server] = result }
    }

    public func failure(of server: ProxyServerSettings) -> ProxyFailure? {
        guard case let .fails(failure)? = results[server], server != settings.effectiveActiveServer || !isConnected else { return nil }
        return failure
    }

    public func status(of server: ProxyServerSettings) -> ProxyServerStatus {
        switch results[server] {
        case let .works(seconds)?: return .available(seconds)
        case .fails?: return .notAvailable
        case nil: return .checking
        }
    }
}

public final class ProxyCheckWatch {
    public typealias Check = (ProxyServerSettings) -> Signal<ProxyCheckResult, NoError>
    #if ENGINE_PROXY_CHECK
    public static var engine: ((Network) -> Check)? = engineCheck
    #else
    public static var engine: ((Network) -> Check)?
    #endif

    private var plan = ProxyCheckPlan()
    private let check: Check
    private let changed: (ProxyCheckPlan) -> Void
    private let facts = MetaDisposable()
    private var checks: [ProxyServerSettings: Disposable] = [:]
    private(set) var pulse: SwiftSignalKit.Timer?

    public init(_ settings: Signal<ProxySettings, NoError>, _ connection: Signal<ConnectionStatus, NoError>, every pause: Double = 5,
                check: @escaping Check, changed: @escaping (ProxyCheckPlan) -> Void) {
        (self.check, self.changed) = (check, changed)
        facts.set((combineLatest(settings, connection) |> deliverOnMainQueue).start(next: { [weak self] settings, connection in
            guard let self else { return }
            self.run(self.plan.update(settings, connection))
            guard self.plan.retryServer != nil else { self.pulse = nil; return }
            guard self.pulse == nil else { return }
            self.pulse = SwiftSignalKit.Timer(timeout: pause, repeat: true, completion: { [weak self] in
                guard let self else { return }
                let due = self.plan.retry()
                if !due.isEmpty { self.run(due) }
            }, queue: .mainQueue())
            self.pulse?.start()
        }))
    }

    deinit {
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
}

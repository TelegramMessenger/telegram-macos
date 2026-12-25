import Foundation
import NetworkPrimitives
import PlatformServices
import TelegramCore

public struct SystemProxyEngineFactory: NetworkEngineFactory {
    public static let telegram = URL(string: "https://149.154.167.50:443/")!

    private let factory: NetworkEngineFactory
    private let follower: SystemProxyFollower

    public init(_ factory: NetworkEngineFactory, follower: SystemProxyFollower) {
        self.factory = factory
        self.follower = follower
    }

    public func makeEngine(context: MTContext) -> NetworkEngine {
        let link = SystemProxyLink(context, follower: self.follower)
        return SystemProxyEngine(self.factory.makeEngine(context: context), link)
    }
}

private final class SystemProxyEngine: NetworkEngine {
    private let engine: NetworkEngine
    private let link: SystemProxyLink

    var kind: NetworkEngineKind { return self.engine.kind }

    init(_ engine: NetworkEngine, _ link: SystemProxyLink) {
        self.engine = engine
        self.link = link
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        return self.engine.makeSession(datacenterId: datacenterId, role: role, usageCalculationInfo: usageCalculationInfo, delegate: delegate)
    }

    func activate() {
        self.engine.activate()
    }

    func deactivate() {
        self.engine.deactivate()
    }
}

private final class SystemProxyLink: MTContextChangeListener {
    private weak var context: MTContext?
    private let follower: SystemProxyFollower
    private var observation: PlatformObservation?
    private var turn = 0

    init(_ context: MTContext, follower: SystemProxyFollower) {
        self.context = context
        self.follower = follower
        context.updateApiEnvironment { $0?.withUpdatedSystemProxy(.waiting) }
        context.add(self)
    }

    deinit {
        self.observation?.cancel()
    }

    func contextApiEnvironmentUpdated(_ context: MTContext, apiEnvironment: MTApiEnvironment) {
        self.follow(apiEnvironment)
    }

    private func follow(_ environment: MTApiEnvironment) {
        let asksSystem = environment.chosenProxySettings == nil
        guard asksSystem != (self.observation != nil) else { return }
        self.turn += 1
        self.observation?.cancel()
        self.observation = nil
        guard asksSystem else { return }
        self.observation = self.follower.observe { [weak self, turn] status in
            self?.apply(status.route, turn)
        }
    }

    private func apply(_ route: SystemProxyRoute, _ turn: Int) {
        let proxy: MTSystemProxy
        switch route {
        case .waiting:
            proxy = .waiting
        case .direct:
            proxy = .direct
        case let .socks5(endpoint):
            proxy = .socks5(host: endpoint.host, port: endpoint.port)
        case let .http(endpoint):
            proxy = .http(host: endpoint.host, port: endpoint.port)
        }
        self.context?.updateApiEnvironment { [weak self] environment in
            guard let environment, self?.turn == turn, environment.systemProxy != proxy else { return nil }
            return environment.withUpdatedSystemProxy(proxy)
        }
    }
}

import Foundation
import SwiftSignalKit
import TelegramCore

public struct AgentProvider: Equatable {
    public let id: String
    public let name: String
    public let vendor: String
    public let keyUrl: String?
    public let modelsSearchable: Bool
    public let iconEmojiId: Int64?

    public init(id: String, name: String, vendor: String, keyUrl: String?, modelsSearchable: Bool, iconEmojiId: Int64? = nil) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.keyUrl = keyUrl
        self.modelsSearchable = modelsSearchable
        self.iconEmojiId = iconEmojiId
    }

    public var company: String {
        return vendor
    }
}

public struct AgentConnection: Equatable {
    public let id: String
    public let provider: AgentProvider
    public let modelName: String?
    public let label: String?

    public init(id: String, provider: AgentProvider, modelName: String? = nil, label: String? = nil) {
        self.id = id
        self.provider = provider
        self.modelName = modelName
        self.label = label
    }

    var title: String { provider.name }
    var subtitle: String { provider.vendor }
}

public struct AgentConfiguration: Equatable {
    public let providerId: String
    public let modelId: String?
    public let modelName: String?
    public let effort: EngineAgentEffort?
    public let effortSupported: Bool

    public init(providerId: String, modelId: String?, modelName: String?, effort: EngineAgentEffort?, effortSupported: Bool) {
        self.providerId = providerId
        self.modelId = modelId
        self.modelName = modelName
        self.effort = effort
        self.effortSupported = effortSupported
    }

    var displayModel: String? {
        return modelName.flatMap { $0.isEmpty ? nil : $0 } ?? modelId
    }

    var displayEffort: EngineAgentEffort? {
        return effortSupported ? effort ?? .medium : nil
    }
}

public struct AgentConnections: Equatable {
    public let items: [AgentConnection]
    public let selectedId: String?
    public let providers: [AgentProvider]
    public let configuration: AgentConfiguration?

    public init(items: [AgentConnection], selectedId: String?, providers: [AgentProvider] = [], configuration: AgentConfiguration? = nil) {
        self.items = items
        self.selectedId = selectedId
        self.providers = providers
        self.configuration = configuration
    }

    public var availableProviders: [AgentProvider] {
        let connected = Set(items.map { $0.provider.id })
        return providers.filter { !connected.contains($0.id) }
    }

    public var canSelectProvider: Bool {
        return items.count > 1 || (items.count == 1 && items[0].id != selectedId)
    }

    public func isSelected(_ connection: AgentConnection) -> Bool {
        return canSelectProvider && connection.id == selectedId
    }
}

public enum AgentConnectionsState: Equatable {
    case loading
    case loaded(AgentConnections)
    case failed
    case unavailable

    var needsSetup: Bool {
        if case let .loaded(connections) = self {
            return connections.items.isEmpty
        }
        return false
    }
}

public enum AgentServiceError: String, Error, Equatable {
    case invalidKey
    case unavailable
    case missingKey
    case invalidProvider
    case invalidModel
    case invalidEffort
    case generic
}

public protocol AgentService: AnyObject {
    var state: Signal<AgentConnectionsState, NoError> { get }
    func reload()
    func providers() -> Signal<[AgentProvider], AgentServiceError>
    func connect(provider: AgentProvider, apiKey: String) -> Signal<AgentConnection, AgentServiceError>
    func select(connectionId: String) -> Signal<Never, AgentServiceError>
    func remove(connectionId: String) -> Signal<Never, AgentServiceError>
    func models(providerId: String, query: String?, offset: String?) -> Signal<EngineAgentModelsPage, AgentServiceError>
    func setModel(_ id: String) -> Signal<AgentConfiguration?, AgentServiceError>
    func setEffort(_ effort: EngineAgentEffort) -> Signal<AgentConfiguration?, AgentServiceError>
}

import Foundation
import SwiftSignalKit
import TelegramCore

final class TelegramAgentService: AgentService {
    private let settingsContext: AgentSettingsContext

    convenience init(engine: TelegramEngine) {
        self.init(settingsContext: engine.agent.settingsContext())
    }

    init(settingsContext: AgentSettingsContext) {
        self.settingsContext = settingsContext
    }

    var state: Signal<AgentConnectionsState, NoError> {
        return settingsContext.state
        |> map { state -> AgentConnectionsState in
            guard let settings = state.settings else { return state.loadFailed ? .failed : .loading }
            let providers = (state.providers ?? []).map(TelegramAgentService.provider)
            let items = settings.keys.map { key -> AgentConnection in
                let provider = providers.first(where: { $0.id == key.provider }) ?? AgentProvider(id: key.provider, name: key.provider, vendor: "", keyUrl: nil, modelsSearchable: false)
                return AgentConnection(id: key.provider, provider: provider)
            }
            return .loaded(AgentConnections(items: items, selectedId: settings.activeProvider, providers: providers, configuration: TelegramAgentService.configuration(settings)))
        }
        |> distinctUntilChanged
    }

    func reload() {
        settingsContext.reload()
    }

    func providers() -> Signal<[AgentProvider], AgentServiceError> {
        return settingsContext.state
        |> filter { $0.providers != nil && $0.settings != nil }
        |> map { state in
            let connected = Set(state.settings?.keys.map(\.provider) ?? [])
            return (state.providers ?? []).filter { !connected.contains($0.id) }.map(TelegramAgentService.provider)
        }
        |> distinctUntilChanged
        |> castError(AgentServiceError.self)
    }

    func connect(provider: AgentProvider, apiKey: String) -> Signal<AgentConnection, AgentServiceError> {
        return settingsContext.connect(provider: provider.id, key: apiKey)
        |> mapError(TelegramAgentService.error)
        |> mapToSignal { settings -> Signal<AgentConnection, AgentServiceError> in
            guard settings.keys.contains(where: { $0.provider == provider.id }) else {
                return .fail(.generic)
            }
            return .single(AgentConnection(id: provider.id, provider: provider))
        }
    }

    func select(connectionId: String) -> Signal<Never, AgentServiceError> {
        return settingsContext.setActiveProvider(connectionId)
        |> mapError(TelegramAgentService.error)
        |> ignoreValues
    }

    func remove(connectionId: String) -> Signal<Never, AgentServiceError> {
        return settingsContext.disconnect(provider: connectionId)
        |> mapError(TelegramAgentService.error)
        |> ignoreValues
    }

    func models(providerId: String, query: String?, offset: String?) -> Signal<EngineAgentModelsPage, AgentServiceError> {
        return settingsContext.models(provider: providerId, query: query, offset: offset)
        |> mapError(TelegramAgentService.error)
    }

    func setModel(_ id: String) -> Signal<AgentConfiguration?, AgentServiceError> {
        return settingsContext.setModel(id)
        |> mapError(TelegramAgentService.error)
        |> map(TelegramAgentService.configuration)
    }

    func setEffort(_ effort: EngineAgentEffort) -> Signal<AgentConfiguration?, AgentServiceError> {
        return settingsContext.setEffort(effort)
        |> mapError(TelegramAgentService.error)
        |> map(TelegramAgentService.configuration)
    }

    private static func configuration(_ settings: EngineAgentSettings) -> AgentConfiguration? {
        guard let providerId = settings.activeProvider, settings.keys.contains(where: { $0.provider == providerId }) else { return nil }
        return AgentConfiguration(providerId: providerId, modelId: settings.model, modelName: settings.modelName, effort: settings.effort, effortSupported: settings.effortSupported)
    }

    private static func provider(_ provider: EngineAgentProvider) -> AgentProvider {
        return AgentProvider(id: provider.id, name: provider.title, vendor: provider.vendor, keyUrl: provider.keyUrl.isEmpty ? nil : provider.keyUrl, modelsSearchable: provider.modelsSearchable, iconEmojiId: provider.iconEmojiId)
    }

    private static func error(_ error: EngineAgentError) -> AgentServiceError {
        switch error {
        case .keyInvalid:
            return .invalidKey
        case .providerUnavailable:
            return .unavailable
        case .keyMissing:
            return .missingKey
        case .providerInvalid:
            return .invalidProvider
        case .modelInvalid:
            return .invalidModel
        case .effortInvalid:
            return .invalidEffort
        case .notAvailable, .generic:
            return .generic
        }
    }
}

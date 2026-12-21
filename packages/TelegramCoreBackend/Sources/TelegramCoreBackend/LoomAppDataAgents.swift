import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public var agentSettings: AgentSettingsContext {
        if let currentAgentSettings { return currentAgentSettings }
        let settings = engine.agent.settingsContext()
        currentAgentSettings = settings
        return settings
    }
    private static func configuration(_ settings: EngineAgentSettings) -> Value {
        guard let provider = settings.activeProvider, settings.keys.contains(where: { $0.provider == provider }) else { return .null }
        return [ "providerId": .string(provider), "modelId": .optionalString(settings.model), "modelName": .optionalString(settings.modelName),
            "effort": settings.effort.map { .string($0.rawValue) } ?? .null, "effortSupported": .bool(settings.effortSupported)]
    }
    private static func agentError(_ error: EngineAgentError) -> String {
        switch error {
        case .keyInvalid: return "invalidKey"
        case .providerUnavailable: return "unavailable"
        case .keyMissing: return "missingKey"
        case .providerInvalid: return "invalidProvider"
        case .modelInvalid: return "invalidModel"
        case .effortInvalid: return "invalidEffort"
        case .notAvailable, .generic: return "generic"
        }
    }
    func agentConfiguration(reload: Bool) -> AppDataSignal {
        let context = agentSettings
        if reload { context.reload() }
        return context.state |> map { $0.settings } |> filter { $0 != nil } |> distinctUntilChanged
        |> map { settings in LoomAppDataUpdate(["configuration": settings.map(Self.configuration) ?? .null]) } |> afterDisposed { _ = context }
    }
    func agentModels(provider: String, query: String, offset: String?, revision: Value) -> AppDataSignal {
        agentSettings.models(provider: provider, query: query.isEmpty ? nil : query, offset: offset) |> map { page in
            LoomAppDataUpdate([ "revision": revision, "models": .list(page.models.map { model in
                    ["id": .string(model.id), "name": .string(model.name), "description": .optionalString(model.description), "reasoning": .bool(model.effortSupported),
                        "iconEmojiId": model.iconEmojiId.map { .string(String($0)) } ?? .null]
                }), "nextOffset": .optionalString(page.nextOffset)])
        } |> `catch` { error in .single(LoomAppDataUpdate(["revision": revision, "error": .string(Self.agentError(error))])) }
    }
    func configureAgent(provider: String, kind: String, id: String, _ call: LoomCall) {
        let context = agentSettings, change = context.state |> take(1) |> castError(EngineAgentError.self)
        |> mapToSignal { state -> Signal<EngineAgentSettings, EngineAgentError> in
            guard let settings = state.settings, settings.activeProvider == provider,
                  settings.keys.contains(where: { $0.provider == provider }) else { return .fail(.providerInvalid) }
            if kind == "model" { return context.setModel(id) }
            guard settings.effortSupported, let effort = EngineAgentEffort(rawValue: id) else { return .fail(.effortInvalid) }
            return context.setEffort(effort)
        }
        call.waiveTimeout()
        _ = (change |> deliverOnMainQueue).startStandalone(next: { call.reply(Self.configuration($0)) }, error: { call.fail(.string(Self.agentError($0))) })
    }
    private static func availableProviders(_ state: AgentSettingsContext.State) -> [EngineAgentProvider]? {
        guard let settings = state.settings, let providers = state.providers else { return nil }
        let connected = Set(settings.keys.map(\.provider))
        return providers.filter { !connected.contains($0.id) }
    }
    func agentProviders(reload: Bool) -> AppDataSignal {
        let context = agentSettings
        if reload { context.reload() }
        let ready = context.state |> map(Self.availableProviders) |> filter { $0 != nil } |> distinctUntilChanged |> map { providers in
            LoomAppDataUpdate(["status": "ready", "items": .list((providers ?? []).map { provider in
                ["id": .string(provider.id), "name": .string(provider.title), "vendor": .string(provider.vendor),
                    "keyUrl": provider.keyUrl.isEmpty ? .null : .string(provider.keyUrl), "iconEmojiId": provider.iconEmojiId.map { .string(String($0)) } ?? .null]
            })])
        } |> timeout(15, queue: .mainQueue(), alternate: .single(LoomAppDataUpdate(["status": "failed", "items": []]))) |> afterDisposed { _ = context }
        return .single(LoomAppDataUpdate(["status": "loading", "items": []])) |> then(ready)
    }
    func connectAgent(provider: String, key: String, _ call: LoomCall) {
        let context = agentSettings, result = context.state |> take(1) |> castError(EngineAgentError.self) |> mapToSignal { state -> Signal<String, EngineAgentError> in
            guard let item = Self.availableProviders(state)?.first(where: { $0.id == provider }) else { return .fail(.providerInvalid) }
            return context.connect(provider: provider, key: key)
            |> mapToSignal { settings in settings.keys.contains(where: { $0.provider == provider }) ? .single(item.title) : .fail(.generic) }
        }
        complete(call, result, value: Value.string, error: { error in
            switch error {
            case .keyInvalid: return "invalidKey"
            case .providerUnavailable: return "unavailable"
            default: return "failed"
            }
        })
    }
}

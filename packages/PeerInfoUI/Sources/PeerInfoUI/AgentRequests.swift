import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

extension AgentIconDelivery: LoomPageBackend {
    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard [.agentConfiguration, .agentModels, .agentProviders].contains(read.operation) else { return nil }
        let context = backend.agentSettings, updates: Signal<Value, NoError>
        switch read.fields {
        case let .agentConfiguration(reload):
            if reload != 0 { context.reload() }
            updates = context.state |> map { $0.settings } |> filter { $0 != nil } |> distinctUntilChanged |> map { ["configuration": $0.map(Self.configuration) ?? .null] }
        case let .agentModels(provider, query, offset, revision):
            updates = context.models(provider: provider, query: query.isEmpty ? nil : query, offset: offset) |> map { page in
                ["revision": .int(revision), "models": .list(page.models.map { model in
                    ["id": .string(model.id), "name": .string(model.name), "description": .optionalString(model.description), "reasoning": .bool(model.effortSupported),
                     "iconEmojiId": .optionalString(model.iconEmojiId.map { String($0) })]
                }), "nextOffset": .optionalString(page.nextOffset)]
            } |> `catch` { .single(["revision": .int(revision), "error": Self.failure($0)]) }
        case let .agentProviders(reload):
            if reload != 0 { context.reload() }
            let ready = context.state |> map(Self.availableProviders) |> filter { $0 != nil } |> distinctUntilChanged |> map { providers -> Value in
                ["status": "ready", "items": .list((providers ?? []).map { provider in
                    ["id": .string(provider.id), "name": .string(provider.title), "vendor": .string(provider.vendor),
                     "keyUrl": provider.keyUrl.isEmpty ? .null : .string(provider.keyUrl), "iconEmojiId": .optionalString(provider.iconEmojiId.map { String($0) })]
                })]
            }
            updates = .single(["status": "loading", "items": []]) |> then(ready |> timeout(15, queue: .mainQueue(), alternate: .single(["status": "failed", "items": []])))
        default: return nil
        }
        return (updates |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(context) {} }).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    func perform(_: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard [.configureAgent, .connectAgent].contains(write.operation) else { return false }
        let context = backend.agentSettings, state = context.state |> take(1) |> castError(EngineAgentError.self)
        switch write.fields {
        case let .configureAgent(provider, kind, id):
            let change = state |> mapToSignal { state -> Signal<EngineAgentSettings, EngineAgentError> in
                guard let settings = state.settings, settings.activeProvider == provider, settings.keys.contains(where: { $0.provider == provider }) else { return .fail(.providerInvalid) }
                if kind == "model" { return context.setModel(id) }
                guard settings.effortSupported, let effort = EngineAgentEffort(rawValue: id) else { return .fail(.effortInvalid) }
                return context.setEffort(effort)
            }
            call.waiveTimeout()
            _ = (change |> deliverOnMainQueue).startStandalone(next: { call.reply(Self.configuration($0)) }, error: { call.fail(Self.failure($0)) })
        case let .connectAgent(provider, key):
            call.complete(state |> mapToSignal { state -> Signal<String, EngineAgentError> in
                guard let item = Self.availableProviders(state)?.first(where: { $0.id == provider }) else { return .fail(.providerInvalid) }
                return context.connect(provider: provider, key: key) |> mapToSignal { settings in
                    settings.keys.contains(where: { $0.provider == provider }) ? .single(item.title) : .fail(.generic)
                }
            }, value: Value.string, error: { [.keyInvalid, .providerUnavailable].contains($0) ? Self.failure($0) : "failed" })
        default: return false
        }
        return true
    }

    private static func configuration(_ settings: EngineAgentSettings) -> Value {
        guard let provider = settings.activeProvider, settings.keys.contains(where: { $0.provider == provider }) else { return .null }
        return ["providerId": .string(provider), "modelId": .optionalString(settings.model), "modelName": .optionalString(settings.modelName),
                "effort": .optionalString(settings.effort?.rawValue), "effortSupported": .bool(settings.effortSupported)]
    }

    private static func availableProviders(_ state: AgentSettingsContext.State) -> [EngineAgentProvider]? {
        guard let settings = state.settings, let providers = state.providers else { return nil }
        let connected = Set(settings.keys.map(\.provider))
        return providers.filter { !connected.contains($0.id) }
    }

    private static func failure(_ error: EngineAgentError) -> Value {
        switch error {
        case .keyInvalid: "invalidKey"
        case .providerUnavailable: "unavailable"
        case .keyMissing: "missingKey"
        case .providerInvalid: "invalidProvider"
        case .modelInvalid: "invalidModel"
        case .effortInvalid: "invalidEffort"
        case .notAvailable, .generic: "generic"
        }
    }
}

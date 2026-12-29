import PlatformServices
import SwiftSignalKit
import InputDataUI
import LoomCore; import LoomUI
import ChatModeTypes
import TelegramContext
import LocalAgent

final class AIAssistantModelPicker {
    static let shared = AIAssistantModelPicker()

    private var models: [String] = []
    private var modelsProvider = ""
    private let infoDisposable = MetaDisposable()
    private let modelsDisposable = MetaDisposable()
    private let actions = DisposableSet()

    private init() {
        infoDisposable.set((AIAssistantService.shared.modelInfo |> deliverOnMainQueue).start(next: { [weak self] info in
            self?.apply(info)
        }))
        AIAssistantService.shared.refresh()
    }

    private func apply(_ info: LocalAgentModelInfo?) {
        guard let info else {
            models = []
            modelsProvider = ""
            modelsDisposable.set(nil)
            return
        }
        if modelsProvider != info.provider {
            modelsProvider = info.provider
            models = []
            let provider = info.provider
            modelsDisposable.set((AIAssistantService.shared.perform { $0.models() } |> deliverOnMainQueue).start(next: { [weak self] models in
                guard let self, self.modelsProvider == provider else { return }
                self.models = models
                AIAssistantService.shared.refresh()
            }))
        }
    }

    private func update(model: String? = nil, effort: String? = nil, provider: String, window: PlatformWindow?) {
        actions.add((AIAssistantService.shared.selectModel(model, effort: effort, provider: provider) |> deliverOnMainQueue).start(error: { error in
            if let window {
                LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: window)
            }
        }))
    }

    private func switchProvider(_ provider: String, context: any AccountContextProtocol) {
        actions.add((AIAssistantService.shared.switchProvider(provider) |> deliverOnMainQueue).start(error: { error in
            LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: context.window)
        }))
    }

    func chips(context: any AccountContextProtocol) -> Signal<[ChatCustomInputChip], NoError> {
        return AIAssistantService.shared.modelInfo |> deliverOnMainQueue |> map { [weak self] info -> [ChatCustomInputChip] in
            guard let self, let info else {
                return []
            }
            var chips = [ChatCustomInputChip(id: "model", title: LocalAgentModelInfo.displayName(info.model), menu: { [weak self] in
                return self?.modelMenu(info: info, context: context) ?? []
            })]
            if info.providers.first(where: { $0.id == info.provider })?.isLocal != true, info.hasEffortControl {
                let shown = info.shownEffort
                let title = info.effortLevels.first(where: { $0.id == shown })?.title ?? LocalAgentModelInfo.effortTitle(shown)
                chips.append(ChatCustomInputChip(id: "effort", title: title, symbol: LocalAgentModelInfo.effortSymbol(shown), menu: { [weak self] in
                    return self?.effortMenu(info: info, context: context) ?? []
                }))
            }
            return chips
        }
    }

    private func modelData(_ model: String) -> Value {
        .record(["id": .string(model), "name": .string(LocalAgentModelInfo.displayName(model))])
    }

    private func modelMenu(info: LocalAgentModelInfo, context: any AccountContextProtocol) -> [ContextMenuItem] {
        let catalog = modelsProvider == info.provider ? models : []
        let data: [String: Value] = [
            "current": modelData(info.model),
            "preferred": .list(info.preferred.map(modelData)),
            "catalog": .list(catalog.map(modelData)),
            "provider": .string(info.provider),
            "providerTitle": .string(info.providerTitle),
            "providers": .list(info.providers.map { .record(["id": .string($0.id), "title": .string($0.title)]) }),
        ]
        return LoomMenuHost.items("ai.model.menu", bundle: .module, data: .record(LoomRecord(data)), handler: "model") { [weak self] id in
            guard let self else { return }
            if id.asString == "settings" {
                AIAssistantLoomScreens.openSettings(context)
                return
            }
            guard let pair = id.asList, pair.count == 2, let kind = pair[0].asString, let value = pair[1].asString else { return }
            switch kind {
            case "model":
                self.update(model: value, provider: info.provider, window: context.window)
            case "provider":
                guard value != info.provider, let provider = info.providers.first(where: { $0.id == value }) else { return }
                if provider.isConnected {
                    self.switchProvider(provider.id, context: context)
                } else {
                    AIAssistantLoomScreens.openSettings(context, provider: provider.id)
                }
            default:
                break
            }
        }
    }

    private func effortMenu(info: LocalAgentModelInfo, context: any AccountContextProtocol) -> [ContextMenuItem] {
        let data: [String: Value] = [
            "levels": .list(info.effortLevels.map { .record(["id": .string($0.id), "title": .string($0.title), "detail": .string($0.detail)]) }),
            "recommended": .string(info.defaultEffort),
            "shown": .string(info.shownEffort),
        ]
        return LoomMenuHost.items("ai.model.menu", bundle: .module, data: .record(LoomRecord(data)), handler: "effort") { [weak self] id in
            guard let pair = id.asList, pair.count == 2, pair[0].asString == "effort", let effort = pair[1].asString else { return }
            self?.update(effort: effort, provider: info.provider, window: context.window)
        }
    }
}

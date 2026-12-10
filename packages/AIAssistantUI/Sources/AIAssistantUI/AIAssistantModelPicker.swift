import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
import InputDataUI
import BasicAlerts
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

    private func update(model: String? = nil, effort: String? = nil, provider: String, window: Window?) {
        actions.add((AIAssistantService.shared.selectModel(model, effort: effort, provider: provider) |> deliverOnMainQueue).start(error: { error in
            if let window {
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }
        }))
    }

    private func switchProvider(_ provider: String, context: any AccountContextProtocol) {
        actions.add((AIAssistantService.shared.switchProvider(provider) |> deliverOnMainQueue).start(error: { error in
            alert(for: context.window, info: AIAssistantChatContents.describe(error))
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

    private func modelItem(_ model: String, current: String, provider: String, context: any AccountContextProtocol) -> ContextMenuItem {
        return ContextMenuItem(LocalAgentModelInfo.displayName(model), handler: { [weak self] in
            self?.update(model: model, provider: provider, window: context.window)
        }, state: model == current ? .on : nil)
    }

    private func modelMenu(info: LocalAgentModelInfo, context: any AccountContextProtocol) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        let catalog = modelsProvider == info.provider ? models : []
        let available = Set(catalog)
        var featured = info.preferred.filter { catalog.isEmpty || available.contains($0) }
        if !featured.contains(info.model) {
            featured.insert(info.model, at: 0)
        }
        for model in featured {
            items.append(modelItem(model, current: info.model, provider: info.provider, context: context))
        }
        let rest = catalog.filter { !featured.contains($0) }
        if !rest.isEmpty {
            let more = ContextMenuItem(L.aiAssistant.modelPickerMoreModels, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_more"))
            let submenu = ContextMenu()
            let groups = Dictionary(grouping: rest) { model -> String in
                model.contains("/") ? String(model.split(separator: "/").first ?? "") : ""
            }
            if groups.count > 1 {
                for vendor in groups.keys.sorted() {
                    let vendorItem = ContextMenuItem(vendor.isEmpty ? L.aiAssistant.modelPickerOther : vendor.capitalized)
                    let vendorMenu = ContextMenu()
                    for model in groups[vendor] ?? [] {
                        let item = modelItem(model, current: info.model, provider: info.provider, context: context)
                        item.title = model.split(separator: "/").last.map(String.init) ?? model
                        vendorMenu.addItem(item)
                    }
                    vendorItem.submenu = vendorMenu
                    submenu.addItem(vendorItem)
                }
            } else {
                for model in rest {
                    submenu.addItem(modelItem(model, current: info.model, provider: info.provider, context: context))
                }
            }
            more.submenu = submenu
            items.append(ContextSeparatorItem())
            items.append(more)
        }
        items.append(ContextSeparatorItem())
        let providerItem = ContextMenuItem(L.aiAssistant.modelPickerProvider(info.providerTitle), itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_gear"))
        let providerMenu = ContextMenu()
        for provider in info.providers {
            providerMenu.addItem(ContextMenuItem(provider.title, handler: {
                guard provider.id != info.provider else { return }
                if provider.isConnected {
                    self.switchProvider(provider.id, context: context)
                } else {
                    AIAssistantChats.openSettings?(context, provider.id)
                }
            }, state: provider.id == info.provider ? .on : nil))
        }
        providerMenu.addItem(ContextSeparatorItem())
        providerMenu.addItem(ContextMenuItem(L.aiAssistant.modelPickerKeysAndSettings, handler: {
            AIAssistantChats.openSettings?(context, nil)
        }))
        providerItem.submenu = providerMenu
        items.append(providerItem)
        return items
    }

    private func effortMenu(info: LocalAgentModelInfo, context: any AccountContextProtocol) -> [ContextMenuItem] {
        let shown = info.shownEffort
        return info.effortLevels.map { level in
            let title = NSMutableAttributedString()
            _ = title.append(string: level.title, color: theme.colors.text, font: .medium(.text))
            if level.id == info.defaultEffort {
                _ = title.append(string: "  " + L.aiAssistant.modelPickerRecommended, color: theme.colors.accent, font: .medium(.short))
            }
            if !level.detail.isEmpty {
                _ = title.append(string: " · " + level.detail, color: theme.colors.grayText, font: .normal(.text))
            }
            return ContextMenuItem(level.title, handler: { [weak self] in
                self?.update(effort: level.id, provider: info.provider, window: context.window)
            }, state: level.id == shown ? .on : nil, attributedTitle: title)
        }
    }
}

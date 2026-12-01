import Cocoa
import TGUIKit
import SwiftSignalKit
import GeneralRows
import InputDataUI
import Localization
import TelegramCore
import TelegramContext
import TelegramTheme

extension EngineAgentEffort {
    var agentTitle: String {
        switch self {
        case .fast: return strings().agentPickerControllerFast
        case .medium: return strings().agentPickerControllerMedium
        case .expert: return strings().agentPickerControllerExpert
        case .ultra: return strings().agentPickerControllerUltra
        }
    }
}

extension AgentServiceError {
    func agentMessage(fallback: String) -> String {
        switch self {
        case .missingKey, .invalidKey:
            return strings().agentPickerControllerReconnectProvider
        case .invalidProvider:
            return strings().agentPickerControllerProviderUnavailable
        case .invalidModel:
            return strings().agentPickerControllerModelUnavailable
        case .invalidEffort:
            return strings().agentPickerControllerReasoningUnavailable
        case .unavailable:
            return strings().agentPickerControllerProviderNoResponse
        case .generic:
            return fallback
        }
    }
}

private let agentModelSearchId = InputDataIdentifier("agent_model_search")

private struct AgentModelRowState: Equatable {
    let model: EngineAgentModel
    let selected: Bool
    let enabled: Bool
    let viewType: GeneralViewType
}

private final class AgentModelRowItem: AgentIconRowItem {
    private let draftSelected: Bool

    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, state: AgentModelRowState, action: @escaping () -> Void) {
        self.draftSelected = state.selected
        let model = state.model
        let name = model.name.isEmpty ? model.id : model.name
        let reasoning = model.effortSupported ? strings().agentPickerControllerReasoning : nil
        let subtitle = [reasoning, model.description].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
        let title = NSAttributedString.initialize(string: name, color: theme.colors.text, font: .medium(.text))
        let checkmark = state.selected ? GeneralRowsHooks.shared.checkSelectedImage(theme.colors.accent, theme.colors.underSelectedColor) : nil
        super.init(size, stableId: stableId, context: context, name: name, nameAttributed: title, iconEmojiId: model.iconEmojiId, iconSize: .model, description: subtitle.isEmpty ? nil : subtitle, type: .selectable(false), viewType: state.viewType, action: action, enabled: state.enabled, rightIcon: checkmark)
    }

    override var accessibilityToggleState: Bool? {
        return draftSelected
    }
}

private func pickerEntries(_ state: AgentPickerSession.State, picker: AgentPickerSession, context: any AccountContextProtocol) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var section: Int32 = 0
    var index: Int32 = 0

    func space(_ height: CGFloat = 10) {
        entries.append(.sectionId(section, type: .customModern(height)))
        section += 1
    }

    func text(_ id: String, _ title: String, color: NSColor = theme.colors.grayText, loading: Bool = false, viewType: GeneralViewType = .singleItem, action: (() -> Void)? = nil) {
        entries.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: .init(id), data: .init(name: title, color: color, type: loading ? .loading : .none, viewType: viewType, enabled: action != nil, action: action ?? {})))
        index += 1
    }

    func message(_ title: String, color: NSColor = theme.colors.grayText) {
        entries.append(.desc(sectionId: section, index: index, text: .plain(title), data: .init(color: color, viewType: .textBottomItem)))
        index += 1
    }

    space(16)
    guard state.active else {
        message(strings().agentPickerControllerActiveProviderChanged)
        space()
        return entries
    }

    if picker.mode == .model {
        entries.append(.input(sectionId: section, index: index, value: .string(state.searchInput), error: nil, identifier: agentModelSearchId, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().agentPickerControllerSearchModels, filter: { $0.components(separatedBy: .newlines).joined(separator: " ") }, limit: 512))
        index += 1
        space(12)
    }

    if let error = state.saveError {
        message(error.agentMessage(fallback: strings().agentPickerControllerSaveFailed), color: theme.colors.redUI)
        space()
    }

    switch picker.mode {
    case .model:
        let hasMore = state.nextOffset != nil
        if !state.models.isEmpty {
            entries.append(.desc(sectionId: section, index: index, text: .plain(strings().agentPickerControllerModels), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
        }
        for (position, model) in state.models.enumerated() {
            let viewType: GeneralViewType = hasMore && position == state.models.count - 1
                ? (position == 0 ? .firstItem : .innerItem)
                : bestGeneralViewType(state.models, for: position)
            let row = AgentModelRowState(model: model, selected: model.id == state.selectedModelId, enabled: state.ready, viewType: viewType)
            entries.append(.custom(sectionId: section, index: index, value: .none, identifier: .init("agent_model_\(model.id)"), equatable: .init(row), comparable: nil, item: { size, stableId in
                AgentModelRowItem(size, stableId: stableId, context: context, state: row, action: { [weak picker] in
                    picker?.chooseModel(model.id)
                })
            }))
            index += 1
        }
        if hasMore {
            let viewType: GeneralViewType = state.models.isEmpty ? .singleItem : .lastItem
            if let error = state.catalogError {
                text("agent_models_more", strings().agentPickerControllerTryAgain, color: theme.colors.accent, viewType: viewType) { [weak picker] in picker?.retry() }
                message(error.agentMessage(fallback: strings().agentPickerControllerLoadMoreFailed), color: theme.colors.redUI)
            } else if state.loading {
                text("agent_models_more", strings().agentPickerControllerLoadMoreModels, loading: true, viewType: viewType)
            } else {
                text("agent_models_more", strings().agentPickerControllerLoadMoreModels, color: theme.colors.accent, viewType: viewType) { [weak picker] in picker?.loadMore() }
            }
        } else if state.loading {
            text("agent_models_loading", strings().agentPickerControllerLoadingModels, loading: true)
        } else if let error = state.catalogError {
            message(error.agentMessage(fallback: strings().agentPickerControllerLoadFailed), color: theme.colors.redUI)
            text("agent_models_retry", strings().agentPickerControllerTryAgain, color: theme.colors.accent) { [weak picker] in picker?.retry() }
        } else if state.models.isEmpty {
            text("agent_models_empty", state.query.isEmpty ? strings().agentPickerControllerNoModels : strings().agentPickerControllerNoSearchResults)
        }
    case .effort:
        if let selected = state.selectedEffort {
            let levels = EngineAgentEffort.allCases
            for (position, effort) in levels.enumerated() {
                entries.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: .init("agent_effort_\(effort.rawValue)"), data: .init(name: effort.agentTitle, color: theme.colors.text, type: .selectable(effort == selected), viewType: bestGeneralViewType(levels, for: position), enabled: state.ready, action: { [weak picker] in
                    picker?.chooseEffort(effort)
                })))
                index += 1
            }
        } else {
            message(strings().agentPickerControllerReasoningUnsupported)
        }
    }
    space(18)
    return entries
}

func AgentPickerController(context: any AccountContextProtocol, service: any AgentService, mode: AgentPickerSession.Mode, configuration: AgentConfiguration) -> InputDataModalController {
    let picker = AgentPickerSession(service: service, mode: mode, configuration: configuration)
    let signal = picker.updates |> deliverOnPrepareQueue |> map { [weak picker] state -> InputDataSignalValue in
        return InputDataSignalValue(entries: picker.map { pickerEntries(state, picker: $0, context: context) } ?? [], animated: false)
    }
    let title = mode == .model ? strings().agentPickerControllerChooseModel : strings().agentPickerControllerReasoningEffort
    let controller = InputDataController(dataSignal: signal, title: title, hasDone: false)
    controller.updateDatas = { [weak picker] data in
        picker?.search(data[agentModelSearchId]?.stringValue ?? "")
        return .none
    }
    controller.returnKeyInvocation = { identifier, _ in
        return identifier == agentModelSearchId ? .nothing : .default
    }
    let interactions = ModalInteractions(acceptTitle: strings().modalSave, accept: { [weak picker] in
        picker?.save()
    }, height: 60, singleButton: true)
    interactions.contentFlowsBehind = mode == .model
    interactions.shadowAsContentMask = false
    let modal = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(360, 0))
    if mode == .model {
        modal.fixedHeight = 376
    }
    let buttonShadow = NSShadow()
    buttonShadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    buttonShadow.shadowOffset = NSSize(width: 0, height: -3)
    buttonShadow.shadowBlurRadius = 8
    controller.afterTransaction = { _ in
        let state = picker.state
        let title = state.saving ? strings().agentPickerControllerSaving : strings().modalSave
        interactions.acceptTitle = title
        interactions.updateDone { button in
            button.set(text: title, for: .Normal)
            button.isEnabled = state.canSave
            if button.shadow !== buttonShadow {
                button.shadow = buttonShadow
            }
        }
    }
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in
        modal?.modal?.close()
    })
    return modal
}

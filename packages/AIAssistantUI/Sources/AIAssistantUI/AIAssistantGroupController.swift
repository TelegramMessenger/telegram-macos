import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI
import GeneralRows
import TelegramTheme
import AlertsUI
import LocalAgent

func AIAssistantNewGroupModal(chats: AIAssistantChats, agentCreated: @escaping () -> Void = {}) -> InputDataModalController {
    struct State: Equatable {
        var name: String = ""
        var members: [Int] = []
        var agents: [LocalAgentCustomAgent]?
        var error: String?
        var saving = false
    }
    let _id_name = InputDataIdentifier("_id_name")
    let _id_new_agent = InputDataIdentifier("_id_new_agent")
    func _id_member(_ id: Int) -> InputDataIdentifier {
        return InputDataIdentifier("_id_member_\(id)")
    }
    let statePromise = ValuePromise(State(), ignoreRepeated: true)
    let stateValue = Atomic(value: State())
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let disposable = DisposableSet()
    let loadAgents: (Int?) -> Void = { added in
        disposable.add((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents in
            updateState { current in
                var current = current
                current.agents = agents
                current.error = nil
                if let added, agents.contains(where: { $0.id == added }), !current.members.contains(added), current.members.count < LocalAgentGroup.maximumMembers {
                    current.members.append(added)
                }
                return current
            }
        }, error: { error in
            updateState { current in
                var current = current
                current.agents = current.agents ?? []
                current.error = AIAssistantChatContents.describe(error)
                return current
            }
        }))
    }
    loadAgents(nil)
    var newAgent: (() -> Void)? = nil

    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> map { state in
        var entries: [InputDataEntry] = [.sectionId(0, type: .normal)]
        var index: Int32 = 0
        entries.append(.desc(sectionId: 1, index: index, text: .plain(strings().aiAssistantGroupControllerName), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.input(sectionId: 1, index: index, value: .string(state.name), error: nil, identifier: _id_name, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAssistantGroupControllerNamePlaceholder, filter: { $0 }, limit: 60))
        index += 1
        entries.append(.sectionId(1, type: .normal))
        entries.append(.desc(sectionId: 2, index: index, text: .plain(strings().aiAssistantGroupControllerMembers), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        if let agents = state.agents {
            for (position, agent) in agents.enumerated() {
                let order = state.members.firstIndex(of: agent.id)
                let viewType: GeneralViewType = position == 0 ? .firstItem : .innerItem
                entries.append(.general(sectionId: 2, index: index, value: .none, error: nil, identifier: _id_member(agent.id), data: .init(name: agent.name, color: theme.colors.text, type: .selectableLeft(order != nil), viewType: viewType, description: order == 0 ? strings().aiAssistantGroupControllerLead : nil, action: {
                    updateState { current in
                        var current = current
                        if let at = current.members.firstIndex(of: agent.id) {
                            current.members.remove(at: at)
                        } else if current.members.count < LocalAgentGroup.maximumMembers {
                            current.members.append(agent.id)
                        }
                        return current
                    }
                })))
                index += 1
            }
            entries.append(.general(sectionId: 2, index: index, value: .none, error: nil, identifier: _id_new_agent, data: .init(name: strings().aiAssistantGroupControllerNewAgent, color: theme.colors.accent, icon: theme.icons.peerInfoAddMember, type: .none, viewType: agents.isEmpty ? .singleItem : .lastItem, enabled: !state.saving, action: {
                newAgent?()
            })))
            index += 1
            let note: String
            if let error = state.error {
                note = error
            } else if agents.isEmpty {
                note = strings().aiAssistantGroupControllerFirstAgentInfo
            } else {
                note = strings().aiAssistantGroupControllerGroupMembersLimitOther(Int(LocalAgentGroup.maximumMembers))
            }
            entries.append(.desc(sectionId: 2, index: index, text: .plain(note), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            index += 1
        } else {
            entries.append(.desc(sectionId: 2, index: index, text: .plain(strings().aiAssistantGroupControllerLoadingAgents), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            index += 1
        }
        entries.append(.sectionId(2, type: .normal))
        return InputDataSignalValue(entries: entries)
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantGroupControllerNewGroup, hasDone: false)
    var close: (() -> Void)? = nil
    controller.updateDatas = { data in
        updateState { current in
            var current = current
            current.name = data[_id_name]?.stringValue ?? current.name
            return current
        }
        return .none
    }
    controller.validateData = { [weak controller] data in
        let name = data[_id_name]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else {
            return .fail(.fields([_id_name: .shake]))
        }
        let state = stateValue.with { $0 }
        guard !state.saving else {
            return .none
        }
        guard (1 ... LocalAgentGroup.maximumMembers).contains(state.members.count) else {
            if let window = controller?.window {
                alert(for: window, info: strings().aiAssistantGroupControllerAgentRequired)
            }
            return .none
        }
        updateState { current in
            var current = current
            current.saving = true
            return current
        }
        chats.createGroup(name: name, members: state.members) { error in
            updateState { current in
                var current = current
                current.saving = false
                return current
            }
            if let error {
                if let window = controller?.window {
                    alert(for: window, info: error)
                }
            } else {
                close?()
            }
        }
        return .none
    }
    newAgent = { [weak controller] in
        guard let window = controller?.window else {
            return
        }
        showModal(with: AIAssistantAgentModal(agent: nil, save: { name, instructions, callNotes, completion in
            disposable.add(AIAssistantStoreAgent(id: nil, name: name, instructions: instructions, callNotes: callNotes).start(next: { saved in
                completion(nil)
                agentCreated()
                loadAgents(saved.id)
            }, error: { error in
                completion(AIAssistantChatContents.describe(error))
            }))
        }), for: window)
    }
    controller.onDeinit = {
        disposable.dispose()
    }
    let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantGroupControllerCreate, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true)
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(380, 0))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}

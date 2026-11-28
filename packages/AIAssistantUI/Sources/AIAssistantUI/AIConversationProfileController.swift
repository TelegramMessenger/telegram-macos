import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAnimations
import LocalAgent

private let _id_header = InputDataIdentifier("_id_header")
private let _id_title = InputDataIdentifier("_id_title")
private let _id_project = InputDataIdentifier("_id_project")
private let _id_pinned = InputDataIdentifier("_id_pinned")
private let _id_chat_list = InputDataIdentifier("_id_chat_list")
private let _id_delete = InputDataIdentifier("_id_delete")
private let _id_add_member = InputDataIdentifier("_id_add_member")
private let _id_add_chat_agent = InputDataIdentifier("_id_add_chat_agent")
private let _id_discuss = InputDataIdentifier("_id_discuss")
private let _id_summary = InputDataIdentifier("_id_summary")
private func _id_member(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_member_\(id)")
}
private func _id_chat_agent(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_chat_agent_\(id)")
}

private let chatAvatar = LocalAgentAvatar(emoji: "💬", palette: 6, shape: 3)

private struct ChatProfileState: Equatable {
    var conversation: AIAssistantConversation
    var projects: [String]
    var chatAgents: [Int] = []
    var hookTitles: [Int: String] = [:]
    var agents: [LocalAgentCustomAgent] = []
}

func AIChatProfileController(context: any AccountContextProtocol, chats: AIAssistantChats, conversation: AIAssistantConversation, navigation: AIProfileNavigation) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let conversationId = conversation.id
    func chatAgents(_ conversation: AIAssistantConversation) -> (ids: [Int], titles: [Int: String]) {
        guard let chat = conversation.peer else {
            return ([], [:])
        }
        let ids = chats.chatAgents(chat)
        var titles: [Int: String] = [:]
        for id in ids {
            titles[id] = chats.chatAgentHooks(id, in: chat).map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
        }
        return (ids, titles)
    }
    let tied = chatAgents(conversation)
    let initialState = ChatProfileState(conversation: conversation, projects: chats.store.projects, chatAgents: tied.ids, hookTitles: tied.titles)
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((ChatProfileState) -> ChatProfileState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let rename: () -> Void = {
        let title = stateValue.with { $0.conversation.title }
        showModal(with: AIAssistantNameController(title: strings().aiConversationProfileControllerRenameChat, value: title, done: { title in
            chats.rename(conversationId, title: title)
        }), for: window)
    }
    let message: () -> Void = {
        navigation.close()
        chats.open(conversationId)
    }
    let delete: () -> Void = {
        let title = stateValue.with { $0.conversation.title }
        verifyAlert(for: window, header: strings().aiConversationProfileControllerDeleteChat, information: strings().aiConversationProfileControllerDeleteChatConfirm(title), ok: strings().aiConversationProfileControllerDelete, successHandler: { _ in
            navigation.close()
            chats.delete(conversationId)
        })
    }
    let more: (NSView) -> Void = { view in
        guard let event = NSApp.currentEvent else {
            return
        }
        let menu = ContextMenu()
        let pinned = stateValue.with { $0.conversation.pinned }
        menu.addItem(ContextMenuItem(pinned ? strings().aiConversationProfileControllerUnpin : strings().aiConversationProfileControllerPin, handler: {
            chats.setPinned(conversationId, !pinned)
        }, itemImage: pinned ? MenuAnimation.menu_unpin.value : MenuAnimation.menu_pin.value))
        if !stateValue.with({ $0.conversation.isMain }) {
            menu.addItem(ContextSeparatorItem())
            menu.addItem(ContextMenuItem(strings().aiConversationProfileControllerDeleteChat, handler: delete, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }
        AppMenu.show(menu: menu, event: event, for: view)
    }

    actionsDisposable.add((chats.changes |> deliverOnMainQueue).start(next: {
        guard let updated = chats.store.conversation(conversationId) else {
            navigation.close()
            return
        }
        let tied = chatAgents(updated)
        updateState { current in
            var current = current
            current.conversation = updated
            current.projects = chats.store.projects
            current.chatAgents = tied.ids
            current.hookTitles = tied.titles
            return current
        }
    }))
    if conversation.peer != nil {
        actionsDisposable.add((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents in
            updateState { current in
                var current = current
                current.agents = agents
                return current
            }
        }))
    }
    let openAgent: (Int) -> Void = { id in
        guard let agent = stateValue.with({ $0.agents.first { $0.id == id } }) else {
            chats.openProfile(agentId: id, for: window)
            return
        }
        navigation.push(AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { group in
            navigation.push(AIGroupProfileController(context: context, chats: chats, group: group, navigation: navigation))
        }))
    }
    let addAgent: (Int) -> Void = { id in
        guard let chat = stateValue.with({ $0.conversation.peer }) else {
            return
        }
        chats.addAgent(id, toChat: chat, conversation: conversationId) { error in
            if let error {
                alert(for: window, info: error)
            }
        }
    }
    let removeAgent: (Int) -> Void = { id in
        guard let chat = stateValue.with({ $0.conversation.peer }) else {
            return
        }
        let name = stateValue.with { state in state.agents.first { $0.id == id }?.name } ?? chats.agentName(id) ?? strings().aiConversationProfileControllerAgent
        let place = stateValue.with { $0.conversation.title }
        verifyAlert(for: window, header: strings().aiConversationProfileControllerRemoveAgent(name), information: strings().aiConversationProfileControllerRemoveAgentInfo(name, place), ok: strings().aiConversationProfileControllerRemove, successHandler: { _ in
            chats.removeAgent(id, fromChat: chat) { error in
                if let error {
                    alert(for: window, info: error)
                }
            }
        })
    }

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state -> InputDataSignalValue in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0
        let conversation = state.conversation

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        let subtitle = conversation.project.map { strings().aiConversationProfileControllerAIChatIn($0) } ?? strings().aiConversationProfileControllerAIChat
        let header = AIAgentProfileHeaderItem.Content(name: conversation.isMain ? AIAssistantConversations.mainTitle : conversation.title, role: subtitle, avatar: chatAvatar, animation: nil)
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable(header), comparable: nil, item: { initialSize, stableId in
            return AIAgentProfileHeaderItem(initialSize, stableId: stableId, context: context, content: header, playback: nil, actions: [
                AIProfileHeaderAction(title: strings().aiConversationProfileControllerMessage, symbol: "bubble.left.fill", handler: { _ in
                    message()
                }),
                AIProfileHeaderAction(title: strings().aiConversationProfileControllerRename, symbol: "pencil", handler: { _ in
                    rename()
                }),
                AIProfileHeaderAction(title: strings().aiConversationProfileControllerMore, symbol: "ellipsis", handler: { view in
                    more(view)
                }),
            ])
        }))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_title, data: .init(name: strings().aiConversationProfileControllerTitle, color: theme.colors.text, type: .nextContext(conversation.title), viewType: .firstItem, action: rename)))
        index += 1
        if !conversation.isMain {
            var items: [ContextMenuItem] = state.projects.filter { $0 != conversation.project }.map { project in
                ContextMenuItem(project, handler: {
                    chats.move(conversationId, toProject: project)
                })
            }
            if conversation.project != nil {
                items.append(ContextMenuItem(strings().aiConversationProfileControllerNoProject, handler: {
                    chats.move(conversationId, toProject: nil)
                }))
            }
            items.append(ContextMenuItem(strings().aiConversationProfileControllerNewProject, handler: {
                showModal(with: AIAssistantNameController(title: strings().aiConversationProfileControllerNewProjectTitle, value: "", done: { name in
                    if let project = chats.addProject(name) {
                        chats.move(conversationId, toProject: project)
                    }
                }), for: window)
            }))
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_project, data: .init(name: strings().aiConversationProfileControllerProject, color: theme.colors.text, type: .contextSelector(conversation.project ?? strings().aiConversationProfileControllerNone, items), viewType: .innerItem)))
            index += 1
        }
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_pinned, data: .init(name: strings().aiConversationProfileControllerPinned, color: theme.colors.text, type: .switchable(conversation.pinned), viewType: .innerItem, action: {
            chats.setPinned(conversationId, !stateValue.with { $0.conversation.pinned })
        })))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat_list, data: .init(name: strings().aiConversationProfileControllerShowInChatList, color: theme.colors.text, type: .switchable(conversation.chatList == true), viewType: .lastItem, action: {
            chats.setChatList(conversationId, stateValue.with { $0.conversation.chatList } != true)
        })))
        index += 1

        if conversation.peer != nil {
            entries.append(.sectionId(sectionId, type: .normal))
            sectionId += 1
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiConversationProfileControllerAgentsInChat), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            let rows = state.chatAgents.map(_id_chat_agent) + [_id_add_chat_agent]
            for id in state.chatAgents {
                let agent = state.agents.first { $0.id == id }
                let icon = agent.flatMap { AIAgentAvatarArtwork.image(emoji: $0.avatar.emoji, palette: $0.avatar.palette, shape: $0.avatar.shape, size: 30 * System.backingScale, flipped: true) }
                let detail = state.hookTitles[id].flatMap { $0.isEmpty ? nil : $0 }
                entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat_agent(id), data: .init(name: agent?.name ?? chats.agentName(id) ?? strings().aiConversationProfileControllerAgentWithId(String(id)), color: theme.colors.text, icon: icon, type: .next, viewType: bestGeneralViewType(rows, for: _id_chat_agent(id)), description: detail, action: {
                    openAgent(id)
                }, menuItems: {
                    return [ContextMenuItem(strings().aiConversationProfileControllerRemoveFromChat, handler: {
                        removeAgent(id)
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
                })))
                index += 1
            }
            let candidates = state.agents.filter { !state.chatAgents.contains($0.id) }
            let addItems = candidates.map { agent in
                ContextMenuItem(agent.name, handler: {
                    addAgent(agent.id)
                })
            }
            let addColor = addItems.isEmpty ? theme.colors.grayText : theme.colors.accent
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_add_chat_agent, data: .init(name: strings().aiConversationProfileControllerAddAgent, color: addColor, icon: AIAssistantChats.symbol("plus", color: addColor, size: 15), type: addItems.isEmpty ? .none : .contextSelector("", addItems), viewType: bestGeneralViewType(rows, for: _id_add_chat_agent), enabled: !addItems.isEmpty)))
            index += 1
            if state.chatAgents.isEmpty {
                let info = state.agents.isEmpty ? strings().aiConversationProfileControllerCreateAgentInfo : strings().aiConversationProfileControllerAddAgentInfo
                entries.append(.desc(sectionId: sectionId, index: index, text: .plain(info), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            } else {
                entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiConversationProfileControllerAgentsReplyInfo(state.agents.first { $0.id == state.chatAgents[0] }?.name ?? strings().aiConversationProfileControllerAgent)), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            }
            index += 1
        }

        if !conversation.isMain {
            entries.append(.sectionId(sectionId, type: .normal))
            sectionId += 1
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: strings().aiConversationProfileControllerDeleteChat, color: theme.colors.redUI, type: .none, viewType: .singleItem, action: delete)))
            index += 1
        }

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return InputDataSignalValue(entries: entries)
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiConversationProfileControllerChat, hasDone: false)
    getController = { [weak controller] in
        return controller
    }
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    return controller
}

private struct GroupProfileState: Equatable {
    var group: LocalAgentGroup
    var agents: [LocalAgentCustomAgent] = []
    var conversation: AIAssistantConversation?
    var saving = false
}

func AIGroupProfileController(context: any AccountContextProtocol, chats: AIAssistantChats, group: LocalAgentGroup, navigation: AIProfileNavigation?) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let service = AIAssistantService.shared
    let groupId = group.id
    let initialState = GroupProfileState(group: group, conversation: chats.store.conversation(group: groupId))
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((GroupProfileState) -> GroupProfileState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    let load: () -> Void = {
        actionsDisposable.add((service.perform { client -> Result<([LocalAgentGroup], [LocalAgentCustomAgent]), LocalAgentError> in
            return client.groups().flatMap { groups in client.agents().map { (groups, $0) } }
        } |> deliverOnMainQueue).start(next: { groups, agents in
            guard let updated = groups.first(where: { $0.id == groupId }) else {
                navigation?.close()
                return
            }
            updateState { current in
                var current = current
                current.group = updated
                current.agents = agents
                return current
            }
        }, error: { error in
            alert(for: window, info: AIAssistantChatContents.describe(error))
        }))
    }

    let save: (_ name: String?, _ members: [Int]?, _ discuss: Bool?, _ summary: Bool?) -> Void = { name, members, discuss, summary in
        updateState { current in
            var current = current
            current.saving = true
            return current
        }
        actionsDisposable.add((service.perform { $0.saveGroup(id: groupId, name: name, members: members, discuss: discuss, summary: summary) } |> deliverOnMainQueue).start(next: { saved in
            updateState { current in
                var current = current
                current.group = saved
                current.saving = false
                return current
            }
            chats.groupSaved(saved)
            if let conversation = chats.store.conversation(group: groupId), conversation.title != saved.name {
                chats.rename(conversation.id, title: saved.name)
            }
        }, error: { error in
            updateState { current in
                var current = current
                current.saving = false
                return current
            }
            alert(for: window, info: AIAssistantChatContents.describe(error))
            load()
        }))
    }

    let rename: () -> Void = {
        let name = stateValue.with { $0.group.name }
        showModal(with: AIAssistantNameController(title: strings().aiConversationProfileControllerRenameGroup, value: name, done: { name in
            save(name, nil, nil, nil)
        }), for: window)
    }
    let setMembers: ([Int]) -> Void = { members in
        guard !members.isEmpty else {
            return
        }
        updateState { current in
            var current = current
            current.group = LocalAgentGroup(id: current.group.id, name: current.group.name, members: members, discuss: current.group.discuss, summary: current.group.summary, avatar: current.group.avatar, created: current.group.created)
            return current
        }
        save(nil, members, nil, nil)
    }
    let delete: () -> Void = {
        let state = stateValue.with { $0 }
        verifyAlert(for: window, header: strings().aiConversationProfileControllerDeleteGroup, information: strings().aiConversationProfileControllerDeleteGroupConfirm(state.group.name), ok: strings().aiConversationProfileControllerDelete, successHandler: { _ in
            if let conversation = chats.store.conversation(group: groupId) {
                chats.deleteGroup(conversation.id) { deleted in
                    if deleted {
                        navigation?.close()
                    }
                }
                return
            }
            actionsDisposable.add((service.perform { $0.removeGroup(id: groupId) } |> deliverOnMainQueue).start(error: { error in
                if case let .agent(message) = error, message == AIAssistantChats.missingGroupError(groupId) {
                    navigation?.close()
                } else {
                    alert(for: window, info: AIAssistantChatContents.describe(error))
                }
            }, completed: {
                chats.loadGroups()
                navigation?.close()
            }))
        })
    }
    let toggleChatList: () -> Void = {
        let group = stateValue.with { $0.group }
        guard let conversation = chats.store.conversation(group: groupId) ?? chats.store.groupConversation(group: groupId, created: group.created, title: group.name) else {
            return
        }
        chats.setChatList(conversation.id, conversation.chatList != true)
    }
    let message: () -> Void = {
        guard let conversation = chats.store.conversation(group: groupId) else {
            return
        }
        navigation?.close()
        chats.open(conversation.id)
    }
    let more: (NSView) -> Void = { view in
        guard let event = NSApp.currentEvent else {
            return
        }
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(strings().aiConversationProfileControllerRename, handler: rename, itemImage: MenuAnimation.menu_edit.value))
        menu.addItem(ContextSeparatorItem())
        menu.addItem(ContextMenuItem(strings().aiConversationProfileControllerDeleteGroup, handler: delete, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        AppMenu.show(menu: menu, event: event, for: view)
    }

    var reloadOnAppear = false
    let openMember: (LocalAgentCustomAgent) -> Void = { agent in
        guard let navigation else {
            chats.openProfile(agent: agent, for: window)
            return
        }
        reloadOnAppear = true
        navigation.push(AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { [weak navigation] group in
            navigation?.push(AIGroupProfileController(context: context, chats: chats, group: group, navigation: navigation))
        }))
    }

    actionsDisposable.add((chats.changes |> deliverOnMainQueue).start(next: {
        let conversation = chats.store.conversation(group: groupId)
        updateState { current in
            var current = current
            current.conversation = conversation
            return current
        }
    }))

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state -> InputDataSignalValue in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0
        let group = state.group
        let byId = Dictionary(state.agents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        let names = group.members.compactMap { byId[$0]?.name }
        let role = names.isEmpty ? (strings().aiConversationProfileControllerAgentCountOther(group.members.count)) : names.joined(separator: ", ")
        let header = AIAgentProfileHeaderItem.Content(name: group.name, role: role, avatar: group.avatar, animation: nil)
        var actions: [AIProfileHeaderAction] = []
        if state.conversation != nil {
            actions.append(AIProfileHeaderAction(title: strings().aiConversationProfileControllerMessage, symbol: "bubble.left.fill", handler: { _ in
                message()
            }))
        }
        actions.append(AIProfileHeaderAction(title: strings().aiConversationProfileControllerRename, symbol: "pencil", handler: { _ in
            rename()
        }))
        actions.append(AIProfileHeaderAction(title: strings().aiConversationProfileControllerMore, symbol: "ellipsis", handler: { view in
            more(view)
        }))
        let headerActions = actions
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable([AnyHashable(header.name), AnyHashable(header.role), AnyHashable(header.avatar.emoji), AnyHashable(header.avatar.palette), AnyHashable(header.avatar.shape), AnyHashable(headerActions.count)]), comparable: nil, item: { initialSize, stableId in
            return AIAgentProfileHeaderItem(initialSize, stableId: stableId, context: context, content: header, playback: nil, actions: headerActions)
        }))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_title, data: .init(name: strings().aiConversationProfileControllerName, color: theme.colors.text, type: .nextContext(group.name), viewType: .singleItem, action: rename)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiConversationProfileControllerMembers), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let canAdd = group.members.count < LocalAgentGroup.maximumMembers
        let candidates = state.agents.filter { !group.members.contains($0.id) }
        for (i, member) in group.members.enumerated() {
            let agent = byId[member]
            let isLead = i == 0
            let icon = agent.map { AIAgentAvatarArtwork.image(emoji: $0.avatar.emoji, palette: $0.avatar.palette, shape: $0.avatar.shape, size: 30 * System.backingScale, flipped: true) } ?? nil
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_member(member), data: .init(name: agent?.name ?? strings().aiConversationProfileControllerAgentWithId(String(member)), color: theme.colors.text, icon: icon, type: agent == nil ? .none : .next, viewType: i == 0 ? .firstItem : .innerItem, description: isLead ? strings().aiConversationProfileControllerLead : agent?.role, action: {
                if let agent {
                    openMember(agent)
                }
            }, menuItems: {
                var items: [ContextMenuItem] = []
                if !isLead {
                    items.append(ContextMenuItem(strings().aiConversationProfileControllerMakeLead, handler: {
                        let members = stateValue.with { $0.group.members }
                        setMembers([member] + members.filter { $0 != member })
                    }, itemImage: MenuAnimation.menu_edit.value))
                }
                if group.members.count > 1 {
                    if !items.isEmpty {
                        items.append(ContextSeparatorItem())
                    }
                    items.append(ContextMenuItem(strings().aiConversationProfileControllerRemoveFromGroup, handler: {
                        setMembers(stateValue.with { $0.group.members }.filter { $0 != member })
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
                return items
            })))
            index += 1
        }
        let addItems = candidates.map { agent in
            ContextMenuItem(agent.name, handler: {
                setMembers(stateValue.with { $0.group.members } + [agent.id])
            })
        }
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_add_member, data: .init(name: strings().aiConversationProfileControllerAddMember, color: canAdd && !candidates.isEmpty ? theme.colors.accent : theme.colors.grayText, icon: AIAssistantChats.symbol("plus", color: canAdd && !candidates.isEmpty ? theme.colors.accent : theme.colors.grayText, size: 15), type: canAdd && !addItems.isEmpty ? .contextSelector("", addItems) : .none, viewType: group.members.isEmpty ? .singleItem : .lastItem, enabled: canAdd && !candidates.isEmpty)))
        index += 1
        let membersInfo = canAdd ? strings().aiConversationProfileControllerMembersInfo : strings().aiConversationProfileControllerMaximumMembersOther(Int(LocalAgentGroup.maximumMembers))
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(membersInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_discuss, data: .init(name: strings().aiConversationProfileControllerDiscussionRound, color: theme.colors.text, type: .switchable(group.discuss), viewType: .firstItem, enabled: !state.saving, action: {
            save(nil, nil, !stateValue.with { $0.group.discuss }, nil)
        })))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_summary, data: .init(name: strings().aiConversationProfileControllerLeadSummary, color: theme.colors.text, type: .switchable(group.summary), viewType: .innerItem, enabled: !state.saving, action: {
            save(nil, nil, nil, !stateValue.with { $0.group.summary })
        })))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_chat_list, data: .init(name: strings().aiConversationProfileControllerShowInChatList, color: theme.colors.text, type: .switchable(state.conversation?.chatList == true), viewType: .lastItem, action: toggleChatList)))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiConversationProfileControllerDiscussionInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_delete, data: .init(name: strings().aiConversationProfileControllerDeleteGroup, color: theme.colors.redUI, type: .none, viewType: .singleItem, action: delete)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        return InputDataSignalValue(entries: entries)
    }

    load()

    let controller = InputDataController(dataSignal: signal, title: strings().aiConversationProfileControllerGroup, hasDone: false)
    getController = { [weak controller] in
        return controller
    }
    controller.didAppear = { _ in
        if reloadOnAppear {
            reloadOnAppear = false
            load()
        }
    }
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    return controller
}

public func AIChatProfileModal(context: any AccountContextProtocol, conversation: AIAssistantConversation) -> InputDataModalController {
    let chats = AIAssistantChats.shared(context: context)
    let navigation = AIProfileNavigation()
    let controller = AIChatProfileController(context: context, chats: chats, conversation: conversation, navigation: navigation)
    return AIProfileNavigation.modal(controller, navigation: navigation)
}

public func AIGroupProfileModal(context: any AccountContextProtocol, group: LocalAgentGroup) -> InputDataModalController {
    let chats = AIAssistantChats.shared(context: context)
    let navigation = AIProfileNavigation()
    let controller = AIGroupProfileController(context: context, chats: chats, group: group, navigation: navigation)
    return AIProfileNavigation.modal(controller, navigation: navigation)
}

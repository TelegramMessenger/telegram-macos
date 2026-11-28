import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAnimations
import LocalAgent

private let _id_new_chat = InputDataIdentifier("_id_new_chat")
private let _id_new_project = InputDataIdentifier("_id_new_project")
private let _id_search = InputDataIdentifier("_id_search")
private let _id_empty = InputDataIdentifier("_id_empty")
private let _id_new_agent = InputDataIdentifier("_id_new_agent")
private let _id_shortcuts = InputDataIdentifier("_id_shortcuts")
private let _id_new_group = InputDataIdentifier("_id_new_group")

private func _id_group(_ id: Int32) -> InputDataIdentifier {
    return InputDataIdentifier("_id_group_\(id)")
}

private func _id_agent(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_agent_\(id)")
}

private func _id_chat(_ section: String, _ id: Int32) -> InputDataIdentifier {
    return InputDataIdentifier("_id_chat_\(section)_\(id)")
}

private func _id_project(_ name: String) -> InputDataIdentifier {
    return InputDataIdentifier("_id_project_\(name)")
}

private func _id_task(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_task_\(id)")
}

private func _id_automation(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_automation_\(id)")
}

private func _id_hook(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_hook_\(id)")
}

private final class Arguments {
    let context: any AccountContextProtocol
    let newChat: (String?) -> Void
    let newProject: () -> Void
    let open: (Int32) -> Void
    let chatMenu: (AIAssistantConversation) -> [ContextMenuItem]
    let projectMenu: (String) -> [ContextMenuItem]
    let taskMenu: (LocalAgentTask) -> [ContextMenuItem]
    let showTask: (LocalAgentTask) -> Void
    let automationMenu: (LocalAgentAutomation) -> [ContextMenuItem]
    let showAutomation: (LocalAgentAutomation) -> Void
    let updateSearch: (SearchState) -> Void
    var newAgent: () -> Void = {}
    var openAgent: (LocalAgentCustomAgent) -> Void = { _ in }
    var agentMenu: (LocalAgentCustomAgent) -> [ContextMenuItem] = { _ in [] }
    var toggleProject: (String) -> Void = { _ in }
    var showMore: (String) -> Void = { _ in }
    var removeTask: (LocalAgentTask) -> Void = { _ in }
    var clearTasks: () -> Void = {}
    var recentsMenu: () -> [ContextMenuItem] = { [] }
    var openShortcuts: (NSView?) -> Void = { _ in }
    var dragSection: (String, AIAssistantSidebarDragPhase, NSEvent) -> Void = { _, _, _ in }
    var newGroup: () -> Void = {}
    var groupMenu: (AIAssistantConversation) -> [ContextMenuItem] = { _ in [] }
    var showHook: (LocalAgentHook) -> Void = { _ in }
    var hookMenu: (LocalAgentHook) -> [ContextMenuItem] = { _ in [] }

    init(context: any AccountContextProtocol, newChat: @escaping (String?) -> Void, newProject: @escaping () -> Void, open: @escaping (Int32) -> Void, chatMenu: @escaping (AIAssistantConversation) -> [ContextMenuItem], projectMenu: @escaping (String) -> [ContextMenuItem], taskMenu: @escaping (LocalAgentTask) -> [ContextMenuItem], showTask: @escaping (LocalAgentTask) -> Void, automationMenu: @escaping (LocalAgentAutomation) -> [ContextMenuItem], showAutomation: @escaping (LocalAgentAutomation) -> Void, updateSearch: @escaping (SearchState) -> Void) {
        self.automationMenu = automationMenu
        self.showAutomation = showAutomation
        self.context = context
        self.newChat = newChat
        self.newProject = newProject
        self.open = open
        self.chatMenu = chatMenu
        self.projectMenu = projectMenu
        self.taskMenu = taskMenu
        self.showTask = showTask
        self.updateSearch = updateSearch
    }
}

private struct State: Equatable {
    var inTab: Bool = false
    var query: String = ""
    var current: Int32 = AIAssistantConversation.mainId
    var pinned: [AIAssistantConversation] = []
    var projects: [String] = []
    var projectChats: [String: [AIAssistantConversation]] = [:]
    var recents: [AIAssistantConversation] = []
    var fresh: Int32?
    var expanded: Set<String> = []
    var results: [AIAssistantConversation] = []
    var tasks: [LocalAgentTask] = []
    var automations: [LocalAgentAutomation] = []
    var hooks: [LocalAgentHook] = []
    var hookTitles: [Int64: String] = [:]
    var agents: [LocalAgentCustomAgent] = []
    var agentPeers: [Int: PeerEquatable] = [:]
    var currentAgent: Int?
    var agentUnread: [Int: Int] = [:]
    var collapsed: Set<String> = AIAssistantSidebar.collapsedProjects
    var order: [String] = AIAssistantSidebar.sectionOrder
    var peers: [Int64: PeerEquatable] = [:]
    var groups: [AIAssistantConversation] = []
    var groupPeers: [Int32: PeerEquatable] = [:]
    var groupPreviews: [Int32: String] = [:]
    var groupAvatars: [Int32: LocalAgentAvatar] = [:]
    var groupsSupported = false
    var busy: Set<Int32> = []
}

private func taskStatus(_ task: LocalAgentTask) -> String {
    let duration = task.seconds < 60 ? strings().aiAssistantSidebarControllerDurationSecondsOther(Int(task.seconds)) : strings().aiAssistantSidebarControllerDurationMinutesOther(Int(task.seconds / 60))
    switch task.status {
    case .running:
        return strings().aiAssistantSidebarControllerRunningDuration(duration)
    case .finished:
        return strings().aiAssistantSidebarControllerDoneDuration(duration)
    case .failed:
        return strings().aiAssistantSidebarControllerFailed
    case .stopped:
        return strings().aiAssistantSidebarControllerStopped
    }
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var index: Int32 = 0
    var visible = true

    func row(_ identifier: InputDataIdentifier, _ row: AIAssistantSidebarRow, action: @escaping () -> Void, menu: (() -> [ContextMenuItem])? = nil, remove: (() -> Void)? = nil, trailing: (() -> Void)? = nil) {
        defer { index += 1 }
        guard visible else { return }
        entries.append(.custom(sectionId: 0, index: index, value: .none, identifier: identifier, equatable: InputDataEquatable(row), comparable: nil, item: { initialSize, stableId in
            return AIAssistantSidebarRowItem(initialSize, stableId: stableId, row: row, account: arguments.context.account, action: action, menu: menu, remove: remove, trailing: trailing)
        }))
    }

    var sections = 0
    func section(_ key: String, _ title: String, count: Int?, actionTitle: String? = nil, action: (() -> Void)? = nil, menu: (() -> [ContextMenuItem])? = nil) {
        let collapsed = state.collapsed.contains("section:" + key)
        let first = sections == 0
        sections += 1
        entries.append(.custom(sectionId: 0, index: index, value: .none, identifier: InputDataIdentifier("_id_section_\(key)"), equatable: InputDataEquatable([title, "\(count ?? -1)", "\(collapsed)", actionTitle ?? "", "\(first)"]), comparable: nil, item: { initialSize, stableId in
            return AIAssistantSidebarSectionItem(initialSize, stableId: stableId, title: title, count: count, first: first, collapsed: collapsed, toggle: {
                arguments.toggleProject("section:" + key)
            }, actionTitle: collapsed ? nil : actionTitle, action: action, drag: AIAssistantSidebar.defaultOrder.contains(key) ? { phase, event in
                arguments.dragSection(key, phase, event)
            } : nil, menu: menu)
        }))
        index += 1
        visible = !collapsed
    }

    func text(_ kind: AIAssistantSidebarTextItem.Kind, _ value: String = "") {
        defer { index += 1 }
        guard visible else { return }
        let identifier = InputDataIdentifier("_id_text_\(index)")
        entries.append(.custom(sectionId: 0, index: index, value: .none, identifier: identifier, equatable: InputDataEquatable(value), comparable: nil, item: { initialSize, stableId in
            return AIAssistantSidebarTextItem(initialSize, stableId: stableId, kind: kind, text: value)
        }))
    }

    func rows<T>(_ list: [T], _ key: String, _ body: (T) -> Void) {
        let parentVisible = visible
        for (position, value) in list.enumerated() {
            visible = parentVisible && (state.expanded.contains(key) || position < AIAssistantSidebar.visibleLimit)
            body(value)
        }
        visible = parentVisible
    }

    func showMore(_ count: Int, _ key: String) {
        guard count > AIAssistantSidebar.visibleLimit else {
            return
        }
        let parentVisible = visible
        visible = parentVisible && !state.expanded.contains(key)
        defer { visible = parentVisible }
        row(InputDataIdentifier("_id_more_\(key)"), AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerShowMoreOther(Int(count - AIAssistantSidebar.visibleLimit)), symbol: "chevron.down", style: .muted), action: {
            arguments.showMore(key)
        })
    }

    func chatRows(_ list: [AIAssistantConversation], section: String) {
        rows(list, section) { conversation in
            row(_id_chat(section, conversation.id), AIAssistantSidebarRow(title: conversation.title, symbol: conversation.isMain ? "sparkles" : "bubble.left", selected: conversation.id == state.current, unread: conversation.unread, peer: conversation.peer.flatMap { state.peers[$0] } ?? conversation.agent.flatMap { state.agentPeers[$0] } ?? state.groupPeers[conversation.id], busy: state.busy.contains(conversation.id)), action: {
                arguments.open(conversation.id)
            }, menu: {
                conversation.group != nil ? arguments.groupMenu(conversation) : arguments.chatMenu(conversation)
            })
        }
        showMore(list.count, section)
    }

    if !state.inTab {
        text(.gap)
        row(_id_shortcuts, AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerShortcuts, symbol: "bolt", style: .accent), action: {
            arguments.openShortcuts(nil)
        })
        text(.gap)
        entries.append(.custom(sectionId: 0, index: index, value: .string(state.query), identifier: _id_search, equatable: InputDataEquatable("search"), comparable: nil, item: { initialSize, stableId in
            return AIAssistantSidebarSearchItem(initialSize, stableId: stableId, searchInteractions: SearchInteractions({ _, _ in }, { search in
                arguments.updateSearch(search)
            }), drawCustomSeparator: false, inset: NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12))
        }))
        index += 1
    }

    if !state.query.isEmpty {
        section("results", strings().aiAssistantSidebarControllerResults, count: state.results.count)
        if state.results.isEmpty {
            text(.note, strings().aiAssistantSidebarControllerNoChatsFound)
        } else {
            chatRows(state.results, section: "results")
        }
        return entries
    }

    text(.gap)
    row(_id_new_chat, AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerNewChat, symbol: "square.and.pencil", style: state.fresh == state.current ? .normal : .accent, selected: state.fresh == state.current), action: {
        arguments.newChat(nil)
    })

    let blocks: [String: () -> Void] = [
        "pinned": {
            if !state.pinned.isEmpty {
                section("pinned", strings().aiAssistantSidebarControllerPinned, count: state.pinned.count)
                chatRows(state.pinned, section: "pinned")
            }
        },
        "projects": {
            section("projects", strings().aiAssistantSidebarControllerProjects, count: state.projects.count)
            rows(state.projects, "projects") { project in
                let collapsed = state.collapsed.contains(project)
                row(_id_project(project), AIAssistantSidebarRow(title: project, symbol: collapsed ? "folder" : "folder.fill", accessory: collapsed ? "chevron.right" : "chevron.down", trailing: "square.and.pencil"), action: {
                    arguments.toggleProject(project)
                }, menu: {
                    arguments.projectMenu(project)
                }, trailing: {
                    arguments.newChat(project)
                })
                let parentVisible = visible
                visible = parentVisible && !collapsed
                let chats = state.projectChats[project] ?? []
                rows(chats, "project:" + project) { conversation in
                    row(_id_chat("project", conversation.id), AIAssistantSidebarRow(title: conversation.title, symbol: "bubble.left", selected: conversation.id == state.current, indent: 20, unread: conversation.unread, peer: conversation.peer.flatMap { state.peers[$0] }), action: {
                        arguments.open(conversation.id)
                    }, menu: {
                        arguments.chatMenu(conversation)
                    })
                }
                showMore(chats.count, "project:" + project)
                visible = parentVisible
            }
            showMore(state.projects.count, "projects")
            row(_id_new_project, AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerNewProject, symbol: "folder.badge.plus", style: .accent), action: arguments.newProject)
        },
        "recents": {
            if !state.recents.isEmpty {
                section("recents", strings().aiAssistantSidebarControllerRecents, count: state.recents.count, menu: arguments.recentsMenu)
                chatRows(state.recents, section: "recents")
            }
        },
        "agents": {
            section("agents", strings().aiAssistantSidebarControllerAgents, count: state.agents.count)
            rows(state.agents, "agents") { agent in
                row(_id_agent(agent.id), AIAssistantSidebarRow(title: agent.name, symbol: "person.crop.circle", selected: agent.id == state.currentAgent, unread: state.agentUnread[agent.id] ?? 0, peer: state.agentPeers[agent.id], avatar: state.agentPeers[agent.id] != nil ? agent.avatar : nil), action: {
                    arguments.openAgent(agent)
                }, menu: {
                    arguments.agentMenu(agent)
                })
            }
            showMore(state.agents.count, "agents")
            row(_id_new_agent, AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerNewAgent, symbol: "person.badge.plus", style: .accent), action: arguments.newAgent)
        },
        "groups": {
            guard state.groupsSupported || !state.groups.isEmpty else { return }
            section("groups", strings().aiAssistantSidebarControllerGroups, count: state.groups.count)
            rows(state.groups, "groups") { conversation in
                let preview = state.groupPreviews[conversation.id] ?? ""
                row(_id_group(conversation.id), AIAssistantSidebarRow(title: conversation.title, symbol: "person.3", detail: preview.isEmpty ? nil : preview, selected: conversation.id == state.current, unread: conversation.unread, peer: state.groupPeers[conversation.id], avatar: state.groupAvatars[conversation.id], busy: state.busy.contains(conversation.id)), action: {
                    arguments.open(conversation.id)
                }, menu: {
                    arguments.groupMenu(conversation)
                })
            }
            showMore(state.groups.count, "groups")
            if state.groupsSupported {
                row(_id_new_group, AIAssistantSidebarRow(title: strings().aiAssistantSidebarControllerNewGroup, symbol: "person.2.badge.plus", style: .accent), action: arguments.newGroup)
            }
        },
        "automations": {
            guard !state.automations.isEmpty else { return }
            section("automations", strings().aiAssistantSidebarControllerAutomations, count: state.automations.count)
            rows(state.automations, "automations") { automation in
                row(_id_automation(automation.id), AIAssistantSidebarRow(title: automation.kind == .watch ? strings().aiAssistantSidebarControllerWatch(automation.title) : automation.title, symbol: automation.kind == .watch ? "bell" : "clock", detail: automation.schedule, style: automation.paused ? .muted : .normal), action: {
                    arguments.showAutomation(automation)
                }, menu: {
                    arguments.automationMenu(automation)
                })
            }
            showMore(state.automations.count, "automations")
        },
        "tasks": {
            let finished = state.tasks.filter { $0.status != .running }
            if !state.tasks.isEmpty {
                section("tasks", strings().aiAssistantSidebarControllerBackgroundTasks, count: state.tasks.count, actionTitle: finished.isEmpty ? nil : strings().aiAssistantSidebarControllerClear, action: arguments.clearTasks)
                rows(state.tasks, "tasks") { task in
                    row(_id_task(task.id), AIAssistantSidebarRow(title: task.title, symbol: task.status == .running ? "gearshape.2" : task.status == .finished ? "checkmark.circle" : "xmark.circle", detail: taskStatus(task), removable: task.status != .running), action: {
                        arguments.showTask(task)
                    }, menu: {
                        arguments.taskMenu(task)
                    }, remove: {
                        arguments.removeTask(task)
                    })
                }
                showMore(state.tasks.count, "tasks")
            }
        },
        "hooks": {
            guard !state.hooks.isEmpty else { return }
            section("hooks", strings().aiAssistantSidebarControllerHooks, count: state.hooks.count)
            rows(state.hooks, "hooks") { hook in
                row(_id_hook(hook.id), AIAssistantSidebarRow(title: AIRoutineText.title(.hook(hook)), symbol: AIRoutineText.symbol(.hook(hook)), detail: AIRoutineText.schedule(.hook(hook), titles: state.hookTitles), style: hook.paused ? .muted : .normal), action: {
                    arguments.showHook(hook)
                }, menu: {
                    arguments.hookMenu(hook)
                })
            }
            showMore(state.hooks.count, "hooks")
        }
    ]
    for key in state.order {
        blocks[key]?()
    }
    visible = true
    text(.gap)
    return entries
}

final class AIAssistantSidebarTabActions {
    var newChat: () -> Void = {}
    var newTemporaryChat: () -> Void = {}
    var newProject: () -> Void = {}
    var openShortcuts: (NSView?) -> Void = { _ in }
    var updateSearch: (SearchState) -> Void = { _ in }
    var newGroup: () -> Void = {}
}

func AIAssistantSidebarController(context: any AccountContextProtocol, chats: AIAssistantChats, tab: AIAssistantSidebarTabActions? = nil, close: @escaping () -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let peersDisposable = MetaDisposable()
    let tasksDisposable = MetaDisposable()
    let agentsDisposable = MetaDisposable()
    let automationsDisposable = MetaDisposable()
    let service = AIAssistantService.shared
    let account = context.peerId.toInt64()

    var initialState = State()
    initialState.inTab = tab != nil
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var getController: (() -> ViewController?)? = nil
    var window: Window {
        return bestWindow(context, getController?())
    }

    var avatarStickersRequested = Set<String>()
    let prepareAvatarStickers: () -> Void = {
        let state = stateValue.with { $0 }
        var emojis = Set(state.agents.map(\.avatar.emoji))
        emojis.formUnion(state.groupAvatars.values.map(\.emoji))
        let missing = emojis.subtracting(avatarStickersRequested)
        guard !missing.isEmpty else {
            return
        }
        avatarStickersRequested.formUnion(missing)
        actionsDisposable.add((AIAgentAvatarPlayback.resolve(missing, diceCache: context.diceCache) |> deliverOnMainQueue).start(next: { stickers in
            for (emoji, item) in stickers {
                AIAgentAvatarPlayback.animatedEmojies[emoji] = item
            }
        }))
    }

    let reload: () -> Void = {
        let store = chats.store
        chats.settleLaunchChat()
        updateState { current in
            var current = current
            current.current = store.current
            let fresh = store.conversation(store.current).flatMap { !$0.isDisposable || $0.project != nil || !chats.isBlank($0.id) ? nil : $0.id }
            current.fresh = fresh
            current.pinned = store.pinned.filter { !$0.isMain }
            current.projects = store.projects
            current.projectChats = Dictionary(uniqueKeysWithValues: store.projects.map { ($0, store.inProject($0)) })
            let recents = store.recents.filter { $0.id != fresh && ($0.unread > 0 || (!$0.isMain && $0.agent != nil) || !chats.isBlank($0.id)) }
            current.recents = recents.filter { $0.unread > 0 } + recents.filter { $0.unread == 0 }
            current.currentAgent = store.conversation(store.current)?.agent
            current.hooks = chats.hooks
            current.agentUnread = Dictionary(store.conversations.compactMap { conversation in conversation.agent.map { ($0, conversation.unread) } }, uniquingKeysWith: +)
            current.results = current.query.isEmpty ? [] : store.search(current.query).filter { !$0.isMain }
            current.groups = store.conversations.filter { $0.group != nil }.sorted { $0.updated > $1.updated }
            current.groupPeers = Dictionary(current.groups.compactMap { conversation in chats.groupPeer(conversation).map { (conversation.id, PeerEquatable($0)) } }, uniquingKeysWith: { _, last in last })
            current.groupPreviews = Dictionary(current.groups.map { ($0.id, $0.preview ?? "") }, uniquingKeysWith: { _, last in last })
            current.busy = Set(store.conversations.map(\.id).filter { chats.isBusy($0) })
            current.groupAvatars = Dictionary(current.groups.compactMap { conversation in conversation.group.map { (conversation.id, chats.group(for: conversation)?.avatar ?? LocalAgentAvatar.default(for: $0, group: true)) } }, uniquingKeysWith: { _, last in last })
            return current
        }
        prepareAvatarStickers()
        let missing = Set(store.conversations.compactMap(\.peer)).subtracting(stateValue.with { $0.peers.keys })
        if !missing.isEmpty {
            peersDisposable.set((context.account.postbox.transaction { transaction -> [Int64: PeerEquatable] in
                var peers: [Int64: PeerEquatable] = [:]
                for id in missing {
                    if let peer = transaction.getPeer(PeerId(id)) {
                        peers[id] = PeerEquatable(peer)
                    }
                }
                return peers
            } |> deliverOnMainQueue).start(next: { peers in
                updateState { current in
                    var current = current
                    current.peers.merge(peers, uniquingKeysWith: { _, new in new })
                    return current
                }
            }))
        }
    }

    let loadTasks: () -> Void = {
        tasksDisposable.set((service.perform { $0.tasks() } |> deliverOnMainQueue).start(next: { tasks in
            updateState { current in
                var current = current
                current.tasks = tasks.filter { $0.belongs(toAccount: account) }.prefix(50).map { $0 }
                return current
            }
        }))
        let postbox = context.account.postbox
        agentsDisposable.set((service.perform { $0.agents() } |> map { ($0, AIAgentPeers.agentPeers($0, postbox: postbox)) } |> deliverOnMainQueue).start(next: { agents, peers in
            chats.agentPeersLoaded(peers)
            updateState { current in
                var current = current
                current.agents = agents
                current.agentPeers = peers.mapValues { PeerEquatable($0) }
                return current
            }
            prepareAvatarStickers()
        }))
        chats.loadGroups()
        automationsDisposable.set((service.perform { $0.automations() } |> deliverOnMainQueue).start(next: { automations in
            updateState { current in
                var current = current
                current.automations = automations.filter { $0.belongs(toAccount: account) }
                return current
            }
        }))
    }

    let askName: (String, String, @escaping (String) -> Void) -> Void = { title, value, done in
        showModal(with: AIAssistantNameController(title: title, value: value, done: done), for: window)
    }

    let inTab = tab != nil
    let startChat: (String?) -> Void = { project in
        close()
        if inTab {
            chats.tabPick = nil
        }
        chats.newChat(project: project)
    }
    let arguments = Arguments(context: context, newChat: startChat, newProject: {
        askName(strings().aiAssistantSidebarControllerNewProject, "", { name in
            if let project = chats.addProject(name) {
                startChat(project)
            }
        })
    }, open: { id in
        Logger.shared.log("AIAssistant", "sidebar open conversation \(id) inTab=\(inTab)")
        close()
        if inTab {
            chats.tabPick = id
        }
        chats.open(id)
    }, chatMenu: { conversation in
        var items: [ContextMenuItem] = []
        items.append(ContextMenuItem(strings().aiAssistantSidebarControllerProfile, handler: {
            if let agent = conversation.agent, let value = stateValue.with({ $0.agents.first(where: { $0.id == agent }) }) {
                chats.openProfile(agent: value, for: window)
            } else {
                chats.openProfile(conversation: conversation.id, for: window)
            }
        }, itemImage: MenuAnimation.menu_show_info.value))
        items.append(ContextMenuItem(strings().aiAssistantSidebarControllerRename, handler: {
            askName(strings().aiAssistantSidebarControllerRenameChat, conversation.title, { title in
                chats.rename(conversation.id, title: title)
            })
        }, itemImage: MenuAnimation.menu_edit.value))
        items.append(ContextMenuItem(conversation.pinned ? strings().aiAssistantSidebarControllerUnpin : strings().aiAssistantSidebarControllerPin, handler: {
            chats.setPinned(conversation.id, !conversation.pinned)
        }, itemImage: conversation.pinned ? MenuAnimation.menu_unpin.value : MenuAnimation.menu_pin.value))
        items.append(chats.chatListMenuItem(conversation.id))
        if !conversation.isMain {
            let move = ContextMenuItem(strings().aiAssistantSidebarControllerMoveToProject, itemImage: MenuAnimation.menu_folder.value)
            let submenu = ContextMenu()
            for project in chats.store.projects where project != conversation.project {
                submenu.addItem(ContextMenuItem(project, handler: {
                    chats.move(conversation.id, toProject: project)
                }))
            }
            if conversation.project != nil {
                submenu.addItem(ContextMenuItem(strings().aiAssistantSidebarControllerNoProject, handler: {
                    chats.move(conversation.id, toProject: nil)
                }))
            }
            submenu.addItem(ContextMenuItem(strings().aiAssistantSidebarControllerNewProjectMenu, handler: {
                askName(strings().aiAssistantSidebarControllerNewProject, "", { name in
                    chats.addProject(name)
                    chats.move(conversation.id, toProject: name)
                })
            }))
            move.submenu = submenu
            items.append(move)
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(strings().aiAssistantSidebarControllerDelete, handler: {
                verifyAlert(for: window, header: strings().aiAssistantSidebarControllerDeleteChat, information: strings().aiAssistantSidebarControllerDeleteChatInfo(conversation.title), ok: strings().aiAssistantSidebarControllerDelete, successHandler: { _ in
                    chats.delete(conversation.id)
                })
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }
        return items
    }, projectMenu: { project in
        return [
            ContextMenuItem(strings().aiAssistantSidebarControllerNewChatInProject, handler: {
                close()
                chats.newChat(project: project)
            }, itemImage: MenuAnimation.menu_plus.value),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAssistantSidebarControllerDeleteProject, handler: {
                chats.removeProject(project)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }, taskMenu: { task in
        if task.status == .running {
            return [ContextMenuItem(strings().aiAssistantSidebarControllerStop, handler: {
                actionsDisposable.add((service.perform { $0.stopTask(id: task.id) } |> deliverOnMainQueue).start(error: { error in
                    alert(for: window, info: AIAssistantChatContents.describe(error))
                }, completed: loadTasks))
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_stop_poll.value)]
        }
        return [ContextMenuItem(strings().aiAssistantSidebarControllerRetry, handler: {
            actionsDisposable.add((service.perform { $0.retryTask(id: task.id) } |> deliverOnMainQueue).start(error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }, completed: loadTasks))
        }, itemImage: MenuAnimation.menu_reload.value), ContextSeparatorItem(), ContextMenuItem(strings().aiAssistantSidebarControllerRemove, handler: {
            actionsDisposable.add((service.perform { $0.removeTask(id: task.id) } |> deliverOnMainQueue).start(completed: loadTasks))
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
    }, showTask: { task in
        showModal(with: AIAssistantTaskModal(task: task, retry: { task in
            actionsDisposable.add((service.perform { $0.retryTask(id: task.id) } |> deliverOnMainQueue).start(error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }, completed: loadTasks))
        }, stopped: loadTasks), for: window, morphSource: {
            return (getController?() as? InputDataController)?.tableView.item(stableId: InputDataEntryId.custom(_id_task(task.id)))?.view
        })
    }, automationMenu: { automation in
        return [
            ContextMenuItem(automation.paused ? strings().aiAssistantSidebarControllerResume : strings().aiAssistantSidebarControllerPause, handler: {
                actionsDisposable.add((service.perform { $0.pauseAutomation(id: automation.id, paused: !automation.paused) } |> deliverOnMainQueue).start(completed: loadTasks))
            }, itemImage: automation.paused ? MenuAnimation.menu_play.value : MenuAnimation.menu_pause.value),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAssistantSidebarControllerDelete, handler: {
                actionsDisposable.add((service.perform { $0.removeAutomation(id: automation.id) } |> deliverOnMainQueue).start(completed: loadTasks))
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }, showAutomation: { automation in
        showModal(with: AIAssistantAutomationModal(automation: automation, window: window, changed: loadTasks), for: window, morphSource: {
            return (getController?() as? InputDataController)?.tableView.item(stableId: InputDataEntryId.custom(_id_automation(automation.id)))?.view
        })
    }, updateSearch: { search in
        updateState { current in
            var current = current
            current.query = search.request
            current.results = search.request.isEmpty ? [] : chats.store.search(search.request).filter { !$0.isMain }
            return current
        }
    })

    let editAgent: (LocalAgentCustomAgent?) -> Void = { agent in
        showModal(with: AIAssistantAgentModal(agent: agent, save: { name, instructions, callNotes, completion in
            actionsDisposable.add(AIAssistantStoreAgent(id: agent?.id, name: name, instructions: instructions, callNotes: callNotes).start(next: { saved in
                completion(nil)
                loadTasks()
                if agent == nil {
                    close()
                    chats.openAgent(saved)
                } else {
                    chats.agentChanged(saved)
                }
            }, error: { error in
                completion(AIAssistantChatContents.describe(error))
            }))
        }), for: window)
    }

    arguments.showMore = { key in
        updateState { current in
            var current = current
            current.expanded.insert(key)
            return current
        }
    }

    arguments.toggleProject = { project in
        var collapsed = AIAssistantSidebar.collapsedProjects
        if collapsed.contains(project) {
            collapsed.remove(project)
        } else {
            collapsed.insert(project)
        }
        AIAssistantSidebar.collapsedProjects = collapsed
        updateState { current in
            var current = current
            current.collapsed = collapsed
            return current
        }
    }
    var sectionDrag: (ghost: View, line: View, start: NSPoint, origin: NSRect, target: String?)?
    let sectionHeader: (String) -> TableRowView? = { key in
        return (getController?() as? InputDataController)?.tableView.item(stableId: InputDataEntryId.custom(InputDataIdentifier("_id_section_\(key)")))?.view
    }
    let dropTarget: (String, NSEvent, NSView) -> (target: String?, line: NSRect?) = { key, event, container in
        let shown = stateValue.with { $0.order }.compactMap { other in sectionHeader(other).map { (other, $0) } }
        for (position, (other, view)) in shown.enumerated() {
            let rect = container.convert(view.bounds, from: view)
            let point = container.convert(event.locationInWindow, from: nil)
            if container.isFlipped ? point.y < rect.midY : point.y > rect.midY {
                guard other != key, position == 0 || shown[position - 1].0 != key else {
                    return (other, nil)
                }
                let top = container.isFlipped ? rect.minY + 4 : rect.maxY - 6
                return (other, NSMakeRect(rect.minX + 20, top, rect.width - 40, 2))
            }
        }
        if let last = shown.last, last.0 != key {
            let tableView = (getController?() as? InputDataController)?.tableView
            let end = tableView.flatMap { table in table.count > 0 ? table.viewNecessary(at: table.count - 1) : nil }
            let rect = end.map { container.convert($0.bounds, from: $0) }
            return (nil, rect.map { NSMakeRect($0.minX + 20, container.isFlipped ? $0.minY : $0.maxY - 2, $0.width - 40, 2) })
        }
        return (nil, nil)
    }
    arguments.dragSection = { key, phase, event in
        switch phase {
        case .began:
            guard let view = sectionHeader(key), let container = view.window?.contentView else {
                return
            }
            let origin = container.convert(view.bounds, from: view)
            let ghost = View(frame: origin)
            ghost.wantsLayer = true
            if let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                ghost.layer?.contents = image.cgImage
            }
            ghost.backgroundColor = theme.colors.background.withAlphaComponent(0.92)
            ghost.layer?.cornerRadius = 10
            ghost.layer?.shadowOpacity = 0.25
            ghost.layer?.shadowRadius = 8
            ghost.layer?.shadowOffset = NSMakeSize(0, -2)
            let line = View()
            line.backgroundColor = theme.colors.accent
            line.layer?.cornerRadius = 1
            line.isHidden = true
            container.addSubview(line)
            container.addSubview(ghost)
            view.alphaValue = 0.35
            sectionDrag = (ghost, line, container.convert(event.locationInWindow, from: nil), origin, key)
        case .moved:
            guard var drag = sectionDrag, let container = drag.ghost.superview else {
                return
            }
            let point = container.convert(event.locationInWindow, from: nil)
            drag.ghost.frame = drag.origin.offsetBy(dx: 0, dy: point.y - drag.start.y)
            let drop = dropTarget(key, event, container)
            drag.target = drop.line == nil ? key : drop.target
            if let line = drop.line {
                drag.line.frame = line
            }
            drag.line.isHidden = drop.line == nil
            sectionDrag = drag
        case .ended:
            guard let drag = sectionDrag else {
                return
            }
            sectionDrag = nil
            drag.ghost.removeFromSuperview()
            drag.line.removeFromSuperview()
            sectionHeader(key)?.alphaValue = 1
            guard drag.target != key else {
                return
            }
            let order = AIAssistantSidebar.move(key, before: drag.target, in: stateValue.with { $0.order })
            AIAssistantSidebar.sectionOrder = order
            updateState { current in
                var current = current
                current.order = order
                return current
            }
        }
    }
    arguments.openShortcuts = { source in
        let chats = AIAssistantChats.shared(context: context)
        chats.shortcuts.openLibrary(contents: chats.current, from: source ?? (getController?() as? InputDataController)?.tableView.item(stableId: InputDataEntryId.custom(_id_shortcuts))?.view)
    }
    tab?.newChat = {
        arguments.newChat(nil)
    }
    tab?.newTemporaryChat = {
        close()
        chats.tabPick = nil
        chats.newTemporaryChat()
    }
    tab?.newProject = arguments.newProject
    tab?.openShortcuts = arguments.openShortcuts
    tab?.updateSearch = arguments.updateSearch
    arguments.newGroup = {
        showModal(with: AIAssistantNewGroupModal(chats: chats, agentCreated: {
            loadTasks()
        }), for: window)
    }
    tab?.newGroup = arguments.newGroup
    let resolveHookTitles: () -> Void = {
        let known = stateValue.with { $0.hookTitles }
        let missing = Set(chats.hooks.flatMap { $0.chats ?? [] }).subtracting(known.keys)
        guard !missing.isEmpty else {
            return
        }
        actionsDisposable.add((AIRoutineChatTitles(context: context, ids: missing) |> deliverOnMainQueue).start(next: { titles in
            updateState { current in
                var current = current
                current.hookTitles.merge(titles, uniquingKeysWith: { _, new in new })
                return current
            }
        }))
    }
    let deleteHook: (LocalAgentRoutine, (() -> Void)?) -> Void = { routine, done in
        verifyAlert(for: window, header: strings().aiAssistantSidebarControllerDeleteHook, information: strings().aiAssistantSidebarControllerDeleteHookInfo(AIRoutineText.title(routine)), ok: strings().aiAssistantSidebarControllerDelete, successHandler: { _ in
            done?()
            actionsDisposable.add((service.perform { routine.remove(client: $0) } |> deliverOnMainQueue).start(error: { error in
                alert(for: window, info: AIAssistantChatContents.describe(error))
                chats.loadHooks()
            }, completed: {
                chats.routinesChanged()
                chats.loadHooks()
            }))
        })
    }
    let showHook: (LocalAgentHook) -> Void = { hook in
        weak var modal: InputDataModalController?
        let editor = AIRoutineEditorController(context: context, routine: .hook(hook), titles: stateValue.with { $0.hookTitles }, saved: { _ in
            chats.routinesChanged()
            chats.loadHooks()
            modal?.modal?.close()
        }, delete: { routine in
            deleteHook(routine, {
                modal?.modal?.close()
            })
        })
        editor.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
            modal?.modal?.close()
        })
        let controller = InputDataModalController(editor, size: NSMakeSize(400, 0))
        modal = controller
        showModal(with: controller, for: window)
    }
    arguments.showHook = showHook
    arguments.hookMenu = { hook in
        let routine = LocalAgentRoutine.hook(hook)
        return [
            ContextMenuItem(strings().aiAssistantSidebarControllerEdit, handler: {
                showHook(hook)
            }, itemImage: MenuAnimation.menu_edit.value),
            ContextMenuItem(hook.paused ? strings().aiAssistantSidebarControllerTurnOn : strings().aiAssistantSidebarControllerTurnOff, handler: {
                actionsDisposable.add((service.perform { routine.pause(!hook.paused, client: $0) } |> deliverOnMainQueue).start(error: { error in
                    alert(for: window, info: AIAssistantChatContents.describe(error))
                }, completed: {
                    chats.routinesChanged()
                    chats.loadHooks()
                }))
            }, itemImage: hook.paused ? MenuAnimation.menu_play.value : MenuAnimation.menu_pause.value),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAssistantSidebarControllerDelete, handler: {
                deleteHook(routine, nil)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }
    arguments.groupMenu = { conversation in
        return [
            ContextMenuItem(strings().aiAssistantSidebarControllerProfile, handler: {
                chats.openProfile(conversation: conversation.id, for: window)
            }, itemImage: MenuAnimation.menu_show_info.value),
            ContextMenuItem(strings().aiAssistantSidebarControllerRename, handler: {
                askName(strings().aiAssistantSidebarControllerRenameGroup, conversation.title, { name in
                    chats.renameGroup(conversation.id, name: name)
                })
            }, itemImage: MenuAnimation.menu_edit.value),
            chats.chatListMenuItem(conversation.id),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAssistantSidebarControllerDeleteGroupTitle, handler: {
                verifyAlert(for: window, header: strings().aiAssistantSidebarControllerDeleteGroupTitle, information: strings().aiAssistantSidebarControllerDeleteGroupInfo(conversation.title), ok: strings().aiAssistantSidebarControllerDelete, successHandler: { _ in
                    chats.deleteGroup(conversation.id)
                })
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }
    arguments.newAgent = {
        editAgent(nil)
    }
    arguments.removeTask = { task in
        updateState { current in
            var current = current
            current.tasks.removeAll { $0.id == task.id }
            return current
        }
        actionsDisposable.add((service.perform { $0.removeTask(id: task.id) } |> deliverOnMainQueue).start(completed: loadTasks))
    }
    arguments.recentsMenu = {
        let deletable = stateValue.with { $0.recents }.filter { !$0.isMain && $0.chatList != true }
        guard !deletable.isEmpty else {
            return []
        }
        return [ContextMenuItem(strings().aiAssistantSidebarControllerDeleteAll, handler: {
            verifyAlert(for: window, header: strings().aiAssistantSidebarControllerDeleteAllRecents, information: strings().aiAssistantSidebarControllerDeleteRecentsInfoOther(Int(deletable.count)), ok: strings().aiAssistantSidebarControllerDeleteAll, successHandler: { _ in
                for conversation in deletable {
                    chats.delete(conversation.id)
                }
            })
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
    }

    arguments.clearTasks = {
        let done = stateValue.with { $0.tasks.filter { $0.status != .running } }
        updateState { current in
            var current = current
            current.tasks.removeAll { $0.status != .running }
            return current
        }
        actionsDisposable.add((service.perform { client -> Result<Void, LocalAgentError> in
            for task in done {
                if case let .failure(error) = client.removeTask(id: task.id) {
                    return .failure(error)
                }
            }
            return .success(())
        } |> deliverOnMainQueue).start(completed: loadTasks))
    }
    arguments.openAgent = { agent in
        Logger.shared.log("AIAssistant", "sidebar open agent \(agent.id) inTab=\(inTab)")
        close()
        chats.openAgent(agent)
        if inTab {
            chats.tabPick = chats.store.current
        }
    }
    arguments.agentMenu = { agent in
        return [
            ContextMenuItem(strings().aiAssistantSidebarControllerProfile, handler: {
                chats.openProfile(agent: agent, for: window)
            }, itemImage: MenuAnimation.menu_show_info.value),
            ContextMenuItem(strings().aiAssistantSidebarControllerEdit, handler: {
                editAgent(agent)
            }, itemImage: MenuAnimation.menu_edit.value),
            chats.chatListMenuItem(agent: agent),
            ContextSeparatorItem(),
            ContextMenuItem(strings().aiAssistantSidebarControllerDelete, handler: {
                let confirm: (String) -> Void = { information in
                    verifyAlert(for: window, header: strings().aiAssistantSidebarControllerDeleteAgent, information: information, ok: strings().aiAssistantSidebarControllerDelete, successHandler: { _ in
                        actionsDisposable.add((service.perform { $0.removeAgent(id: agent.id) } |> deliverOnMainQueue).start(next: { removed in
                            chats.agentRemoved(agent.id, removedGroups: removed.groups)
                            loadTasks()
                        }, error: { error in
                            alert(for: window, info: AIAssistantChatContents.describe(error))
                        }))
                    })
                }
                actionsDisposable.add((service.perform { $0.agentProfile(id: agent.id) } |> deliverOnMainQueue).start(next: { profile in
                    confirm(AIAgentRemovalText(name: agent.name, routines: profile.routines, groups: profile.groups))
                }, error: { _ in
                    confirm(AIAgentRemovalText(name: agent.name, routines: [], groups: []))
                }))
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value),
        ]
    }

    reload()
    loadTasks()
    chats.loadHooks()
    resolveHookTitles()
    actionsDisposable.add((service.connection |> map { $0.status?.features.contains(AIAssistantChats.groupsFeature) == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { supported in
        updateState { current in
            var current = current
            current.groupsSupported = supported
            return current
        }
    }))
    actionsDisposable.add((chats.changes |> deliverOnMainQueue).start(next: {
        reload()
        resolveHookTitles()
    }))
    actionsDisposable.add((chats.taskChanges |> delay(0.3, queue: .mainQueue())).start(next: loadTasks))
    let ticker = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: {
        if stateValue.with({ $0.tasks.contains { $0.status == .running } }) {
            loadTasks()
        }
    }, queue: .mainQueue())
    ticker.start()
    actionsDisposable.add(ActionDisposable {
        ticker.invalidate()
    })
    actionsDisposable.add((Signal<Void, NoError>.single(()) |> then(.complete() |> suspendAwareDelay(3, queue: .mainQueue())) |> restart).start(next: loadTasks))

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments), animateEverything: true)
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantSidebarControllerChats)
    controller._frameRect = NSMakeRect(0, 0, AIAssistantSidebar.width, 460)
    controller._externalFirstResponder = { [weak controller] in
        controller?.window?.firstResponder
    }
    controller.didLoad = { controller, _ in
        controller.tableView.rowInsertionAnimation = .slideDown
        controller.tableView.rowRemovalAnimation = .slideUp
    }
    controller.bar = .init(height: 0)
    controller.getBackgroundColor = {
        .clear
    }

    getController = { [weak controller] in
        return controller
    }

    controller.onDeinit = {
        actionsDisposable.dispose()
        peersDisposable.dispose()
        tasksDisposable.dispose()
        agentsDisposable.dispose()
        automationsDisposable.dispose()
    }

    return controller
}

enum AIAssistantSidebar {
    static let width: CGFloat = 300
    static let visibleLimit = 10
    private static let collapsedKey = "ai_assistant_sidebar_collapsed"

    static var collapsedProjects: Set<String> {
        get {
            return Set(UserDefaults.standard.stringArray(forKey: collapsedKey) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: collapsedKey)
        }
    }
    static let inset: CGFloat = 8

    static let defaultOrder = ["pinned", "projects", "groups", "recents", "agents", "automations", "tasks", "hooks"]
    private static let orderKey = "ai_assistant_sidebar_order"

    static var sectionOrder: [String] {
        get {
            let saved = (UserDefaults.standard.stringArray(forKey: orderKey) ?? []).filter { defaultOrder.contains($0) }
            var order: [String] = []
            for key in saved where !order.contains(key) {
                order.append(key)
            }
            for (position, key) in defaultOrder.enumerated() where !order.contains(key) {
                let before = defaultOrder[..<position].last { order.contains($0) }
                order.insert(key, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            }
            return order
        }
        set {
            UserDefaults.standard.set(newValue, forKey: orderKey)
        }
    }

    static func move(_ key: String, before target: String?, in order: [String]) -> [String] {
        guard key != target, order.contains(key) else {
            return order
        }
        var result = order.filter { $0 != key }
        if let target, let index = result.firstIndex(of: target) {
            result.insert(key, at: index)
        } else {
            result.append(key)
        }
        return result
    }
}

func AIAssistantNameController(title: String, value: String, done: @escaping (String) -> Void) -> InputDataModalController {
    let _id_name = InputDataIdentifier("_id_name")
    let signal: Signal<InputDataSignalValue, NoError> = .single(InputDataSignalValue(entries: [
        .sectionId(0, type: .normal),
        .input(sectionId: 1, index: 0, value: .string(value), error: nil, identifier: _id_name, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAssistantSidebarControllerName, filter: { $0 }, limit: 80),
        .sectionId(1, type: .normal),
    ]))
    let controller = InputDataController(dataSignal: signal, title: title)
    var close: (() -> Void)? = nil
    controller.validateData = { data in
        let name = data[_id_name]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else {
            return .fail(.fields([_id_name: .shake]))
        }
        done(name)
        close?()
        return .none
    }
    let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantSidebarControllerSave, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true)
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(340, 0))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    return modalController
}

struct AIAssistantAgentTemplate: Equatable {
    let id: String
    let name: String
    let symbol: String
    let summary: String
    let instructions: String
    let callNotes: Bool
    let colors: [NSColor]

    var title: String {
        return name.isEmpty ? strings().aiAssistantSidebarControllerBlankAgent : name
    }

    static func rgb(_ value: UInt32) -> NSColor {
        return NSColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    static let blank = AIAssistantAgentTemplate(id: "blank", name: "", symbol: "plus", summary: strings().aiAssistantSidebarControllerBlankAgentSummary, instructions: "", callNotes: false, colors: [rgb(0x8e8e93), rgb(0x636366)])

    static let all: [AIAssistantAgentTemplate] = [
        AIAssistantAgentTemplate(id: "calls", name: strings().aiAssistantSidebarControllerCallNotes, symbol: "phone.fill", summary: strings().aiAssistantSidebarControllerCallNotesSummary, instructions: strings().aiAssistantSidebarControllerCallNotesInstructions, callNotes: true, colors: [rgb(0x34c759), rgb(0x1f9e57)]),
        AIAssistantAgentTemplate(id: "translator", name: strings().aiAssistantSidebarControllerTranslator, symbol: "character.bubble.fill", summary: strings().aiAssistantSidebarControllerTranslatorSummary, instructions: strings().aiAssistantSidebarControllerTranslatorInstructions, callNotes: false, colors: [rgb(0x5ac8fa), rgb(0x007aff)]),
        AIAssistantAgentTemplate(id: "editor", name: strings().aiAssistantSidebarControllerWritingEditor, symbol: "pencil", summary: strings().aiAssistantSidebarControllerWritingEditorSummary, instructions: strings().aiAssistantSidebarControllerEditorInstructions, callNotes: false, colors: [rgb(0xffb340), rgb(0xff8a00)]),
        AIAssistantAgentTemplate(id: "researcher", name: strings().aiAssistantSidebarControllerResearcher, symbol: "magnifyingglass", summary: strings().aiAssistantSidebarControllerResearcherSummary, instructions: strings().aiAssistantSidebarControllerResearcherInstructions, callNotes: false, colors: [rgb(0xbf5af2), rgb(0x8e44ec)]),
        blank,
    ]
}

typealias AIAssistantAgentSave = (String, String, Bool, @escaping (String?) -> Void) -> Void

func AIAssistantStoreAgent(id: Int?, name: String, instructions: String, callNotes: Bool) -> Signal<LocalAgentCustomAgent, LocalAgentError> {
    return AIAssistantService.shared.perform { $0.saveAgent(id: id, name: name, instructions: instructions) }
        |> deliverOnMainQueue
        |> map { saved in
            if callNotes {
                AIAssistantCallListener.setAgent(saved)
            } else if AIAssistantCallListener.agentId == saved.id {
                AIAssistantCallListener.setAgent(nil)
            }
            return saved
        }
}

func AIAssistantAgentModal(agent: LocalAgentCustomAgent?, save: @escaping AIAssistantAgentSave) -> InputDataModalController {
    if let agent {
        var close: (() -> Void)? = nil
        let editor = AIAssistantAgentEditor(agent: agent, template: .blank, save: save, close: { close?() })
        let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantSidebarControllerSave, accept: { [weak editor] in
            _ = editor?.returnKeyAction()
        }, singleButton: true)
        let modalController = InputDataModalController(editor, modalInteractions: modalInteractions, size: NSMakeSize(400, 0))
        editor.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
            close?()
        })
        close = { [weak modalController] in
            modalController?.modal?.close()
        }
        return modalController
    }
    var close: (() -> Void)? = nil
    var select: ((AIAssistantAgentTemplate) -> Void)? = nil
    var entries: [InputDataEntry] = [.sectionId(0, type: .normal)]
    var index: Int32 = 0
    entries.append(.desc(sectionId: 1, index: index, text: .plain(strings().aiAssistantSidebarControllerPickStartingPoint), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    let templates = AIAssistantAgentTemplate.all.filter { !$0.callNotes || AIAssistantCallRecorder.isSupported }
    for template in templates {
        entries.append(.custom(sectionId: 1, index: index, value: .none, identifier: InputDataIdentifier("_id_template_\(template.id)"), equatable: InputDataEquatable(template.id), comparable: nil, item: { initialSize, stableId in
            return AIAssistantTemplateRowItem(initialSize, stableId: stableId, template: template, action: {
                select?(template)
            })
        }))
        index += 1
    }
    entries.append(.sectionId(1, type: .normal))
    let root = InputDataController(dataSignal: .single(InputDataSignalValue(entries: entries)), title: strings().aiAssistantSidebarControllerNewAgentTitle, hasDone: false)
    let modalController = InputDataModalController(root, size: NSMakeSize(400, 0))
    modalController.didPopController = { controller in controller.afterDisappear() }
    root.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    select = { [weak modalController] template in
        guard let modalController else {
            return
        }
        let editor = AIAssistantAgentEditor(agent: nil, template: template, save: save, close: { close?() })
        editor._frameRect = modalController.frame.size.bounds
        editor.bar = .init(height: 0)
        editor.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modalController] in
            modalController?.pop(animated: true)
        }, isCloseButton: false)
        modalController.push(editor, animated: true)
    }
    return modalController
}

func AIAssistantAgentEditor(agent: LocalAgentCustomAgent?, template: AIAssistantAgentTemplate, save: @escaping AIAssistantAgentSave, close: @escaping () -> Void) -> InputDataController {
    struct State: Equatable {
        var name: String
        var instructions: String
        var callNotes: Bool
    }
    let _id_name = InputDataIdentifier("_id_name")
    let _id_instructions = InputDataIdentifier("_id_instructions")
    let _id_call_notes = InputDataIdentifier("_id_call_notes")
    let _id_create = InputDataIdentifier("_id_create")
    let isCallAgent = agent.map { AIAssistantCallListener.agentId == $0.id } ?? false
    let showsCallNotes = AIAssistantCallRecorder.isSupported && (template.callNotes || isCallAgent)
    let initial = State(name: agent?.name ?? template.name, instructions: agent?.instructions ?? template.instructions, callNotes: agent == nil ? template.callNotes : isCallAgent)
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let otherCallAgent = AIAssistantCallListener.agentId.map { $0 != agent?.id } ?? false
    var submit: (() -> Void)? = nil
    let signal: Signal<InputDataSignalValue, NoError> = statePromise.get() |> map { state in
        var entries: [InputDataEntry] = [
            .sectionId(0, type: .normal),
            .desc(sectionId: 1, index: 0, text: .plain(strings().aiAssistantSidebarControllerNameHeader), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)),
            .input(sectionId: 1, index: 1, value: .string(state.name), error: nil, identifier: _id_name, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAssistantSidebarControllerNamePlaceholder, filter: { $0 }, limit: 60),
            .sectionId(1, type: .normal),
            .desc(sectionId: 2, index: 2, text: .plain(strings().aiAssistantSidebarControllerInstructionsHeader), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)),
            .input(sectionId: 2, index: 3, value: .string(state.instructions), error: nil, identifier: _id_instructions, mode: .plain, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().aiAssistantSidebarControllerInstructionsPlaceholder, filter: { $0 }, limit: 8000),
            .desc(sectionId: 2, index: 4, text: .plain(strings().aiAssistantSidebarControllerAgentUsage), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)),
            .sectionId(2, type: .normal),
        ]
        if showsCallNotes {
            entries.append(.general(sectionId: 3, index: 5, value: .none, error: nil, identifier: _id_call_notes, data: .init(name: strings().aiAssistantSidebarControllerListenToCalls, color: theme.colors.text, type: .switchable(state.callNotes), viewType: .singleItem, action: {
                updateState { current in
                    var current = current
                    current.callNotes.toggle()
                    return current
                }
            })))
            let note = otherCallAgent && state.callNotes ? strings().aiAssistantSidebarControllerReplacesCallAgent : ""
            entries.append(.desc(sectionId: 3, index: 6, text: .plain(strings().aiAssistantSidebarControllerCallRecordingInfo + note), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
            entries.append(.sectionId(3, type: .normal))
        }
        if agent == nil {
            entries.append(.general(sectionId: 4, index: 7, value: .none, error: nil, identifier: _id_create, data: .init(name: strings().aiAssistantSidebarControllerCreateAgent, color: theme.colors.accent, type: .none, viewType: .singleItem, action: {
                submit?()
            })))
            entries.append(.sectionId(4, type: .normal))
        }
        return InputDataSignalValue(entries: entries)
    }
    let controller = InputDataController(dataSignal: signal, title: agent == nil ? template.title : strings().aiAssistantSidebarControllerEditAgentTitle, hasDone: false)
    controller.updateDatas = { data in
        updateState { current in
            var current = current
            current.name = data[_id_name]?.stringValue ?? current.name
            current.instructions = data[_id_instructions]?.stringValue ?? current.instructions
            return current
        }
        return .none
    }
    controller.validateData = { [weak controller] data in
        let name = data[_id_name]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let instructions = data[_id_instructions]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else {
            return .fail(.fields([_id_name: .shake]))
        }
        guard !instructions.isEmpty else {
            return .fail(.fields([_id_instructions: .shake]))
        }
        save(name, instructions, stateValue.with { $0.callNotes }, { error in
            if let error {
                if let window = controller?.window {
                    alert(for: window, info: error)
                }
            } else {
                close()
            }
        })
        return .none
    }
    submit = { [weak controller] in
        _ = controller?.returnKeyAction()
    }
    return controller
}

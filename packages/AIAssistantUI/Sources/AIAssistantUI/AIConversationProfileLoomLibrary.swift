import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import BasicAlerts
import Localization
import LocalAgent
import LoomCore
import LoomTelegram

extension AIProfileNavigation {
    func close() {
        if let host {
            let profileDepth = max(0, host.stackCount - hostDepth)
            for index in 0 ..< profileDepth {
                host.back(animated: index == profileDepth - 1)
            }
        } else {
            modal?.close()
        }
    }
}

func aiProfileAvatarName(_ avatar: LocalAgentAvatar, row: Bool = false) -> String {
    return "\(AIAgentAvatarLoomImages.prefix)\(avatar.emoji):\(avatar.palette):\(avatar.shape):\(row ? 2 : 1)"
}

private func aiProfileWindow(_ context: any AccountContextProtocol, _ call: LoomCall) -> Window {
    let screen = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
    return bestWindow(context, screen)
}

func aiChatProfileRecord(_ conversation: AIAssistantConversation, projects: [String], chatAgents: [Int], hookTitles: [Int: String], agents: [LocalAgentCustomAgent], agentName: (Int) -> String?) -> Value {
    let agentRows: [Value] = chatAgents.map { id in
        let agent = agents.first { $0.id == id }
        return .record([
            "id": .int(id),
            "name": .string(agent?.name ?? agentName(id) ?? ""),
            "detail": .string(hookTitles[id] ?? ""),
            "avatar": .string(agent.map { aiProfileAvatarName($0.avatar, row: true) } ?? ""),
        ])
    }
    let candidates: [Value] = agents.filter { !chatAgents.contains($0.id) }.map { .record(["title": .string($0.name), "id": .int($0.id)]) }
    let projectRows: [Value] = projects.map { .record(["title": .string($0), "id": .string($0), "current": .bool($0 == conversation.project)]) }
    return .record([
        "ready": .bool(true),
        "title": .string(conversation.title),
        "mainTitle": .string(AIAssistantConversations.mainTitle),
        "main": .bool(conversation.isMain),
        "project": .string(conversation.project ?? ""),
        "projects": .list(projectRows),
        "pinned": .bool(conversation.pinned),
        "chatList": .bool(conversation.chatList == true),
        "peer": .bool(conversation.peer != nil),
        "agents": .list(agentRows),
        "candidates": .list(candidates),
        "known": .int(agents.count),
    ])
}

func aiGroupProfileRecord(_ group: LocalAgentGroup, agents: [LocalAgentCustomAgent], conversation: AIAssistantConversation?, saving: Bool) -> Value {
    let byId = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    let members: [Value] = group.members.map { member in
        let agent = byId[member]
        return .record([
            "id": .int(member),
            "name": .string(agent?.name ?? ""),
            "role": .string(agent?.role ?? ""),
            "avatar": .string(agent.map { aiProfileAvatarName($0.avatar, row: true) } ?? ""),
            "known": .bool(agent != nil),
            "asLead": .list(([member] + group.members.filter { $0 != member }).map { .int($0) }),
            "without": .list(group.members.filter { $0 != member }.map { .int($0) }),
        ])
    }
    let names = group.members.compactMap { byId[$0]?.name }
    let candidates: [Value] = agents.filter { !group.members.contains($0.id) }.map { .record(["title": .string($0.name), "id": .int($0.id)]) }
    return .record([
        "ready": .bool(true),
        "name": .string(group.name),
        "names": .string(names.joined(separator: ", ")),
        "avatar": .string(aiProfileAvatarName(group.avatar)),
        "members": .list(members),
        "ids": .list(group.members.map { .int($0) }),
        "candidates": .list(candidates),
        "maximum": .int(LocalAgentGroup.maximumMembers),
        "discuss": .bool(group.discuss),
        "summary": .bool(group.summary),
        "saving": .bool(saving),
        "chat": .bool(conversation != nil),
        "chatList": .bool(conversation?.chatList == true),
    ])
}

func aiChatProfileLibrary(context: any AccountContextProtocol, chats: AIAssistantChats, navigation: AIProfileNavigation) -> (LoomLibraries, Disposable) {
    let libraries = LoomLibraries([LoomTelegramLibraries.aiProfile])
    let disposables = DisposableSet()
    var agents: [LocalAgentCustomAgent] = []
    var publish: (() -> Void)?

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
    func conversation(_ args: [Value]) -> AIAssistantConversation? {
        return args.first?.asInt.flatMap { chats.store.conversation(Int32($0)) }
    }

    libraries.implementSource("aiProfile.chat") { args, _, update in
        guard let id = args.first?.asInt.map(Int32.init) else { return {} }
        let send = {
            guard let current = chats.store.conversation(id) else {
                navigation.close()
                return
            }
            let tied = chatAgents(current)
            update(aiChatProfileRecord(current, projects: chats.store.projects, chatAgents: tied.ids, hookTitles: tied.titles, agents: agents, agentName: { chats.agentName($0) }))
        }
        publish = send
        send()
        let changes = (chats.changes |> deliverOnMainQueue).start(next: { send() })
        var agentsDisposable: Disposable?
        if chats.store.conversation(id)?.peer != nil {
            agentsDisposable = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { value in
                agents = value
                send()
            })
        }
        return {
            changes.dispose()
            agentsDisposable?.dispose()
            publish = nil
        }
    }
    libraries.implementAction("aiProfile.renameChat") { args, call in
        guard let current = conversation(args) else { return }
        if let modal = LoomScreens.controller(
            "ai.name",
            context: context,
            state: ["text": .string(current.title)],
            onResult: { value in
                if let title = value.asString {
                    chats.rename(current.id, title: title)
                }
            }
        ) as? LoomModalController {
            modal.screen.titleText = L.aiConversation.profileControllerRenameChat
            showModal(with: modal, for: aiProfileWindow(context, call))
        }
    }
    libraries.implementAction("aiProfile.openChat") { args, _ in
        guard let current = conversation(args) else { return }
        navigation.close()
        chats.open(current.id)
    }
    libraries.implementAction("aiProfile.deleteChat") { args, _ in
        guard let current = conversation(args) else { return }
        navigation.close()
        chats.delete(current.id)
    }
    libraries.implementAction("aiProfile.setPinned") { args, _ in
        guard args.count == 2, let current = conversation(args) else { return }
        chats.setPinned(current.id, args[1].isTruthy)
    }
    libraries.implementAction("aiProfile.setChatList") { args, _ in
        guard args.count == 2, let current = conversation(args) else { return }
        chats.setChatList(current.id, args[1].isTruthy)
    }
    libraries.implementAction("aiProfile.move") { args, _ in
        guard args.count == 2, let current = conversation(args) else { return }
        let project = args[1].text
        chats.move(current.id, toProject: project.isEmpty ? nil : project)
    }
    libraries.implementAction("aiProfile.newProject") { args, call in
        guard let current = conversation(args) else { return }
        if let modal = LoomScreens.controller(
            "ai.name",
            context: context,
            state: ["text": .string("")],
            onResult: { value in
                if let name = value.asString, let project = chats.addProject(name) {
                    chats.move(current.id, toProject: project)
                }
            }
        ) as? LoomModalController {
            modal.screen.titleText = L.aiConversation.profileControllerNewProjectTitle
            showModal(with: modal, for: aiProfileWindow(context, call))
        }
    }
    libraries.implementAction("aiProfile.openAgent") { args, call in
        guard let id = args.first?.asInt else { return }
        guard let agent = agents.first(where: { $0.id == id }) else {
            chats.openProfile(agentId: id, for: aiProfileWindow(context, call))
            return
        }
        if let screen = AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { group in
            if let screen = LoomScreens.controller(
                "ai.group.profile",
                context: context,
                native: ["chats": chats, "group": group, "navigation": navigation]
            ) as? LoomScreenController {
                navigation.push(screen)
            }
        }) {
            navigation.push(screen)
        }
    }
    libraries.implementAction("aiProfile.addAgent") { args, call in
        guard args.count == 2, let current = conversation(args), let chat = current.peer, let agent = args[1].asInt else { return }
        chats.addAgent(agent, toChat: chat, conversation: current.id) { error in
            if let error {
                alert(for: aiProfileWindow(context, call), info: error)
            }
        }
    }
    libraries.implementAction("aiProfile.removeAgent") { args, call in
        guard args.count == 2, let current = conversation(args), let chat = current.peer, let agent = args[1].asInt else { return }
        chats.removeAgent(agent, fromChat: chat) { error in
            if let error {
                alert(for: aiProfileWindow(context, call), info: error)
            }
        }
    }
    return (libraries, ActionDisposable {
        disposables.dispose()
        publish = nil
    })
}

func aiGroupProfileLibrary(context: any AccountContextProtocol, chats: AIAssistantChats, group initial: LocalAgentGroup, navigation: AIProfileNavigation?) -> (LoomLibraries, Disposable) {
    let libraries = LoomLibraries([LoomTelegramLibraries.aiProfile])
    let disposables = DisposableSet()
    let service = AIAssistantService.shared
    let groupId = initial.id
    var group = initial
    var agents: [LocalAgentCustomAgent] = []
    var saving = false
    var reloadOnAppear = false
    var publish: (() -> Void)?
    var window: (() -> Window)?

    let send = {
        publish?()
    }
    func load() {
        disposables.add((service.perform { client -> Result<([LocalAgentGroup], [LocalAgentCustomAgent]), LocalAgentError> in
            return client.groups().flatMap { groups in client.agents().map { (groups, $0) } }
        } |> deliverOnMainQueue).start(next: { groups, value in
            guard let updated = groups.first(where: { $0.id == groupId }) else {
                navigation?.close()
                return
            }
            group = updated
            agents = value
            send()
        }, error: { error in
            if let window = window?() {
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }
        }))
    }
    func save(name: String? = nil, members: [Int]? = nil, discuss: Bool? = nil, summary: Bool? = nil) {
        saving = true
        send()
        disposables.add((service.perform { $0.saveGroup(id: groupId, name: name, members: members, discuss: discuss, summary: summary) } |> deliverOnMainQueue).start(next: { saved in
            group = saved
            saving = false
            send()
            chats.groupSaved(saved)
            if let conversation = chats.store.conversation(group: groupId), conversation.title != saved.name {
                chats.rename(conversation.id, title: saved.name)
            }
        }, error: { error in
            saving = false
            send()
            if let window = window?() {
                alert(for: window, info: AIAssistantChatContents.describe(error))
            }
            load()
        }))
    }

    libraries.implementSource("aiProfile.group") { _, call, update in
        window = { [weak origin = call.origin as? NSView] in
            bestWindow(context, origin.flatMap { LoomScreenController.owner(of: $0) })
        }
        publish = {
            update(aiGroupProfileRecord(group, agents: agents, conversation: chats.store.conversation(group: groupId), saving: saving))
        }
        send()
        let changes = (chats.changes |> deliverOnMainQueue).start(next: { send() })
        load()
        return {
            changes.dispose()
            publish = nil
        }
    }
    libraries.implementAction("aiProfile.reloadGroup") { _, _ in
        if reloadOnAppear {
            reloadOnAppear = false
            load()
        }
    }
    libraries.implementAction("aiProfile.renameGroup") { _, call in
        if let modal = LoomScreens.controller(
            "ai.name",
            context: context,
            state: ["text": .string(group.name)],
            onResult: { value in
                if let name = value.asString {
                    save(name: name)
                }
            }
        ) as? LoomModalController {
            modal.screen.titleText = L.aiConversation.profileControllerRenameGroup
            showModal(with: modal, for: aiProfileWindow(context, call))
        }
    }
    libraries.implementAction("aiProfile.openGroupChat") { _, _ in
        guard let conversation = chats.store.conversation(group: groupId) else { return }
        navigation?.close()
        chats.open(conversation.id)
    }
    libraries.implementAction("aiProfile.deleteGroup") { _, call in
        if let conversation = chats.store.conversation(group: groupId) {
            chats.deleteGroup(conversation.id) { deleted in
                if deleted {
                    navigation?.close()
                }
            }
            return
        }
        disposables.add((service.perform { $0.removeGroup(id: groupId) } |> deliverOnMainQueue).start(error: { error in
            if case let .agent(message) = error, message == AIAssistantChats.missingGroupError(groupId) {
                navigation?.close()
            } else {
                alert(for: aiProfileWindow(context, call), info: AIAssistantChatContents.describe(error))
            }
        }, completed: {
            chats.loadGroups()
            navigation?.close()
        }))
    }
    libraries.implementAction("aiProfile.setMembers") { args, _ in
        let members = (args.count > 1 ? args[1].asList ?? [] : []).compactMap { $0.asInt }
        guard !members.isEmpty else { return }
        group = LocalAgentGroup(id: group.id, name: group.name, members: members, discuss: group.discuss, summary: group.summary, avatar: group.avatar, created: group.created)
        save(members: members)
    }
    libraries.implementAction("aiProfile.setDiscuss") { args, _ in
        guard args.count == 2 else { return }
        save(discuss: args[1].isTruthy)
    }
    libraries.implementAction("aiProfile.setSummary") { args, _ in
        guard args.count == 2 else { return }
        save(summary: args[1].isTruthy)
    }
    libraries.implementAction("aiProfile.setGroupChatList") { args, _ in
        guard args.count == 2, let conversation = chats.store.conversation(group: groupId) ?? chats.store.groupConversation(group: groupId, created: group.created, title: group.name) else { return }
        chats.setChatList(conversation.id, args[1].isTruthy)
    }
    libraries.implementAction("aiProfile.openMember") { args, call in
        guard args.count == 2, let id = args[1].asInt, let agent = agents.first(where: { $0.id == id }) else { return }
        guard let navigation else {
            chats.openProfile(agent: agent, for: aiProfileWindow(context, call))
            return
        }
        reloadOnAppear = true
        if let screen = AIAgentProfileController(context: context, chats: chats, agent: agent, navigation: navigation, openGroup: { [weak navigation] group in
            if let navigation, let screen = LoomScreens.controller(
                "ai.group.profile",
                context: context,
                native: ["chats": chats, "group": group, "navigation": navigation]
            ) as? LoomScreenController {
                navigation.push(screen)
            }
        }) {
            navigation.push(screen)
        }
    }
    return (libraries, ActionDisposable {
        disposables.dispose()
        publish = nil
        window = nil
    })
}

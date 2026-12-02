import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import DiceCache
import TelegramTheme
import TelegramUtils
import Localization
import InputDataUI
import LocalAgent
import LoomCore
import LoomUI
import LoomTelegram
import ShortPeerRow
import NeuralActivityUI

struct AIAssistantSidebarSnapshot: Equatable {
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
    var animatedAvatars: Set<String> = []
}

enum AIAssistantSidebarLoomLibrary {
    static func make(context: any AccountContextProtocol, chats: AIAssistantChats, inTab: Bool, shortcutSource: (() -> NSView?)? = nil, offline: AIAssistantSidebarSnapshot? = nil) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomPeerAvatars) {
        let symbols = AIAssistantSidebarSymbols(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let images = LoomPeerAvatars(account: context.account, fallback: symbols, placeholderFont: { _ in .avatar(8) })
        let session = AIAssistantSidebarSession(context: context, chats: chats, inTab: inTab, shortcutSource: shortcutSource, offline: offline, images: images)
        let libraries = LoomLibraries([LoomTelegramLibraries.assistantSidebar])
        libraries.implementSource("assistantSidebar.state") { _, _, update in
            session.start()
            let disposable = session.snapshots.get().start(next: { [weak session] snapshot in
                if let session { update(session.record(snapshot)) }
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("assistantSidebar.search") { args, _ in
            session.search(args[0].text)
        }
        libraries.implementSource("assistantSidebar.animating") { _, _, update in
            let disposable = session.animations.get().start(next: { keys in
                update(.record(Dictionary(uniqueKeysWithValues: keys.map { ($0, Value.bool(true)) })))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("assistantSidebar.playAvatar") { args, _ in
            session.playAvatar(args[0].text)
        }
        libraries.implementAction("assistantSidebar.saveLayout") { args, _ in
            guard offline == nil else { return }
            AIAssistantSidebar.collapsedProjects = Set((args[0].asList ?? []).map(\.text))
            AIAssistantSidebar.sectionOrder = (args[1].asList ?? []).map(\.text)
        }
        libraries.implement("assistantSidebar.symbol") { args in
            symbols.record(name: args[0].text, size: CGFloat(args[1].asDouble ?? 0), maxWidth: CGFloat(args[2].asDouble ?? 0), color: args[3].text)
        }
        var drag: AIAssistantSidebarDrag?
        libraries.implementAction("assistantSidebar.dragSection") { args, call in
            guard let view = call.origin as? LoomView else { return }
            if args[2].isTruthy {
                if let drag {
                    NSCursor.pop()
                    call.send("sectionDrop", [.string(drag.section), drag.target.map(Value.string) ?? .null])
                }
                drag = nil
                return
            }
            let dy = CGFloat(args[1].asDouble ?? 0)
            if drag == nil {
                guard abs(dy) > 4, let element = view.element(id: "section:" + args[0].text) else { return }
                NSCursor.closedHand.push()
                let startY = NSApp.currentEvent.map { view.convert($0.locationInWindow, from: nil).y - dy }
                drag = AIAssistantSidebarDrag(section: args[0].text, frame: view.rect(of: element), startY: startY)
            }
            guard var current = drag else { return }
            let sections = (args[3].asList ?? []).map(\.text)
            current.update(in: view, dy: dy, visible: sections, call: call)
            drag = current
        }
        libraries.implementAction("assistantSidebar.request") { args, call in
            session.request(args[0].text, item: args.count > 1 ? args[1] : .null, value: args.count > 2 ? args[2] : .null, call: call)
        }
        let initial = session.initial
        return (
            [
                "inTab": .bool(inTab),
                "query": .string(initial.query),
                "collapsed": .list(initial.collapsed.sorted().map(Value.string)),
                "expanded": .list(initial.expanded.sorted().map(Value.string)),
                "order": .list(initial.order.map(Value.string)),
                "limit": .int(AIAssistantSidebar.visibleLimit),
            ],
            libraries,
            { element, _ in
                guard element.style.image == "sidebar:busy" else { return nil }
                return AIAssistantSidebarActivity()
            },
            { [weak session] element in session?.avatarLayer(element) },
            images
        )
    }
}

private final class AIAssistantSidebarSession {
    let initial: AIAssistantSidebarSnapshot
    let snapshots: ValuePromise<AIAssistantSidebarSnapshot>
    private var snapshot: AIAssistantSidebarSnapshot
    private let context: any AccountContextProtocol
    private let chats: AIAssistantChats
    private let inTab: Bool
    private let shortcutSource: (() -> NSView?)?
    private let offline: Bool
    private let images: LoomPeerAvatars
    private let service = AIAssistantService.shared
    private let subscriptions = DisposableSet()
    private let peers = MetaDisposable()
    private let tasks = MetaDisposable()
    private let agents = MetaDisposable()
    private let automations = MetaDisposable()
    private let hookTitles = MetaDisposable()
    private let stickers = MetaDisposable()
    private var requests: [String: MetaDisposable] = [:]
    private var requestedEmojis: Set<String> = []
    private var resolvingEmojis: Set<String> = []
    private var avatarFiles: [String: TelegramMediaFile] = [:]
    private var avatars: [String: LocalAgentAvatar] = [:]
    private var animating: Set<String> = []
    let animations = ValuePromise<Set<String>>(Set(), ignoreRepeated: true)
    private var started = false

    init(context: any AccountContextProtocol, chats: AIAssistantChats, inTab: Bool, shortcutSource: (() -> NSView?)?, offline: AIAssistantSidebarSnapshot?, images: LoomPeerAvatars) {
        var initial = offline ?? AIAssistantSidebarSnapshot()
        initial.inTab = inTab
        if offline == nil { initial.groupsSupported = AIAssistantChats.groupsSupported }
        self.initial = initial
        self.snapshot = initial
        self.snapshots = ValuePromise(initial, ignoreRepeated: true)
        self.context = context
        self.chats = chats
        self.inTab = inTab
        self.shortcutSource = shortcutSource
        self.offline = offline != nil
        self.images = images
    }

    deinit {
        subscriptions.dispose()
        peers.dispose()
        tasks.dispose()
        agents.dispose()
        automations.dispose()
        hookTitles.dispose()
        stickers.dispose()
        for request in requests.values { request.dispose() }
    }

    private func update(_ change: (inout AIAssistantSidebarSnapshot) -> Void) {
        change(&snapshot)
        snapshots.set(snapshot)
    }

    func start() {
        guard !started, !offline else { return }
        started = true
        reload()
        loadTasks()
        chats.loadHooks()
        resolveHookTitles()
        subscriptions.add((service.connection |> map { $0.status?.features.contains(AIAssistantChats.groupsFeature) == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] supported in
            self?.update { $0.groupsSupported = supported }
        }))
        subscriptions.add((chats.changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.reload()
            self?.resolveHookTitles()
        }))
        subscriptions.add((chats.taskChanges |> delay(0.3, queue: .mainQueue())).start(next: { [weak self] in self?.loadTasks() }))
        let ticker = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: { [weak self] in
            guard let self, self.snapshot.tasks.contains(where: { $0.status == .running }) else { return }
            self.loadTasks()
        }, queue: .mainQueue())
        ticker.start()
        subscriptions.add(ActionDisposable { ticker.invalidate() })
        subscriptions.add((Signal<Void, NoError>.single(()) |> then(.complete() |> suspendAwareDelay(3, queue: .mainQueue())) |> restart).start(next: { [weak self] in self?.loadTasks() }))
    }

    private func reload() {
        let store = chats.store
        chats.settleLaunchChat()
        update { state in
            state.current = store.current
            let current = store.conversation(store.current)
            let fresh = current.flatMap { !$0.isDisposable || $0.project != nil || !chats.isBlank($0.id) ? nil : $0.id }
            state.fresh = fresh
            state.pinned = store.pinned.filter { !$0.isMain }
            state.projects = store.projects
            state.projectChats = Dictionary(uniqueKeysWithValues: store.projects.map { ($0, store.inProject($0)) })
            let recents = store.recents.filter { $0.id != fresh && ($0.unread > 0 || (!$0.isMain && $0.agent != nil) || !chats.isBlank($0.id)) }
            state.recents = recents.filter { $0.unread > 0 } + recents.filter { $0.unread == 0 }
            state.currentAgent = current?.agent
            state.hooks = chats.hooks
            state.agentUnread = Dictionary(store.conversations.compactMap { conversation in conversation.agent.map { ($0, conversation.unread) } }, uniquingKeysWith: +)
            state.results = results(state.query)
            state.groups = store.conversations.filter { $0.group != nil }.sorted { $0.updated > $1.updated }
            state.groupPeers = Dictionary(state.groups.compactMap { conversation in chats.groupPeer(conversation).map { (conversation.id, PeerEquatable($0)) } }, uniquingKeysWith: { _, last in last })
            state.groupPreviews = Dictionary(state.groups.map { ($0.id, $0.preview ?? "") }, uniquingKeysWith: { _, last in last })
            state.busy = Set(store.conversations.map(\.id).filter { chats.isBusy($0) })
            state.groupAvatars = Dictionary(state.groups.compactMap { conversation in conversation.group.map { (conversation.id, chats.group(for: conversation)?.avatar ?? LocalAgentAvatar.default(for: $0, group: true)) } }, uniquingKeysWith: { _, last in last })
        }
        prepareAvatarStickers()
        let missing = Set(store.conversations.compactMap(\.peer)).subtracting(snapshot.peers.keys)
        guard !missing.isEmpty else { return }
        peers.set((context.account.postbox.transaction { transaction in
            Dictionary(uniqueKeysWithValues: missing.compactMap { id in transaction.getPeer(PeerId(id)).map { (id, PeerEquatable($0)) } })
        } |> deliverOnMainQueue).start(next: { [weak self] peers in
            self?.update { $0.peers.merge(peers, uniquingKeysWith: { _, new in new }) }
        }))
    }

    private func results(_ query: String) -> [AIAssistantConversation] {
        query.isEmpty ? [] : chats.store.search(query).filter { !$0.isMain }
    }

    func search(_ query: String) {
        guard !offline else { return }
        let found = results(query)
        update {
            $0.query = query
            $0.results = found
        }
    }

    private func loadTasks() {
        let account = context.peerId.toInt64()
        tasks.set((service.perform { $0.tasks() } |> deliverOnMainQueue).start(next: { [weak self] tasks in
            self?.update { $0.tasks = Array(tasks.filter { $0.belongs(toAccount: account) }.prefix(50)) }
        }))
        let postbox = context.account.postbox
        agents.set((service.perform { $0.agents() } |> map { ($0, AIAgentPeers.agentPeers($0, postbox: postbox)) } |> deliverOnMainQueue).start(next: { [weak self] agents, peers in
            guard let self else { return }
            self.chats.agentPeersLoaded(peers)
            self.update {
                $0.agents = agents
                $0.agentPeers = peers.mapValues { PeerEquatable($0) }
            }
            self.prepareAvatarStickers()
        }))
        chats.loadGroups()
        automations.set((service.perform { $0.automations() } |> deliverOnMainQueue).start(next: { [weak self] automations in
            self?.update { $0.automations = automations.filter { $0.belongs(toAccount: account) } }
        }))
    }

    private func resolveHookTitles() {
        let missing = Set(chats.hooks.flatMap { $0.chats ?? [] }).subtracting(snapshot.hookTitles.keys)
        guard !missing.isEmpty else { return }
        hookTitles.set((AIRoutineChatTitles(context: context, ids: missing) |> deliverOnMainQueue).start(next: { [weak self] titles in
            self?.update { $0.hookTitles.merge(titles, uniquingKeysWith: { _, new in new }) }
        }))
    }

    private func prepareAvatarStickers() {
        var emojis = Set(snapshot.agents.map(\.avatar.emoji))
        emojis.formUnion(snapshot.groupAvatars.values.map(\.emoji))
        let missing = emojis.subtracting(requestedEmojis)
        guard !missing.isEmpty, missing != resolvingEmojis else { return }
        resolvingEmojis = missing
        stickers.set((AIAgentAvatarPlayback.resolve(missing, diceCache: context.diceCache) |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let self else { return }
            self.resolvingEmojis = []
            self.requestedEmojis.formUnion(missing)
            for emoji in missing {
                self.avatarFiles[emoji] = AIAgentAvatarPlayback.find(emoji, in: stickers)?.file._parse()
            }
            self.update { $0.animatedAvatars = Set(self.avatarFiles.keys) }
        }))
    }

    func record(_ state: AIAssistantSidebarSnapshot) -> Value {
        images.update((Array(state.peers.values) + state.agentPeers.values + state.groupPeers.values).map(\.peer))
        var renderedAvatars: [String: LocalAgentAvatar] = [:]

        func peerImage(_ peer: PeerEquatable?) -> Value {
            peer.map { .string(LoomPeerAvatars.name($0.peer.id)) } ?? .null
        }

        func chat(_ conversation: AIAssistantConversation, project: Bool = false, group: Bool = false) -> Value {
            let id = conversation.id
            let peer = group ? state.groupPeers[id] : conversation.peer.flatMap { state.peers[$0] } ?? (project ? nil : conversation.agent.flatMap { state.agentPeers[$0] } ?? state.groupPeers[id])
            let avatar = "group:\(id)"
            if group, peer != nil, let value = state.groupAvatars[id], state.animatedAvatars.contains(value.emoji) {
                renderedAvatars[avatar] = value
            }
            return .record([
                "id": .int(Int(id)), "title": .string(conversation.title), "project": conversation.project.map(Value.string) ?? .null,
                "kind": .string(conversation.group != nil && !project ? "group" : "chat"), "main": .bool(conversation.isMain),
                "pinned": .bool(conversation.pinned), "listed": .bool(offline ? conversation.chatList == true : chats.isInChatList(id)),
                "unread": .int(conversation.unread), "busy": .bool(!project && state.busy.contains(id)),
                "image": peerImage(peer), "avatar": renderedAvatars[avatar] == nil || !group ? .null : .string(avatar),
                "detail": group ? .string(state.groupPreviews[id] ?? "") : .null,
            ])
        }

        let projects: [Value] = state.projects.map { name in
            .record(["id": .string(name), "title": .string(name), "kind": .string("project"), "chats": .list((state.projectChats[name] ?? []).map { chat($0, project: true) })])
        }
        let agents: [Value] = state.agents.map { agent in
            let peer = state.agentPeers[agent.id]
            let avatar = "agent:\(agent.id)"
            if peer != nil, state.animatedAvatars.contains(agent.avatar.emoji) {
                renderedAvatars[avatar] = agent.avatar
            }
            return .record([
                "id": .int(agent.id), "title": .string(agent.name), "kind": .string("agent"), "unread": .int(state.agentUnread[agent.id] ?? 0),
                "listed": .bool(!offline && chats.store.conversation(agent: agent.id)?.chatList == true),
                "image": peerImage(peer), "avatar": renderedAvatars[avatar] == nil ? .null : .string(avatar),
            ])
        }
        let tasks: [Value] = state.tasks.map { task in
            let status: String
            switch task.status {
            case .running: status = "running"
            case .finished: status = "finished"
            case .failed: status = "failed"
            case .stopped: status = "stopped"
            }
            return .record(["id": .int(task.id), "title": .string(task.title), "kind": .string("task"), "status": .string(status), "seconds": .int(task.seconds)])
        }
        let automations: [Value] = state.automations.map { automation in
            .record(["id": .int(automation.id), "title": .string(automation.title), "kind": .string("automation"), "watch": .bool(automation.kind == .watch), "detail": .string(automation.schedule), "paused": .bool(automation.paused)])
        }
        let hooks: [Value] = state.hooks.map { hook in
            let routine = LocalAgentRoutine.hook(hook)
            return .record(["id": .int(hook.id), "title": .string(AIRoutineText.title(routine)), "kind": .string("hook"), "symbol": .string(AIRoutineText.symbol(routine)), "detail": .string(AIRoutineText.schedule(routine, titles: state.hookTitles)), "paused": .bool(hook.paused)])
        }
        let groups = state.groups.map { chat($0, group: true) }
        let pinned = state.pinned.map { chat($0) }
        let recents = state.recents.map { chat($0) }
        let results = state.results.map { chat($0) }
        avatars = renderedAvatars
        return .record([
            "current": .int(Int(state.current)), "fresh": state.fresh.map { .int(Int($0)) } ?? .null,
            "currentAgent": state.currentAgent.map(Value.int) ?? .null, "results": .list(results),
            "groupsSupported": .bool(state.groupsSupported),
            "sections": .record(["pinned": .list(pinned), "projects": .list(projects), "groups": .list(groups), "recents": .list(recents), "agents": .list(agents), "automations": .list(automations), "tasks": .list(tasks), "hooks": .list(hooks)]),
        ])
    }

    func request(_ operation: String, item: Value, value: Value, call: LoomCall) {
        guard !offline else { return }
        let id = item.asInt
        let chatId = id.flatMap(Int32.init(exactly:))
        let agent = snapshot.agents.first { $0.id == id }
        let window = ((call.origin as? NSView)?.window as? Window) ?? bestWindow(context, nil)
        let reload = { [weak self] in self?.loadTasks() }
        switch operation {
        case "newChat":
            if inTab && !value.isTruthy { chats.tabPick = nil }
            chats.newChat(project: item.asString)
        case "temporary":
            chats.tabPick = nil
            chats.newTemporaryChat()
        case "openChat":
            guard let chatId else { return }
            if inTab { chats.tabPick = chatId }
            chats.open(chatId)
        case "openAgent":
            guard let agent else { return }
            chats.openAgent(agent)
            if inTab { chats.tabPick = chats.store.current }
        case "shortcuts":
            let anchor = shortcutSource?() ?? (call.origin as? LoomView)?.interactionView(id: item.asString ?? "shortcuts")
            chats.shortcuts.openLibrary(contents: chats.current, from: anchor)
        case "askName":
            if let modal = LoomScreens.controller(
                "ai.name",
                context: context,
                state: ["text": .string(value.text)],
                onResult: { result in
                    if let name = result.asString {
                        call.send("nameEntered", [.string(name)])
                    }
                }
            ) as? LoomModalController {
                modal.screen.titleText = item.text
                showModal(with: modal, for: window)
            }
        case "addProject":
            let project = chats.addProject(item.text)
            call.send("projectAdded", [project.map(Value.string) ?? .null, value])
        case "removeProject":
            chats.removeProject(item.text)
        case "rename":
            if let chatId { chats.rename(chatId, title: value.text) }
        case "renameGroup":
            if let chatId { chats.renameGroup(chatId, name: value.text) }
        case "move":
            if let chatId { chats.move(chatId, toProject: value.asString) }
        case "pin":
            if let chatId { chats.setPinned(chatId, value.isTruthy) }
        case "chatList":
            if let chatId { chats.setChatList(chatId, value.isTruthy) }
        case "agentChatList":
            if let agent, let chatId = chats.chatListConversation(agent: agent) { chats.setChatList(chatId, value.isTruthy) }
        case "profile":
            guard let chatId else { return }
            if value.isTruthy, let agentId = chats.store.conversation(chatId)?.agent, let agent = snapshot.agents.first(where: { $0.id == agentId }) {
                chats.openProfile(agent: agent, for: window)
            } else {
                chats.openProfile(conversation: chatId, for: window)
            }
        case "agentProfile":
            if let agent { chats.openProfile(agent: agent, for: window) }
        case "newGroup":
            if let modal = LoomScreens.modal("ai.group.create", context: context, state: ["maximum": .int(LocalAgentGroup.maximumMembers)]) as? LoomModalController {
                modal.screen.observe("agentRevision") { _ in reload() }
                showModal(with: modal, for: window)
            }
        case "editAgent":
            guard id == nil || agent != nil else { return }
            let save: AIAssistantAgentSave = { [weak self] name, instructions, callNotes, completion in
                self?.perform("editAgent", AIAssistantStoreAgent(id: agent?.id, name: name, instructions: instructions, callNotes: callNotes), next: { [weak self] saved in
                    completion(nil)
                    reload()
                    guard let self else { return }
                    if agent != nil {
                        self.chats.agentChanged(saved)
                    } else if self.inTab {
                        self.chats.openAgent(saved)
                    } else {
                        self.update { state in
                            state.agents.removeAll { $0.id == saved.id }
                            state.agents.append(saved)
                        }
                        call.send("agentCreated", [.int(saved.id)])
                    }
                }, error: { error in completion(AIAssistantChatContents.describe(error)) })
            }
            guard let modal = LoomScreens.modal(
                agent != nil ? "ai.agent.basic" : "ai.agent.new",
                context: context,
                state: AIAssistantAgentEditorLoomLibrary.state(for: agent),
                native: ["save": save]
            ) else { return }
            showModal(with: modal, for: window)
        case "agentRemovalInfo":
            guard let agent else { return }
            perform(operation, service.perform { $0.agentProfile(id: agent.id) }, next: { profile in
                call.send("removalInfo", [item, .string(AIAgentRemovalText(name: agent.name, routines: profile.routines, groups: profile.groups))])
            }, error: { _ in
                call.send("removalInfo", [item, .string(AIAgentRemovalText(name: agent.name, routines: [], groups: []))])
            })
        case "deleteAgent":
            guard let agent else { return }
            perform(operation, service.perform { $0.removeAgent(id: agent.id) }, next: { [weak self] removed in
                self?.chats.agentRemoved(agent.id, removedGroups: removed.groups)
                reload()
            }, error: { call.send("sidebarError", [.string(AIAssistantChatContents.describe($0))]) })
        case "deleteChat":
            if let chatId { chats.delete(chatId) }
        case "deleteGroup":
            if let chatId { chats.deleteGroup(chatId) }
        case "deleteRecents":
            for value in item.asList ?? [] {
                guard let id = value.asInt.flatMap(Int32.init(exactly:)), let chat = chats.store.conversation(id), !chat.isMain, chat.chatList != true else { continue }
                chats.delete(id)
            }
        case "showTask":
            guard let id, let task = snapshot.tasks.first(where: { $0.id == id }),
                  let modal = LoomScreens.controller(
                      "ai.task",
                      context: context,
                      state: ["initialTask": AIAssistantTaskLoomLibrary.value(for: task)],
                      native: ["task": task],
                      onResult: { [weak self] result in
                          if let task = AIAssistantTaskLoomLibrary.task(from: result) {
                              self?.run("retryTask:\(task.id)", call: call, refresh: { reload() }) { $0.retryTask(id: task.id) }
                          }
                      }
                  ) as? LoomModalController else { return }
            modal.screen.observe("stopRevision") { _ in reload() }
            showModal(with: modal, for: window, morphSource: {
                (call.origin as? LoomView)?.interactionView(id: "row:tasks:\(id)")
            })
        case "stopTask":
            guard let id, snapshot.tasks.contains(where: { $0.id == id && $0.status == .running }) else { return }
            run("\(operation):\(id)", call: call, refresh: { reload() }) { $0.stopTask(id: id) }
        case "retryTask":
            guard let id, snapshot.tasks.contains(where: { $0.id == id && $0.status != .running }) else { return }
            run("\(operation):\(id)", call: call, refresh: { reload() }) { $0.retryTask(id: id) }
        case "removeTask":
            guard let id, snapshot.tasks.contains(where: { $0.id == id && $0.status != .running }) else { return }
            if value.isTruthy { update { $0.tasks.removeAll { $0.id == id } } }
            run("\(operation):\(id)", call: call, refresh: { reload() }) { $0.removeTask(id: id) }
        case "clearTasks":
            let completed = snapshot.tasks.filter { $0.status != .running }
            update { $0.tasks.removeAll { $0.status != .running } }
            run(operation, call: call, refresh: { reload() }) { client in
                for task in completed {
                    if case let .failure(error) = client.removeTask(id: task.id) { return .failure(error) }
                }
                return .success(())
            }
        case "showAutomation":
            guard let id, let automation = snapshot.automations.first(where: { $0.id == id }),
                  let modal = LoomScreens.controller(
                      "ai.automation",
                      context: context,
                      state: AIAssistantAutomationLoomLibrary.state(for: automation),
                      onResult: { result in
                          if result.asString == "deleted" { reload() }
                      }
                  ) as? LoomModalController else { return }
            modal.screen.titleText = AIAssistantAutomationLoomLibrary.title(for: automation)
            modal.screen.observe("revision") { _ in reload() }
            showModal(with: modal, for: window, morphSource: {
                (call.origin as? LoomView)?.interactionView(id: "row:automations:\(id)")
            })
        case "pauseAutomation":
            guard let id, snapshot.automations.contains(where: { $0.id == id }) else { return }
            run("\(operation):\(id)", call: call, refresh: { reload() }) { $0.pauseAutomation(id: id, paused: value.isTruthy) }
        case "removeAutomation":
            guard let id, snapshot.automations.contains(where: { $0.id == id }) else { return }
            run("\(operation):\(id)", call: call, refresh: { reload() }) { $0.removeAutomation(id: id) }
        case "showHook":
            guard let id, let hook = snapshot.hooks.first(where: { $0.id == id }), let modal = AIRoutineEditorModal(context: context, routine: .hook(hook), titles: snapshot.hookTitles, saved: { [weak self] _ in
                self?.refreshHooks()
            }, delete: { [weak self] routine in
                self?.removeHook(routine, id: id, call: call)
            }) else { return }
            showModal(with: modal, for: window)
        case "pauseHook":
            guard let id, let hook = snapshot.hooks.first(where: { $0.id == id }) else { return }
            let routine = LocalAgentRoutine.hook(hook)
            run("\(operation):\(id)", call: call, refresh: { [weak self] in self?.refreshHooks() }) { routine.pause(value.isTruthy, client: $0) }
        case "removeHook":
            guard let id, let hook = snapshot.hooks.first(where: { $0.id == id }) else { return }
            removeHook(.hook(hook), id: id, call: call)
        default:
            break
        }
    }

    private func refreshHooks() {
        chats.routinesChanged()
        chats.loadHooks()
    }

    private func removeHook(_ routine: LocalAgentRoutine, id: Int, call: LoomCall) {
        run("removeHook:\(id)", call: call, refresh: { [weak self] in self?.refreshHooks() }) { routine.remove(client: $0) }
    }

    private func run(_ key: String, call: LoomCall, refresh: @escaping () -> Void, _ operation: @escaping (LocalAgentClient) -> Result<Void, LocalAgentError>) {
        perform(key, service.perform(operation), next: { _ in }, error: { error in
            refresh()
            call.send("sidebarError", [.string(AIAssistantChatContents.describe(error))])
        }, completed: refresh)
    }

    private func perform<T>(_ key: String, _ signal: Signal<T, LocalAgentError>, next: @escaping (T) -> Void, error: @escaping (LocalAgentError) -> Void, completed: @escaping () -> Void = {}) {
        guard requests[key] == nil else { return }
        let request = MetaDisposable()
        requests[key] = request
        request.set((signal |> deliverOnMainQueue).start(next: next, error: { [weak self, weak request] failure in
            if let request, self?.requests[key] === request { self?.requests[key] = nil }
            error(failure)
        }, completed: { [weak self, weak request] in
            if let request, self?.requests[key] === request { self?.requests[key] = nil }
            completed()
        }))
    }

    func playAvatar(_ key: String) {
        guard avatars[key] != nil, animating.insert(key).inserted else { return }
        animations.set(animating)
    }

    private func finishAvatar(_ key: String) {
        guard animating.remove(key) != nil else { return }
        animations.set(animating)
    }

    func avatarLayer(_ element: Element) -> LoomHostedLayer? {
        let prefix = "sidebar:avatar:"
        let image = element.style.image
        guard image.hasPrefix(prefix) else { return nil }
        let key = String(image.dropFirst(prefix.count))
        guard let avatar = avatars[key], let file = avatarFiles[avatar.emoji] else { return nil }
        return AIAgentAvatarStickerLayer(account: context.account, file: file, avatar: avatar, fadesOut: false, finished: { [weak self] in
            self?.finishAvatar(key)
        })
    }
}

private struct AIAssistantSidebarDrag {
    let section: String
    let frame: CGRect
    let startY: CGFloat?
    var target: String?

    mutating func update(in view: LoomView, dy: CGFloat, visible: [String], call: LoomCall) {
        let point = (startY ?? frame.midY) + dy
        let headers = visible.compactMap { key in view.element(id: "section:" + key).map { (key, view.rect(of: $0)) } }
        var line: CGFloat?
        if let index = headers.firstIndex(where: { point < $0.1.midY }) {
            let (key, rect) = headers[index]
            if key != section, index == 0 || headers[index - 1].0 != section {
                target = key
                line = rect.minY + 4
            }
        } else if headers.last?.0 != section, let end = view.element(id: "sidebar-end") {
            line = view.rect(of: end).minY
            target = nil
        }
        if line == nil { target = section }
        call.send("sectionDrag", [.record([
            "section": .string(section), "y": .double(frame.minY + dy), "width": .double(frame.width),
            "height": .double(frame.height), "line": line.map { .double($0) } ?? .null,
        ])])
    }
}

private final class AIAssistantSidebarSymbols: LoomImageSource {
    private let fallback: LoomImageSource?
    private var cache: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func record(name: String, size: CGFloat, maxWidth: CGFloat, color: String) -> Value {
        let key = "sidebar:symbol:\(size):\(maxWidth):\(color):\(name)"
        let dimensions = image(key)?.backingSize ?? .zero
        return .record(["image": .string(key), "w": .double(dimensions.width), "h": .double(dimensions.height)])
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("sidebar:symbol:") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("sidebar:symbol:") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("sidebar:symbol:") else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(image(name), false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix("sidebar:symbol:") else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    private func image(_ key: String) -> CGImage? {
        let parts = key.split(separator: ":", maxSplits: 5)
        guard parts.count == 6, let pointSize = Double(parts[2]), let maxWidth = Double(parts[3]) else { return nil }
        let palette = theme.colors
        let color: NSColor
        switch parts[4] {
        case "accent": color = palette.accent
        case "text": color = palette.text
        default: color = palette.grayIcon
        }
        let coloredKey = key + color.description
        if let image = cache[coloredKey] { return image }
        let name = String(parts[5])
        guard var image = AIAssistantChats.symbol(name, color: color, size: pointSize) else { return nil }
        let width = image.backingSize.width
        if maxWidth > 0, width > maxWidth {
            image = AIAssistantChats.symbol(name, color: color, size: floor(pointSize * maxWidth / width)) ?? image
        }
        if cache.count >= 160 { cache.removeAll(keepingCapacity: true) }
        cache[coloredKey] = image
        return image
    }
}

private final class AIAssistantSidebarActivityShell: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class AIAssistantSidebarActivity: LoomNativeControl {
    private let activity = ChatNeuralActivityView(frame: NSMakeRect(0, 0, 18, 18))
    let view: NSView = AIAssistantSidebarActivityShell(frame: NSMakeRect(0, 0, 18, 18))

    init() {
        activity.autoresizingMask = [.width, .height]
        view.addSubview(activity)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let color = NSColor(cgColor: theme.color(element.style.foreground, default: "secondary")) ?? .secondaryLabelColor
        if activity.color != color { activity.color = color }
    }
}

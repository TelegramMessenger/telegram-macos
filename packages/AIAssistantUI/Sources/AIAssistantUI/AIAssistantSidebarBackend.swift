import Foundation
import InputDataUI
import LocalAgent
import LoomApp
import LoomTelegram
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramCoreBackend
import TelegramUtils

private struct AIAssistantSidebarSnapshot: Equatable {
    var current: Int32 = AIAssistantConversation.mainId
    var conversations: [AIAssistantConversation] = []
    var projects: [String] = []
    var blank: Set<Int32> = []
    var tasks: [LocalAgentTask] = []
    var automations: [LocalAgentAutomation] = []
    var hooks: [LocalAgentHook] = []
    var hookTitles: [Int64: String] = [:]
    var agents: [LocalAgentCustomAgent] = []
    var agentPeers: [Int: EnginePeer] = [:]
    var peers: [Int64: EnginePeer] = [:]
    var groupPeers: [Int32: EnginePeer] = [:]
    var groupAvatars: [Int32: LocalAgentAvatar] = [:]
    var groupsSupported = false
    var busy: Set<Int32> = []
    var animatedAvatars: Set<String> = []
}

final class AIAssistantSidebarState {
    private weak var host: AIAssistantSidebarHost?
    private let engine: TelegramEngine
    private let animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, service = AIAssistantService.shared
    private let snapshots: ValuePromise<AIAssistantSidebarSnapshot>
    private var snapshot: AIAssistantSidebarSnapshot
    private let subscriptions = DisposableSet(), peers = MetaDisposable(), tasks = MetaDisposable(), agents = MetaDisposable()
    private let automations = MetaDisposable(), hookTitles = MetaDisposable(), stickers = MetaDisposable()
    private var requests: [String: MetaDisposable] = [:], requestedEmojis: Set<String> = [], resolvingEmojis: Set<String> = []
    private var avatarFiles: [String: TelegramMediaFile] = [:], avatars: [String: LocalAgentAvatar] = [:]
    private var animating: [String: (frame: EmojiFrameRegistration, run: Int)] = [:]
    private let animations = ValuePromise<Value>(.record([:]), ignoreRepeated: true)
    private var animationRun = 0
    private var started = false

    init(host: AIAssistantSidebarHost, engine: TelegramEngine, animatedEmojies: @escaping (Set<String>) -> Signal<[String: StickerPackItem], NoError>) {
        self.host = host; self.engine = engine; self.animatedEmojies = animatedEmojies
        let initial = AIAssistantSidebarSnapshot(groupsSupported: AIAssistantChats.groupsSupported)
        self.snapshot = initial; self.snapshots = ValuePromise(initial, ignoreRepeated: true)
    }

    deinit {
        subscriptions.dispose(); peers.dispose(); tasks.dispose(); agents.dispose(); automations.dispose(); hookTitles.dispose(); stickers.dispose()
        requests.values.forEach { $0.dispose() }
    }

    private func update(_ change: (inout AIAssistantSidebarSnapshot) -> Void) { change(&snapshot); snapshots.set(snapshot) }

    func observeState(_ emit: @escaping (Value) -> Void) -> () -> Void {
        start()
        return snapshots.get().start(next: { [weak self] st in if let self { emit(self.record(st)) } }).dispose
    }

    func observeAnimating(_ emit: @escaping (Value) -> Void) -> () -> Void {
        animations.get().start(next: emit).dispose
    }

    func playAvatar(_ key: String) {
        guard animating[key] == nil, let avatar = avatars[key], let file = avatarFiles[avatar.emoji],
              let frame = EmojiFrames.register(file: file, engine: engine) else { return }
        animationRun += 1
        animating[key] = (frame, animationRun)
        publishAnimations()
    }

    private func publishAnimations() {
        animations.set(.record(Dictionary(uniqueKeysWithValues: animating.compactMap { key, item in
            guard let avatar = avatars[key] else { return nil }
            return (key, .record(["key": .string(item.frame.key), "run": .int(item.run),
                                  "palette": .int(avatar.palette), "shape": .int(avatar.shape)]))
        })))
    }

    private func start() {
        guard !started, let host else { return }
        started = true
        let chats = host.chats
        reload(); loadTasks(); chats.loadHooks(); resolveHookTitles()
        subscriptions.add((service.connection |> map { $0.status?.features.contains(AIAssistantChats.groupsFeature) == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] sup in self?.update { $0.groupsSupported = sup } }))
        subscriptions.add((chats.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reload(); self?.resolveHookTitles() }))
        subscriptions.add((chats.taskChanges |> delay(0.3, queue: .mainQueue())).start(next: { [weak self] in self?.loadTasks() }))
        let ticker = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: { [weak self] in
            guard let self, self.snapshot.tasks.contains(where: { $0.status == .running }) else { return }
            self.loadTasks()
        }, queue: .mainQueue())
        ticker.start(); subscriptions.add(ActionDisposable { ticker.invalidate() })
        subscriptions.add((Signal<Void, NoError>.single(()) |> then(.complete() |> suspendAwareDelay(3, queue: .mainQueue())) |> restart).start(next: { [weak self] in self?.loadTasks() }))
    }

    private func reload() {
        guard let host else { return }
        let chats = host.chats, store = chats.store
        chats.settleLaunchChat()
        update { state in
            state.current = store.current; state.conversations = store.conversations; state.projects = store.projects
            var ids = Set(store.recents.lazy.filter { $0.unread <= 0 }.map(\.id))
            if let current = store.conversation(store.current), current.isDisposable, current.project == nil { ids.insert(current.id) }
            state.blank = ids.filter { chats.isBlank($0) }; state.hooks = chats.hooks
            let groups = store.conversations.filter { $0.group != nil }
            state.groupPeers = Dictionary(groups.compactMap { c in chats.groupPeer(c).map { (c.id, EnginePeer($0)) } }, uniquingKeysWith: { _, l in l })
            state.busy = Set(store.conversations.map(\.id).filter { chats.isBusy($0) })
            state.groupAvatars = Dictionary(groups.compactMap { c in c.group.map { (c.id, chats.group(for: c)?.avatar ?? LocalAgentAvatar.default(for: $0, group: true)) } }, uniquingKeysWith: { _, l in l })
        }
        prepareAvatarStickers()
        let missing = Set(store.conversations.compactMap(\.peer)).subtracting(snapshot.peers.keys)
        guard !missing.isEmpty else { return }
        peers.set((engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0)) })) |> map { peers in
            Dictionary(uniqueKeysWithValues: missing.compactMap { id in (peers[EnginePeer.Id(id)] ?? nil).map { (id, $0) } })
        } |> deliverOnMainQueue).start(next: { [weak self] p in self?.update { $0.peers.merge(p, uniquingKeysWith: { _, n in n }) } }))
    }

    private func loadTasks() {
        guard let host else { return }
        let chats = host.chats, context = host.context, account = engine.account.peerId.toInt64()
        tasks.set((service.perform(account: account) { $0.tasks() } |> deliverOnMainQueue).start(next: { [weak self] t in self?.update { $0.tasks = Array(t.filter { $0.belongs(toAccount: account) }.prefix(50)) } }))
        agents.set((service.perform { $0.agents() } |> map { list -> ([LocalAgentCustomAgent], [Int: EngineRawPeer]) in
            let p = context.engine.agentPeers(list)
            DispatchQueue.main.async { chats.agentPeersLoaded(p) }
            return (list, p)
        } |> deliverOnMainQueue).start(next: { [weak self] a, p in
            guard let self else { return }
            self.update { $0.agents = a; $0.agentPeers = p.mapValues { EnginePeer($0) } }; self.prepareAvatarStickers()
        }))
        chats.loadGroups()
        automations.set((service.perform(account: account) { $0.automations() } |> deliverOnMainQueue).start(next: { [weak self] a in self?.update { $0.automations = a.filter { $0.belongs(toAccount: account) } } }))
    }

    private func resolveHookTitles() {
        guard let host else { return }
        let missing = Set(host.chats.hooks.flatMap { $0.chats ?? [] }).subtracting(snapshot.hookTitles.keys)
        guard !missing.isEmpty else { return }
        hookTitles.set((engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0)) })) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            var resolved: [Int64: String] = [:]
            for (pid, peer) in peers { if let peer { resolved[pid.toInt64()] = peer._asPeer().displayTitle } }
            self.update { $0.hookTitles.merge(resolved, uniquingKeysWith: { _, n in n }) }
        }))
    }

    private func prepareAvatarStickers() {
        var emojis = Set(snapshot.agents.map(\.avatar.emoji)); emojis.formUnion(snapshot.groupAvatars.values.map(\.emoji))
        let missing = emojis.subtracting(requestedEmojis)
        guard !missing.isEmpty, missing != resolvingEmojis else { return }
        resolvingEmojis = missing
        stickers.set((animatedEmojies(missing) |> deliverOnMainQueue).start(next: { [weak self] st in
            guard let self else { return }
            self.resolvingEmojis = []; self.requestedEmojis.formUnion(missing)
            for e in missing { self.avatarFiles[e] = aiFindSticker(e, in: st)?.file._parse() }
            self.update { $0.animatedAvatars = Set(self.avatarFiles.keys) }
        }))
    }

    private struct Conversation: Encodable {
        let id: Int32, title: String, updated: Int32, main: Bool, disposable: Bool, temporary: Bool, pinned: Bool
        let unread: Int, blank: Bool, busy: Bool, project: String?, listed: Bool?, agent: Int?, group: Int?
        let peerImage: String?, agentImage: String?, groupImage: String?, groupAvatar: String?, preview: String?
    }
    private struct Agent: Encodable { let id: Int, name: String, listed: Bool?, image: String?, avatar: String? }
    private struct TaskRow: Encodable { let id: Int, title: String, status: String, seconds: Int }
    private struct Automation: Encodable { let id: Int, title: String, kind: String, everyMinutes: Int, paused: Bool, nextRun: Double? }
    private struct Hook: Encodable { let id: Int, title: String, event: String, paused: Bool, chatIds: [String] }

    private func record(_ state: AIAssistantSidebarSnapshot) -> Value {
        guard let host else { return .null }
        host.images.update((Array(state.peers.values) + state.agentPeers.values + state.groupPeers.values).map { $0._asPeer() })
        var rendered: [String: LocalAgentAvatar] = [:]
        let peerImg: (EnginePeer?) -> String? = { $0?.id.avatarName }
        func avatar(_ key: String, _ peer: EnginePeer?, _ value: LocalAgentAvatar?) -> String? {
            guard peer != nil, let value, state.animatedAvatars.contains(value.emoji) else { return nil }
            rendered[key] = value; return key
        }
        let convs = state.conversations.map { c in
            let gp = state.groupPeers[c.id]
            return Conversation(id: c.id, title: c.title, updated: c.updated, main: c.isMain, disposable: c.isDisposable, temporary: c.isTemporary, pinned: c.pinned, unread: c.unread, blank: state.blank.contains(c.id), busy: state.busy.contains(c.id), project: c.project, listed: c.chatList, agent: c.agent, group: c.group, peerImage: peerImg(c.peer.flatMap { state.peers[$0] }), agentImage: peerImg(c.agent.flatMap { state.agentPeers[$0] }), groupImage: peerImg(gp), groupAvatar: avatar("group:\(c.id)", gp, state.groupAvatars[c.id]), preview: c.preview)
        }
        let ags = state.agents.map { Agent(id: $0.id, name: $0.name, listed: host.chats.store.conversation(agent: $0.id)?.chatList, image: peerImg(state.agentPeers[$0.id]), avatar: avatar("agent:\($0.id)", state.agentPeers[$0.id], $0.avatar)) }
        let replaced = animating.keys.filter { rendered[$0] != avatars[$0] }
        avatars = rendered
        if !replaced.isEmpty {
            for key in replaced { animating[key] = nil }
            publishAnimations()
        }
        return .record([
            "current": .int(Int(state.current)), "projects": .list(state.projects.map(Value.string)), "groupsSupported": .bool(state.groupsSupported), "now": .double(Date().timeIntervalSince1970),
            "conversations": (try? LoomValueEncoder.encode(convs)) ?? .list([]), "agents": (try? LoomValueEncoder.encode(ags)) ?? .list([]),
            "tasks": (try? LoomValueEncoder.encode(state.tasks.map { TaskRow(id: $0.id, title: $0.title, status: $0.status.rawValue, seconds: $0.seconds) })) ?? .list([]),
            "automations": (try? LoomValueEncoder.encode(state.automations.map { Automation(id: $0.id, title: $0.title, kind: $0.kind.rawValue, everyMinutes: $0.everyMinutes, paused: $0.paused, nextRun: $0.nextRun?.timeIntervalSince1970) })) ?? .list([]),
            "hooks": (try? LoomValueEncoder.encode(state.hooks.map { Hook(id: $0.id, title: $0.title, event: $0.event, paused: $0.paused, chatIds: ($0.chats ?? []).map(String.init)) })) ?? .list([]),
            "hookTitles": .record(Dictionary(uniqueKeysWithValues: state.hookTitles.map { (String($0.key), .string($0.value)) })),
        ])
    }

    func request(_ op: String, item: Value, value: Value, call: LoomCall) {
        guard let host else { return }
        let chats = host.chats, context = host.context, window = aiProfileWindow(context, call)
        let id = item.asInt, cid = id.flatMap(Int32.init(exactly:)), agent = snapshot.agents.first { $0.id == id }
        let reload: () -> Void = { [weak self] in self?.loadTasks() }
        switch op {
        case "finishAvatar":
            guard let key = item.asString, let run = value.asInt, animating[key]?.run == run else { return }
            animating[key] = nil
            publishAnimations()
        case "agentRemovalInfo":
            guard let agent else { return }
            let removal: ([LocalAgentRoutine], [LocalAgentGroup]) -> Value = { .record(["name": .string(agent.name), "routineKinds": .list($0.map { r in if case .hook = r { return .string("hook") }; return .string("automation") }), "groups": .list($1.map { .record(["name": .string($0.name), "members": .list($0.members.map(Value.int))]) })]) }
            perform(op, service.perform(account: engine.account.peerId.toInt64()) { $0.agentProfile(id: agent.id) }, next: { call.send("removalInfo", [item, removal($0.routines, $0.groups)]) }, error: { _ in call.send("removalInfo", [item, removal([], [])]) })
        case "deleteAgent":
            guard let agent else { return }
            perform(op, service.perform { $0.removeAgent(id: agent.id) }, next: { [weak chats] in chats?.agentRemoved(agent.id, removedGroups: $0.groups); reload() }, error: { call.send("sidebarError", [LoomAppDataAIAssistant.errorValue($0)]) })
        case "stopTask": if let id, snapshot.tasks.contains(where: { $0.id == id && $0.status == .running }) { run("\(op):\(id)", call: call, refresh: reload) { $0.stopTask(id: id) } }
        case "retryTask": if let id, snapshot.tasks.contains(where: { $0.id == id && $0.status != .running }) { run("\(op):\(id)", call: call, refresh: reload) { $0.retryTask(id: id) } }
        case "removeTask":
            guard let id, snapshot.tasks.contains(where: { $0.id == id && $0.status != .running }) else { return }
            if value.isTruthy { update { $0.tasks.removeAll { $0.id == id } } }
            run("\(op):\(id)", call: call, refresh: reload) { $0.removeTask(id: id) }
        case "clearTasks":
            let completed = snapshot.tasks.filter { $0.status != .running }
            update { $0.tasks.removeAll { $0.status != .running } }
            run(op, call: call, refresh: reload) { c in for t in completed { if case let .failure(e) = c.removeTask(id: t.id) { return .failure(e) } }; return .success(()) }
        case "pauseAutomation": if let id, snapshot.automations.contains(where: { $0.id == id }) { run("\(op):\(id)", call: call, refresh: reload) { $0.pauseAutomation(id: id, paused: value.isTruthy) } }
        case "removeAutomation": if let id, snapshot.automations.contains(where: { $0.id == id }) { run("\(op):\(id)", call: call, refresh: reload) { $0.removeAutomation(id: id) } }
        case "pauseHook": if let id, snapshot.hooks.contains(where: { $0.id == id }) { run("\(op):\(id)", call: call, refresh: { [weak self] in self?.refreshHooks() }) { $0.pauseHook(id: id, paused: value.isTruthy) } }
        case "removeHook": if let id, snapshot.hooks.contains(where: { $0.id == id }) { removeHook(id: id, call: call) }
        case "newChat": if !value.isTruthy { chats.tabPick = nil }; chats.newChat(project: item.asString)
        case "temporary": chats.tabPick = nil; chats.newTemporaryChat()
        case "openChat": if let cid { chats.tabPick = cid; chats.open(cid) }
        case "openAgent": if let agent { chats.openAgent(agent); chats.tabPick = chats.store.current }
        case "shortcuts": chats.shortcuts.openLibrary(contents: chats.current, from: (call.origin as? any LoomPageView).map { .element(item.asString ?? "shortcuts", in: $0) } ?? .automatic)
        case "askName": showAssistantNameModal(context: context, title: item.text, text: value.text, window: window) { call.send("nameEntered", [.string($0)]) }
        case "addProject": call.send("projectAdded", [chats.addProject(item.text).map(Value.string) ?? .null, value])
        case "removeProject": chats.removeProject(item.text)
        case "rename": if let cid { chats.rename(cid, title: value.text) }
        case "renameGroup": if let cid { chats.renameGroup(cid, name: value.text) }
        case "move": if let cid { chats.move(cid, toProject: value.asString) }
        case "pin": if let cid { chats.setPinned(cid, value.isTruthy) }
        case "chatList": if let cid { chats.setChatList(cid, value.isTruthy) }
        case "agentChatList": if let agent, let c = chats.chatListConversation(agent: agent) { chats.setChatList(c, value.isTruthy) }
        case "profile":
            guard let cid else { return }
            let profileAgent = value.isTruthy ? chats.store.conversation(cid)?.agent.flatMap { aid in snapshot.agents.first { $0.id == aid } } : nil
            if let profileAgent { chats.openProfile(agent: profileAgent, for: window) } else { chats.openProfile(conversation: cid, for: window) }
        case "agentProfile": if let agent { chats.openProfile(agent: agent, for: window) }
        case "newGroup":
            if let m = LoomScreens.modal("ai.group.create", context: context, state: ["maximum": .int(LocalAgentGroup.maximumMembers)]) {
                m.screen.observe("agentRevision") { _ in reload() }; LoomScreens.present(m, for: window)
            }
        case "editAgent":
            guard id == nil || agent != nil else { return }
            let save: AIAssistantAgentSave = { [weak self, weak host] name, instructions, callNotes, completion in
                host?.editDisposable.set((AIAssistantStoreAgent(id: agent?.id, name: name, instructions: instructions, callNotes: callNotes) |> deliverOnMainQueue).start(next: { [weak self, weak host] saved in
                    completion(nil); self?.loadTasks()
                    if agent != nil { host?.chats.agentChanged(saved) } else { host?.chats.openAgent(saved) }
                }, error: completion))
            }
            if let m = LoomScreens.modal(agent != nil ? "ai.agent.basic" : "ai.agent.new", context: context, state: AIAssistantLoomScreens.agentEditorState(for: agent), native: ["save": AIAgentSaveBox(save)]) { LoomScreens.present(m, for: window) }
        case "deleteChat": if let cid { chats.delete(cid) }
        case "deleteGroup": if let cid { chats.deleteGroup(cid) }
        case "deleteRecents":
            for v in item.asList ?? [] { if let c = v.asInt.flatMap(Int32.init(exactly:)), let conv = chats.store.conversation(c), !conv.isMain, conv.chatList != true { chats.delete(c) } }
        case "showTask":
            guard let id, let task = snapshot.tasks.first(where: { $0.id == id }), let m = LoomScreens.controller("ai.task", context: context, state: ["initialTask": task.loomValue], onResult: { [weak self] in
                if let t = LocalAgentTask(loom: $0) { self?.run("retryTask:\(t.id)", call: call, refresh: reload) { $0.retryTask(id: t.id) } }
            }) as? LoomScreenModal else { return }
            m.screen.observe("stopRevision") { _ in reload() }
            LoomScreens.present(m, for: window, source: (call.origin as? any LoomPageView).map { .element("row:tasks:\(id)", in: $0) } ?? .automatic)
        case "showAutomation":
            guard let id, let a = snapshot.automations.first(where: { $0.id == id }), let m = LoomScreens.controller("ai.automation", context: context, state: a.loomState, onResult: { if $0.asString == "deleted" { reload() } }) as? LoomScreenModal else { return }
            m.screen.observe("revision") { _ in reload() }
            LoomScreens.present(m, for: window, source: (call.origin as? any LoomPageView).map { .element("row:automations:\(id)", in: $0) } ?? .automatic)
        case "showHook":
            guard let id, let hook = snapshot.hooks.first(where: { $0.id == id }) else { return }
            LoomScreens.present("ai.routine", context: context, state: LocalAgentRoutine.hook(hook).loomState(titles: snapshot.hookTitles).merging(["modal": true]) { $1 }, window: window, onResult: { [weak self] v in
                if LoomAppDataAIAssistant.routineFrom(v) != nil { self?.refreshHooks() } else if v.asString == "delete" { self?.removeHook(id: id, call: call) }
            })
        default: break
        }
    }

    private func refreshHooks() { host?.chats.routinesChanged(); host?.chats.loadHooks() }
    private func removeHook(id: Int, call: LoomCall) { run("removeHook:\(id)", call: call, refresh: { [weak self] in self?.refreshHooks() }) { $0.removeHook(id: id) } }
    private func run(_ key: String, call: LoomCall, refresh: @escaping () -> Void, _ op: @escaping (LocalAgentClient) -> Result<Void, LocalAgentError>) {
        perform(key, service.perform(account: engine.account.peerId.toInt64(), op), next: { _ in }, error: { refresh(); call.send("sidebarError", [LoomAppDataAIAssistant.errorValue($0)]) }, completed: refresh)
    }
    private func perform<T>(_ key: String, _ signal: Signal<T, LocalAgentError>, next: @escaping (T) -> Void, error: @escaping (LocalAgentError) -> Void, completed: @escaping () -> Void = {}) {
        guard requests[key] == nil else { return }
        let req = MetaDisposable(); requests[key] = req
        req.set((signal |> deliverOnMainQueue).start(next: next, error: { [weak self, weak req] e in
            if let req, self?.requests[key] === req { self?.requests[key] = nil }; error(e)
        }, completed: { [weak self, weak req] in
            if let req, self?.requests[key] === req { self?.requests[key] = nil }; completed()
        }))
    }
}

extension AIAssistantSidebarHost {
    private func state(_ backend: LoomAppDataAccountBackend) -> AIAssistantSidebarState {
        if let sidebarState { return sidebarState }
        let created = AIAssistantSidebarState(host: self, engine: backend.engine, animatedEmojies: (backend.hooks.assistant as? AIAssistantLoomScreens)?.animatedEmojies ?? { _ in .single([:]) })
        sidebarState = created
        return created
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch requestRead.fields {
        case .assistantSidebarState: return state(backend).observeState { emit(LoomAppDataUpdate($0)) }
        case .assistantSidebarAnimating: return state(backend).observeAnimating { emit(LoomAppDataUpdate($0)) }
        case .assistantTabPresentation(let inputEnabled): return observeTab(presentation: true, active: inputEnabled, call: call) { emit(LoomAppDataUpdate($0)) }
        case .assistantTabOnStage(let inputEnabled): return observeTab(presentation: false, active: inputEnabled, call: call) { emit(LoomAppDataUpdate($0)) }
        default: return nil
        }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch requestAction.fields {
        case .assistantSidebarPlayAvatar(let inputAvatar): state(backend).playAvatar(inputAvatar)
        case .assistantSidebarSaveLayout(let inputCollapsed, let inputOrder):
            AIAssistantSidebar.collapsedProjects = Set(inputCollapsed.compactMap(\.asString))
            AIAssistantSidebar.savedSectionOrder = inputOrder.compactMap(\.asString)
        case .assistantSidebarDragSection(let inputSection, let inputDy, let inputEnded, let inputVisible):
            dragSection(inputSection, dy: CGFloat(inputDy), ended: inputEnded, visible: inputVisible.compactMap(\.asString), call: call)
        case .assistantSidebarRequest(let inputOperation, let inputItem, let inputValue):
            state(backend).request(inputOperation, item: inputItem, value: inputValue, call: call)
        case .assistantTabSetTabShown(let inputShown): chats.tabShown = inputShown
        case .assistantTabSetFloatingShown(let inputShown): if AIFloatingAssistant.isAvailable { AIFloatingAssistant.isShown = inputShown }
        default: return false
        }
        return true
    }
}

import Foundation; import PlatformServices
import LocalAgent
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

private func aiSidebarFindSticker(_ emoji: String, in stickers: [String: StickerPackItem]) -> StickerPackItem? {
    if let item = stickers[emoji] { return item }
    let norm: (String) -> String = { String(String.UnicodeScalarView($0.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E })) }
    let key = norm(emoji)
    return stickers[key] ?? stickers.first(where: { norm($0.key) == key })?.value
}

private struct LoomAISidebarSnapshot: Equatable {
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

private final class LoomAISidebarState {
    private let engine: TelegramEngine, s: LoomAppDataAccountHooks.AISidebar, avatarName: (PeerId) -> String
    private let animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, service = AIAssistantService.shared
    private let snapshots: ValuePromise<LoomAISidebarSnapshot>
    private var snapshot: LoomAISidebarSnapshot
    private let subscriptions = DisposableSet(), peers = MetaDisposable(), tasks = MetaDisposable(), agents = MetaDisposable()
    private let automations = MetaDisposable(), hookTitles = MetaDisposable(), stickers = MetaDisposable()
    private var requests: [String: MetaDisposable] = [:], requestedEmojis: Set<String> = [], resolvingEmojis: Set<String> = []
    private var avatarFiles: [String: TelegramMediaFile] = [:], avatars: [String: LocalAgentAvatar] = [:], animating: Set<String> = []
    private let animations = ValuePromise<Set<String>>(Set(), ignoreRepeated: true)
    private var started = false

    init(engine: TelegramEngine, sidebar: LoomAppDataAccountHooks.AISidebar, avatarName: @escaping (PeerId) -> String, animatedEmojies: @escaping (Set<String>) -> Signal<[String: StickerPackItem], NoError>) {
        self.engine = engine; self.s = sidebar; self.avatarName = avatarName; self.animatedEmojies = animatedEmojies
        let initial = LoomAISidebarSnapshot(groupsSupported: sidebar.groupsSupported)
        self.snapshot = initial; self.snapshots = ValuePromise(initial, ignoreRepeated: true)
    }

    deinit {
        subscriptions.dispose(); peers.dispose(); tasks.dispose(); agents.dispose(); automations.dispose(); hookTitles.dispose(); stickers.dispose()
        requests.values.forEach { $0.dispose() }
    }

    private func update(_ change: (inout LoomAISidebarSnapshot) -> Void) { change(&snapshot); snapshots.set(snapshot) }

    func observeState(_ emit: @escaping (Value) -> Void) -> () -> Void {
        start()
        return snapshots.get().start(next: { [weak self] st in if let self { emit(self.record(st)) } }).dispose
    }

    func observeAnimating(_ emit: @escaping (Value) -> Void) -> () -> Void {
        animations.get().start(next: { emit(.record(Dictionary(uniqueKeysWithValues: $0.map { ($0, .bool(true)) }))) }).dispose
    }

    func playAvatar(_ key: String) {
        guard avatars[key] != nil, animating.insert(key).inserted else { return }
        animations.set(animating)
    }

    private func start() {
        guard !started else { return }
        started = true
        reload(); loadTasks(); s.uiAction("loadHooks", .null, .null, nil, LoomCall(origin: nil, send: { _, _ in }), { _, _ in }); resolveHookTitles()
        let feature = s.groupsFeature
        subscriptions.add((service.connection |> map { $0.status?.features.contains(feature) == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] sup in self?.update { $0.groupsSupported = sup } }))
        subscriptions.add((s.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.reload(); self?.resolveHookTitles() }))
        subscriptions.add((s.taskChanges |> delay(0.3, queue: .mainQueue())).start(next: { [weak self] in self?.loadTasks() }))
        let ticker = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: { [weak self] in
            guard let self, self.snapshot.tasks.contains(where: { $0.status == .running }) else { return }
            self.loadTasks()
        }, queue: .mainQueue())
        ticker.start(); subscriptions.add(ActionDisposable { ticker.invalidate() })
        subscriptions.add((Signal<Void, NoError>.single(()) |> then(.complete() |> suspendAwareDelay(3, queue: .mainQueue())) |> restart).start(next: { [weak self] in self?.loadTasks() }))
    }

    private func reload() {
        let store = s.store; s.settle()
        update { state in
            state.current = store.current; state.conversations = store.conversations; state.projects = store.projects
            var ids = Set(store.recents.lazy.filter { $0.unread <= 0 }.map(\.id))
            if let current = store.conversation(store.current), current.isDisposable, current.project == nil { ids.insert(current.id) }
            state.blank = ids.filter { s.isBlank($0) }; state.hooks = s.hooks()
            let groups = store.conversations.filter { $0.group != nil }
            state.groupPeers = Dictionary(groups.compactMap { c in s.groupPeer(c).map { (c.id, EnginePeer($0)) } }, uniquingKeysWith: { _, l in l })
            state.busy = Set(store.conversations.map(\.id).filter { s.isBusy($0) })
            state.groupAvatars = Dictionary(groups.compactMap { c in c.group.map { (c.id, s.group(c)?.avatar ?? LocalAgentAvatar.default(for: $0, group: true)) } }, uniquingKeysWith: { _, l in l })
        }
        prepareAvatarStickers()
        let missing = Set(store.conversations.compactMap(\.peer)).subtracting(snapshot.peers.keys)
        guard !missing.isEmpty else { return }
        peers.set((engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId($0)) })) |> map { peers in
            Dictionary(uniqueKeysWithValues: missing.compactMap { id in (peers[PeerId(id)] ?? nil).map { (id, $0) } })
        } |> deliverOnMainQueue).start(next: { [weak self] p in self?.update { $0.peers.merge(p, uniquingKeysWith: { _, n in n }) } }))
    }

    private func loadTasks() {
        let account = engine.account.peerId.toInt64()
        tasks.set((service.perform(account: account) { $0.tasks() } |> deliverOnMainQueue).start(next: { [weak self] t in self?.update { $0.tasks = Array(t.filter { $0.belongs(toAccount: account) }.prefix(50)) } }))
        agents.set((service.perform { $0.agents() } |> map { [s] in ($0, s.agentPeers($0)) } |> deliverOnMainQueue).start(next: { [weak self] a, p in
            guard let self else { return }
            self.update { $0.agents = a; $0.agentPeers = p.mapValues { EnginePeer($0) } }; self.prepareAvatarStickers()
        }))
        s.uiAction("loadGroups", .null, .null, nil, LoomCall(origin: nil, send: { _, _ in }), { _, _ in })
        automations.set((service.perform(account: account) { $0.automations() } |> deliverOnMainQueue).start(next: { [weak self] a in self?.update { $0.automations = a.filter { $0.belongs(toAccount: account) } } }))
    }

    private func resolveHookTitles() {
        let missing = Set(s.hooks().flatMap { $0.chats ?? [] }).subtracting(snapshot.hookTitles.keys)
        guard !missing.isEmpty else { return }
        hookTitles.set((engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId($0)) })) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            var resolved: [Int64: String] = [:]
            for (pid, peer) in peers { if let peer { resolved[pid.toInt64()] = LoomTelegramReadHooks.current.peerDisplayTitle(peer._asPeer()) } }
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
            for e in missing { self.avatarFiles[e] = aiSidebarFindSticker(e, in: st)?.file._parse() }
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

    private func record(_ state: LoomAISidebarSnapshot) -> Value {
        s.updatePeers((Array(state.peers.values) + state.agentPeers.values + state.groupPeers.values).map { $0._asPeer() })
        var rendered: [String: LocalAgentAvatar] = [:]
        let peerImg: (EnginePeer?) -> String? = { [avatarName] in $0.map { avatarName($0.id) } }
        func avatar(_ key: String, _ peer: EnginePeer?, _ value: LocalAgentAvatar?) -> String? {
            guard peer != nil, let value, state.animatedAvatars.contains(value.emoji) else { return nil }
            rendered[key] = value; return key
        }
        let convs = state.conversations.map { c in
            let gp = state.groupPeers[c.id]
            return Conversation(id: c.id, title: c.title, updated: c.updated, main: c.isMain, disposable: c.isDisposable, temporary: c.isTemporary, pinned: c.pinned, unread: c.unread, blank: state.blank.contains(c.id), busy: state.busy.contains(c.id), project: c.project, listed: c.chatList, agent: c.agent, group: c.group, peerImage: peerImg(c.peer.flatMap { state.peers[$0] }), agentImage: peerImg(c.agent.flatMap { state.agentPeers[$0] }), groupImage: peerImg(gp), groupAvatar: avatar("group:\(c.id)", gp, state.groupAvatars[c.id]), preview: c.preview)
        }
        let ags = state.agents.map { Agent(id: $0.id, name: $0.name, listed: s.store.conversation(agent: $0.id)?.chatList, image: peerImg(state.agentPeers[$0.id]), avatar: avatar("agent:\($0.id)", state.agentPeers[$0.id], $0.avatar)) }
        avatars = rendered
        var animMap: [String: (LocalAgentAvatar, TelegramMediaFile)] = [:]
        for (k, av) in rendered { if let f = avatarFiles[av.emoji] { animMap[k] = (av, f) } }
        s.setAnimatedAvatars(animMap) { [weak self] key in
            guard let self, self.animating.remove(key) != nil else { return }
            self.animations.set(self.animating)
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
        let id = item.asInt, agent = snapshot.agents.first { $0.id == id }
        let reload: () -> Void = { [weak self] in self?.loadTasks() }
        let callback: (String, Int) -> Void = { [weak self] kind, tid in
            guard let self else { return }
            switch kind {
            case "reload": self.loadTasks()
            case "retryTask": self.run("retryTask:\(tid)", call: call, refresh: reload) { $0.retryTask(id: tid) }
            case "refreshHooks": self.refreshHooks(call)
            case "removeHook": if let h = self.snapshot.hooks.first(where: { $0.id == tid }) { self.removeHook(.hook(h), id: tid, call: call) }
            default: break
            }
        }
        switch op {
        case "agentRemovalInfo":
            guard let agent else { return }
            let removal: ([LocalAgentRoutine], [LocalAgentGroup]) -> Value = { .record(["name": .string(agent.name), "routineKinds": .list($0.map { r in if case .hook = r { return .string("hook") }; return .string("automation") }), "groups": .list($1.map { .record(["name": .string($0.name), "members": .list($0.members.map(Value.int))]) })]) }
            perform(op, service.perform(account: engine.account.peerId.toInt64()) { $0.agentProfile(id: agent.id) }, next: { call.send("removalInfo", [item, removal($0.routines, $0.groups)]) }, error: { _ in call.send("removalInfo", [item, removal([], [])]) })
        case "deleteAgent":
            guard let agent else { return }
            perform(op, service.perform { $0.removeAgent(id: agent.id) }, next: { [weak self] in self?.s.uiAction("agentRemoved", .int(agent.id), .list($0.groups.map(Value.int)), nil, call, callback); reload() }, error: { call.send("sidebarError", [LoomAppDataAIAssistant.errorValue($0)]) })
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
        case "pauseHook": if let id, snapshot.hooks.contains(where: { $0.id == id }) { run("\(op):\(id)", call: call, refresh: { [weak self] in self?.refreshHooks(call) }) { $0.pauseHook(id: id, paused: value.isTruthy) } }
        case "removeHook": if let id, let hook = snapshot.hooks.first(where: { $0.id == id }) { removeHook(.hook(hook), id: id, call: call) }
        case "openAgent", "agentChatList", "agentProfile", "editAgent":
            s.uiAction(op, item, value, agent, call, callback)
        case "profile":
            let cid = id.flatMap(Int32.init(exactly:))
            let a = value.isTruthy ? cid.flatMap { s.store.conversation($0)?.agent }.flatMap { aid in snapshot.agents.first { $0.id == aid } } : nil
            s.uiAction(op, item, value, a, call, callback)
        case "showTask":
            if let id, let task = snapshot.tasks.first(where: { $0.id == id }) { s.uiAction(op, item, value, task, call, callback) }
        case "showAutomation":
            if let id, let auto = snapshot.automations.first(where: { $0.id == id }) { s.uiAction(op, item, value, auto, call, callback) }
        case "showHook":
            if let id, let hook = snapshot.hooks.first(where: { $0.id == id }) { s.uiAction(op, item, value, (hook, snapshot.hookTitles), call, callback) }
        default:
            s.uiAction(op, item, value, nil, call, callback)
        }
    }

    private func refreshHooks(_ call: LoomCall) { s.uiAction("refreshHooks", .null, .null, nil, call, { _, _ in }) }
    private func removeHook(_ routine: LocalAgentRoutine, id: Int, call: LoomCall) { run("removeHook:\(id)", call: call, refresh: { [weak self] in self?.refreshHooks(call) }) { $0.removeHook(id: id) } }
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

extension LoomAppDataAccountBackend {
    private func aiSidebarState(_ call: LoomCall) -> LoomAISidebarState? {
        guard let s = hooks.aiUI?.sidebar(call) else { return nil }
        let emojis = hooks.aiUI?.animatedEmojies ?? { _ in .single([:]) }, avatar = hooks.avatarName
        return (hooks.screenHostObject("ai.sidebar.state", call) { LoomAISidebarState(engine: engine, sidebar: s, avatarName: avatar, animatedEmojies: emojis) } as? LoomAISidebarState)
    }

    func aiSidebarObserve(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        switch requestRead.fields {
        case .assistantSidebarState: return aiSidebarState(call)?.observeState(emit)
        case .assistantSidebarAnimating: return aiSidebarState(call)?.observeAnimating(emit)
        case .assistantTabPresentation(let inputEnabled): return hooks.aiUI?.sidebar(call)?.observeTab(true, inputEnabled, call, emit) ?? {}
        case .assistantTabOnStage(let inputEnabled): return hooks.aiUI?.sidebar(call)?.observeTab(false, inputEnabled, call, emit) ?? {}
        default: return nil
        }
    }

    func aiSidebarPerform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch requestAction.fields {
        case .assistantSidebarPlayAvatar(let inputAvatar): aiSidebarState(call)?.playAvatar(inputAvatar)
        case .assistantSidebarSaveLayout(let inputCollapsed, let inputOrder):
            UserDefaults.settings.set(Array(Set((inputCollapsed).compactMap(\.asString))).sorted(), forKey: "ai_assistant_sidebar_collapsed")
            UserDefaults.settings.set((inputOrder).compactMap(\.asString), forKey: "ai_assistant_sidebar_order")
        case .assistantSidebarDragSection(let inputSection, let inputDy, let inputEnded, let inputVisible):
            hooks.aiUI?.sidebar(call)?.dragSection(inputSection, CGFloat(inputDy), inputEnded, (inputVisible).compactMap(\.asString), call)
        case .assistantSidebarRequest(let inputOperation, let inputItem, let inputValue):
            aiSidebarState(call)?.request(inputOperation, item: inputItem, value: inputValue, call: call)
        case .assistantTabSetTabShown(let inputShown): hooks.aiUI?.sidebar(call)?.setTab(true, inputShown)
        case .assistantTabSetFloatingShown(let inputShown): hooks.aiUI?.sidebar(call)?.setTab(false, inputShown)
        default: return false
        }
        return true
    }
}

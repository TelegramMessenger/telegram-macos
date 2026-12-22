import Foundation
import LocalAgent
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

private func aiProfileAvatarName(_ a: LocalAgentAvatar, row: Bool = false) -> String { "agentAvatar:\(a.emoji):\(a.palette):\(a.shape):\(row ? 2 : 1)" }
private func aiRoutineKey(_ r: LocalAgentRoutine) -> String { switch r { case let .automation(a): return "a\(a.id)"; case let .hook(h): return "h\(h.id)" } }
private func aiRoutinePaused(_ r: LocalAgentRoutine, _ paused: Bool) -> LocalAgentRoutine {
    switch r {
    case let .automation(a): return .automation(LocalAgentAutomation(id: a.id, kind: a.kind, title: a.title, instructions: a.instructions, everyMinutes: a.everyMinutes, paused: paused, nextRun: a.nextRun, lastResult: a.lastResult, chatKey: a.chatKey, agent: a.agent))
    case let .hook(h): return .hook(LocalAgentHook(id: h.id, event: h.event, title: h.title, instructions: h.instructions, chats: h.chats, paused: paused, runs: h.runs, agent: h.agent, lastRun: h.lastRun))
    }
}
private func aiPauseRoutine(_ r: LocalAgentRoutine, _ paused: Bool, _ c: LocalAgentClient) -> Result<Void, LocalAgentError> {
    switch r { case let .automation(a): return c.pauseAutomation(id: a.id, paused: paused); case let .hook(h): return c.pauseHook(id: h.id, paused: paused) }
}
private func aiRemoveRoutine(_ r: LocalAgentRoutine, _ c: LocalAgentClient) -> Result<Void, LocalAgentError> {
    switch r { case let .automation(a): return c.removeAutomation(id: a.id); case let .hook(h): return c.removeHook(id: h.id) }
}
private func aiNormalizedEmoji(_ emoji: String) -> String { String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E })) }
private func aiFindSticker(_ emoji: String, in stickers: [String: StickerPackItem]) -> StickerPackItem? {
    if let item = stickers[emoji] { return item }
    let key = aiNormalizedEmoji(emoji)
    return stickers[key] ?? stickers.first(where: { aiNormalizedEmoji($0.key) == key })?.value
}

private final class LoomAIChatProfileState {
    var agents: [LocalAgentCustomAgent] = []
    func observe(id: Int32, p: LoomAppDataAccountHooks.AIProfile, update: @escaping (Value) -> Void) -> () -> Void {
        let send = { [weak self] in
            guard let self else { return }
            guard let c = p.store.conversation(id) else { p.close(); return }
            let ids = c.peer.map { p.chatAgents($0) } ?? []
            let hooks = c.peer.map { chat in Dictionary(ids.map { ($0, p.chatAgentHooks($0, chat).map(\.title)) }, uniquingKeysWith: { f, _ in f }) } ?? [:]
            let rows: [Value] = ids.map { aid in
                let a = self.agents.first { $0.id == aid }
                return .record(["id": .int(aid), "name": .string(a?.name ?? p.agentName(aid) ?? ""), "hooks": .list((hooks[aid] ?? []).map(Value.string)), "avatar": .string(a.map { aiProfileAvatarName($0.avatar, row: true) } ?? "")])
            }
            update(.record(["ready": .bool(true), "title": .string(c.title), "mainTitle": .string(AIAssistantConversations.mainTitle), "main": .bool(c.isMain), "project": .string(c.project ?? ""), "projects": .list(p.store.projects.map(Value.string)), "pinned": .bool(c.pinned), "chatList": .bool(c.chatList == true), "peer": .bool(c.peer != nil), "agents": .list(rows), "custom": .list(self.agents.map { .record(["id": .int($0.id), "name": .string($0.name)]) })]))
        }
        send()
        let changes = (p.changes |> deliverOnMainQueue).start(next: { send() })
        var agentsDisp: Disposable?
        if p.store.conversation(id)?.peer != nil {
            agentsDisp = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { [weak self] in self?.agents = $0; send() })
        }
        return { changes.dispose(); agentsDisp?.dispose() }
    }
}

private final class LoomAIGroupProfileState {
    private let service = AIAssistantService.shared, disposables = DisposableSet(), groupId: Int
    private let p: LoomAppDataAccountHooks.AIProfile
    private var group: LocalAgentGroup, agents: [LocalAgentCustomAgent] = [], saving = false, reloadOnAppear = false
    private var publish: (() -> Void)?, reportError: ((LocalAgentError) -> Void)?

    init(group: LocalAgentGroup, profile: LoomAppDataAccountHooks.AIProfile) { self.group = group; self.groupId = group.id; self.p = profile }
    deinit { disposables.dispose() }
    private func send() { publish?() }

    private func load() {
        let gid = groupId
        disposables.add((service.perform { c in c.groups().flatMap { g in c.agents().map { (g, $0) } } } |> deliverOnMainQueue).start(next: { [weak self] groups, value in
            guard let self else { return }
            guard let updated = groups.first(where: { $0.id == gid }) else { self.p.close(); return }
            self.group = updated; self.agents = value; self.send()
        }, error: { [weak self] in self?.reportError?($0) }))
    }

    private func save(name: String? = nil, members: [Int]? = nil, discuss: Bool? = nil, summary: Bool? = nil, call: LoomCall) {
        saving = true; send(); let gid = groupId
        disposables.add((service.perform { $0.saveGroup(id: gid, name: name, members: members, discuss: discuss, summary: summary) } |> deliverOnMainQueue).start(next: { [weak self] saved in
            guard let self else { return }
            self.group = saved; self.saving = false; self.send()
            self.p.agentAction("groupSaved", nil, saved, [], nil, call)
            if let c = self.p.store.conversation(group: gid), c.title != saved.name { self.p.chatAction("rename", c.id, .string(saved.name), call) }
        }, error: { [weak self] error in
            guard let self else { return }
            self.saving = false; self.send(); self.reportError?(error); self.load()
        }))
    }

    func observe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        reportError = { call.send("groupError", [LoomAppDataAIAssistant.errorValue($0)]) }
        publish = { [weak self] in
            guard let self else { return }
            let byId = Dictionary(self.agents.map { ($0.id, $0) }, uniquingKeysWith: { _, l in l })
            let members: [Value] = self.group.members.map { id in
                let a = byId[id]
                return .record(["id": .int(id), "name": .string(a?.name ?? ""), "role": .string(a?.role ?? ""), "avatar": .string(a.map { aiProfileAvatarName($0.avatar, row: true) } ?? ""), "known": .bool(a != nil)])
            }
            let conv = self.p.store.conversation(group: self.groupId)
            update(.record(["ready": .bool(true), "name": .string(self.group.name), "avatar": .string(aiProfileAvatarName(self.group.avatar)), "members": .list(members), "ids": .list(self.group.members.map(Value.int)), "custom": .list(self.agents.map { .record(["id": .int($0.id), "name": .string($0.name)]) }), "maximum": .int(LocalAgentGroup.maximumMembers), "discuss": .bool(self.group.discuss), "summary": .bool(self.group.summary), "saving": .bool(self.saving), "chat": .bool(conv != nil), "chatList": .bool(conv?.chatList == true)]))
        }
        send()
        let changes = (p.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.send() })
        load()
        return { [weak self] in changes.dispose(); self?.publish = nil; self?.reportError = nil }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch requestAction.fields {
        case .aiProfileReloadGroup: if reloadOnAppear { reloadOnAppear = false; load() }
        case .aiProfileRenameGroup: p.askName("group", group.name, call) { [weak self] in self?.save(name: $0, call: call) }
        case .aiProfileOpenGroupChat: if let c = p.store.conversation(group: groupId) { p.close(); p.chatAction("open", c.id, .null, call) }
        case .aiProfileDeleteGroup:
            if let c = p.store.conversation(group: groupId), p.deleteGroup(c.id, { [p] in if $0 { p.close() } }) { return true }
            let gid = groupId
            disposables.add((service.perform { $0.removeGroup(id: gid) } |> deliverOnMainQueue).start(error: { [p] error in
                if case let .agent(m) = error, m == p.missingGroupError(gid) { p.close() } else { call.send("groupError", [LoomAppDataAIAssistant.errorValue(error)]) }
            }, completed: { [p] in p.agentAction("loadGroups", nil, nil, [], nil, call); p.close() }))
        case .aiProfileSetMembers(_, let inputMembers):
            let m = (inputMembers).compactMap(\.asInt); guard !m.isEmpty else { return true }
            group = LocalAgentGroup(id: group.id, name: group.name, members: m, discuss: group.discuss, summary: group.summary, avatar: group.avatar, created: group.created)
            save(members: m, call: call)
        case .aiProfileSetDiscuss(_, let inputOn): save(discuss: inputOn, call: call)
        case .aiProfileSetSummary(_, let inputOn): save(summary: inputOn, call: call)
        case .aiProfileSetGroupChatList(_, let inputOn):
            if let c = p.store.conversation(group: groupId) ?? p.store.groupConversation(group: groupId, created: group.created, title: group.name) { p.chatAction("chatList", c.id, Value.bool(inputOn), call) }
        case .aiProfileOpenMember(_, let id):
            guard let agent = agents.first(where: { $0.id == id }) else { return true }
            if p.openNav("ai.agent.profile", [:], ["agent": agent], nil) { reloadOnAppear = true } else { p.agentAction("openAgentProfile", agent, nil, [], nil, call) }
        default: return false
        }
        return true
    }
}

private final class LoomAIAgentProfileState {
    private let engine: TelegramEngine, p: LoomAppDataAccountHooks.AIProfile, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>
    private let agentId: Int, accessKey: String, service = AIAssistantService.shared
    private let actionsDisposable = DisposableSet(), loadDisposable = MetaDisposable()
    private var reloadItem: DispatchWorkItem?, reportedError = false, loadError: LocalAgentError?
    private var agent: LocalAgentCustomAgent, routines: [LocalAgentRoutine] = [], groups: [LocalAgentGroup] = []
    private var loaded = false, titles: [Int64: String] = [:], chatList = false, access = AIAgentAccess(), animation: Int64?
    private var publish: ((Value) -> Void)?

    init(engine: TelegramEngine, agent: LocalAgentCustomAgent, profile: LoomAppDataAccountHooks.AIProfile, animatedEmojies: @escaping (Set<String>) -> Signal<[String: StickerPackItem], NoError>) {
        self.engine = engine; self.agent = agent; self.agentId = agent.id; self.p = profile; self.animatedEmojies = animatedEmojies
        self.accessKey = AIAgentAccess.key(agent: agent.id)
        self.chatList = profile.store.conversation(agent: agent.id)?.chatList == true
        self.access = AIAgentAccessStore.shared.access(for: accessKey)
        actionsDisposable.add(loadDisposable)
    }
    deinit { dispose() }

    private func dispose() { reloadItem?.cancel(); reloadItem = nil; actionsDisposable.dispose(); publish = nil }

    private func send() {
        let routineValues: [Value] = routines.map { r in
            var f: [String: Value] = ["key": .string(aiRoutineKey(r)), "title": .string(r.title), "paused": .bool(r.paused)]
            switch r {
            case let .automation(a):
                f["kind"] = .string(a.kind.rawValue)
                if a.kind == .schedule { f["everyMinutes"] = .int(a.everyMinutes); f["nextRun"] = a.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null }
            case let .hook(h):
                f["kind"] = .string("hook"); f["event"] = .string(h.event)
                let c = h.chats ?? []; f["chatCount"] = .int(c.count); f["chatNames"] = .list(c.compactMap { titles[$0].map(Value.string) })
            }
            return .record(f)
        }
        publish?(.record([
            "ready": .bool(true), "agent": LoomAppDataAIAssistant.agentValue(agent), "animationFile": animation.map { .string(String($0)) } ?? .null,
            "accessLevel": .string(access.level.rawValue), "folderCount": .int(access.folders.count), "chatList": .bool(chatList),
            "loaded": .bool(loaded), "routines": .list(routineValues),
            "groups": .list(groups.map { .record(["id": .int($0.id), "name": .string($0.name), "avatar": LoomAppDataAIAssistant.avatarValue($0.avatar), "members": .list($0.members.map(Value.int))]) }),
            "loadError": loadError.map(LoomAppDataAIAssistant.errorValue) ?? .string(""),
        ]))
    }

    private func resolveTitles(_ list: [LocalAgentRoutine]) {
        var ids = Set<Int64>(); for case let .hook(h) in list { ids.formUnion(h.chats ?? []) }
        let missing = ids.subtracting(titles.keys); guard !missing.isEmpty else { return }
        actionsDisposable.add((engine.data.get(EngineDataMap(missing.map { TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId($0)) })) |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            for (pid, peer) in peers { if let peer { self.titles[pid.toInt64()] = LoomTelegramReadHooks.current.peerDisplayTitle(peer._asPeer()) } }
            self.send()
        }))
    }

    private func load() {
        let id = agentId, acc = engine.account.peerId.toInt64()
        loadDisposable.set((service.perform(account: acc) { $0.agentProfile(id: id) } |> deliverOnMainQueue).start(next: { [weak self] prof in
            guard let self else { return }
            if self.agent.avatar != prof.agent.avatar { self.animation = nil }
            self.agent = prof.agent; self.routines = prof.routines; self.groups = prof.groups; self.loaded = true
            self.send(); self.resolveTitles(prof.routines)
        }, error: { [weak self] error in
            guard let self, !self.reportedError, !self.loaded else { return }
            self.reportedError = true; self.loadError = error; self.send()
        }))
    }

    private func scheduleReload() {
        guard reloadItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.reloadItem = nil; self?.load() }
        reloadItem = item; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func applyAgent(_ saved: LocalAgentCustomAgent, call: LoomCall) {
        p.agentAction("agentChanged", saved, nil, [], nil, call)
        if agent.avatar != saved.avatar { animation = nil }
        agent = saved; send()
    }

    private func removeRoutine(_ routine: LocalAgentRoutine, onError: @escaping (LocalAgentError) -> Void) {
        let key = aiRoutineKey(routine)
        routines.removeAll { aiRoutineKey($0) == key }; send()
        actionsDisposable.add((service.perform { aiRemoveRoutine(routine, $0) } |> deliverOnMainQueue).start(error: { [weak self] in onError($0); self?.load() }, completed: { [weak self] in self?.load() }))
    }

    func observe(update: @escaping (Value) -> Void) -> () -> Void {
        publish = update; send()
        let emoji = agent.avatar.emoji
        actionsDisposable.add((animatedEmojies([emoji]) |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let self, let item = aiFindSticker(self.agent.avatar.emoji, in: stickers) else { return }
            let file = item.file._parse()
            if self.p.setAnimation(file, { [weak self] in self?.animation = nil; self?.send() }) { self.animation = file.fileId.id; self.send() }
        }))
        load()
        actionsDisposable.add((p.taskChanges |> deliverOnMainQueue).start(next: { [weak self] in self?.scheduleReload() }))
        actionsDisposable.add((p.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self else { return }
            self.chatList = self.p.store.conversation(agent: self.agentId)?.chatList == true; self.send(); self.scheduleReload()
        }))
        actionsDisposable.add((Signal<Void, NoError>.complete() |> suspendAwareDelay(10, queue: .mainQueue()) |> then(.single(())) |> restart).start(next: { [weak self] in self?.load() }))
        return { [weak self] in self?.dispose() }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        switch requestAction.fields {
        case .aiAgentProfileMessage: p.close(); p.agentAction("openAgent", agent, nil, [], nil, call)
        case .aiAgentProfileEdit:
            _ = p.openNav("ai.agent.edit", ["agentId": .int(agent.id), "name": .string(agent.name), "instructions": .string(agent.instructions), "initial": LoomAppDataAIAssistant.avatarValue(agent.avatar), "choices": .list(LocalAgentAvatar.animals.map(Value.string))], [:]) { [weak self] in
                if let agent = LoomAppDataAIAssistant.agentFrom($0) { self?.applyAgent(agent, call: call) }
            }
        case .aiAgentProfileOpenRoutine(let inputKey):
            guard let current = routines.first(where: { aiRoutineKey($0) == inputKey }) else { return true }
            _ = p.openNav("ai.routine", [:], ["routine": current, "titles": titles]) { [weak self] value in
                guard let self else { return }
                if let saved = LoomAppDataAIAssistant.routineFrom(value) {
                    let key = aiRoutineKey(saved)
                    self.routines = self.routines.map { aiRoutineKey($0) == key ? saved : $0 }; self.send(); self.p.agentAction("routinesChanged", nil, nil, [], nil, call); self.load()
                } else if value.asString == "delete" {
                    self.removeRoutine(current) { [weak self] in self?.p.showError($0) }
                }
            }
        case .aiAgentProfileToggleRoutine(let inputEvent, let inputKey):
            let ev = inputEvent, key = inputKey
            guard let current = routines.first(where: { aiRoutineKey($0) == key }) else { return true }
            let paused = !current.paused
            routines = routines.map { aiRoutineKey($0) == key ? aiRoutinePaused($0, paused) : $0 }; send()
            actionsDisposable.add((service.perform { aiPauseRoutine(current, paused, $0) } |> deliverOnMainQueue).start(error: { [weak self] in call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]); self?.load() }, completed: { [weak self] in self?.p.agentAction("routinesChanged", nil, nil, [], nil, call); self?.load() }))
        case .aiAgentProfileRemoveRoutine(let inputEvent, let inputKey):
            guard let routine = routines.first(where: { aiRoutineKey($0) == inputKey }) else { return true }
            let ev = inputEvent; removeRoutine(routine) { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }
        case .aiAgentProfileAddRoutine(let inputDraft): p.close(); p.agentAction("openAgent", agent, nil, [], inputDraft, call)
        case .aiAgentProfileEditInstructions:
            _ = p.openNav("ai.agent.instructions", ["agentId": .int(agent.id), "name": .string(agent.name), "instructions": .string(agent.instructions)], [:]) { [weak self] v in
                if let s = LoomAppDataAIAssistant.agentFrom(v) { self?.applyAgent(s, call: call) }
            }
        case .aiAgentProfileSetSpeed(let inputEvent, let inputSpeed):
            let ev = inputEvent, speed = inputSpeed, c = agent, id = agentId
            guard !speed.isEmpty, c.speed != speed else { return true }
            actionsDisposable.add((service.perform { $0.saveAgent(id: id, name: c.name, instructions: c.instructions, avatar: nil, speed: speed) } |> deliverOnMainQueue).start(next: { [weak self] in self?.applyAgent($0, call: call) }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }))
        case .aiAgentProfileOpenAccess:
            p.openAccess(accessKey, agent.name) { [weak self] in guard let self else { return }; self.access = AIAgentAccessStore.shared.access(for: self.accessKey); self.send() }
        case .aiAgentProfileToggleChatList:
            p.agentAction("toggleChatList", agent, nil, [], nil, call)
            chatList = p.store.conversation(agent: agentId)?.chatList == true; send()
        case .aiAgentProfileOpenGroup(let id):
            if let g = groups.first(where: { $0.id == id }) { _ = p.openNav("ai.group.profile", ["id": .int(g.id)], ["group": g], nil) }
        case .aiAgentProfileDelete(let inputEvent):
            let ev = inputEvent, id = agentId
            actionsDisposable.add((service.perform { $0.removeAgent(id: id) } |> deliverOnMainQueue).start(next: { [weak self] removed in
                guard let self else { return }
                self.p.agentAction("agentRemoved", self.agent, nil, removed.groups, nil, call); self.p.agentAction("routinesChanged", nil, nil, [], nil, call); self.p.close()
            }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }))
        default: return false
        }
        return true
    }
}

extension LoomAppDataAccountBackend {
    func aiProfileObserve(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        guard let p = hooks.aiUI?.profile(call) else { return nil }
        switch requestRead.fields {
        case .aiProfileChat(let raw):
            let st = (hooks.screenHostObject("ai.profile.chat", call) { LoomAIChatProfileState() } as? LoomAIChatProfileState) ?? LoomAIChatProfileState()
            return st.observe(id: Int32(raw), p: p, update: emit)
        case .aiProfileGroup:
            guard let group = p.group else { return nil }
            let st = (hooks.screenHostObject("ai.profile.group", call) { LoomAIGroupProfileState(group: group, profile: p) } as? LoomAIGroupProfileState) ?? LoomAIGroupProfileState(group: group, profile: p)
            return st.observe(call, update: emit)
        case .aiAgentProfileState:
            guard let agent = p.agent else { return nil }
            let emojis = hooks.aiUI?.animatedEmojies ?? { _ in .single([:]) }
            let st = (hooks.screenHostObject("ai.profile.agent", call) { LoomAIAgentProfileState(engine: engine, agent: agent, profile: p, animatedEmojies: emojis) } as? LoomAIAgentProfileState) ?? LoomAIAgentProfileState(engine: engine, agent: agent, profile: p, animatedEmojies: emojis)
            return st.observe(update: emit)
        default: return nil
        }
    }

    func aiProfilePerform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        guard let p = hooks.aiUI?.profile(call) else { return false }
        switch requestAction.fields {
        case .aiProfileRenameChat(let raw), .aiProfileOpenChat(let raw), .aiProfileDeleteChat(let raw), .aiProfileSetPinned(let raw, _), .aiProfileSetChatList(let raw, _), .aiProfileMove(let raw, _), .aiProfileNewProject(let raw), .aiProfileOpenAgent(let raw):
            guard let id = Int32(exactly: raw) else { return false }
            switch requestAction.fields {
            case .aiProfileRenameChat: if let c = p.store.conversation(id) { p.askName("chat", c.title, call) { p.chatAction("rename", c.id, .string($0), call) } }
            case .aiProfileOpenChat: if let c = p.store.conversation(id) { p.close(); p.chatAction("open", c.id, .null, call) }
            case .aiProfileDeleteChat: if let c = p.store.conversation(id) { p.close(); p.chatAction("delete", c.id, .null, call) }
            case .aiProfileSetPinned(_, let value): if let c = p.store.conversation(id) { p.chatAction("pin", c.id, .bool(value), call) }
            case .aiProfileSetChatList(_, let value): if let c = p.store.conversation(id) { p.chatAction("chatList", c.id, .bool(value), call) }
            case .aiProfileMove(_, let value): if let c = p.store.conversation(id) { p.chatAction("move", c.id, .string(value), call) }
            case .aiProfileNewProject: if let c = p.store.conversation(id) { p.askName("project", "", call) { p.chatAction("newProject", c.id, .string($0), call) } }
            case .aiProfileOpenAgent:
                let st = hooks.hostObject("ai.profile.chat", call) as? LoomAIChatProfileState
                if let agent = st?.agents.first(where: { $0.id == raw }) { _ = p.openNav("ai.agent.profile", [:], ["agent": agent], nil) }
                else { p.chatAction("openAgentProfileById", id, .null, call) }
            default: break
            }
            return true
        case .aiProfileReloadGroup, .aiProfileRenameGroup, .aiProfileOpenGroupChat, .aiProfileDeleteGroup, .aiProfileSetMembers, .aiProfileSetDiscuss, .aiProfileSetSummary, .aiProfileSetGroupChatList, .aiProfileOpenMember:
            return (hooks.hostObject("ai.profile.group", call) as? LoomAIGroupProfileState)?.perform(requestAction, call) ?? false
        case .aiAgentProfileMessage, .aiAgentProfileEdit, .aiAgentProfileOpenRoutine, .aiAgentProfileToggleRoutine, .aiAgentProfileRemoveRoutine, .aiAgentProfileAddRoutine, .aiAgentProfileEditInstructions, .aiAgentProfileSetSpeed, .aiAgentProfileOpenAccess, .aiAgentProfileToggleChatList, .aiAgentProfileOpenGroup, .aiAgentProfileDelete:
            return (hooks.hostObject("ai.profile.agent", call) as? LoomAIAgentProfileState)?.perform(requestAction, call) ?? false
        default: return false
        }
    }

    func aiProfileWrite(_ requestWrite: LoomWriteRequest, _ call: LoomCall) -> Bool {
        let raw: Int, agent: Int
        switch requestWrite.fields {
        case .aiProfileAddAgent(let id, let key), .aiProfileRemoveAgent(let id, let key): (raw, agent) = (id, key)
        default: return false
        }
        guard let p = hooks.aiUI?.profile(call), let conversation = Int32(exactly: raw) else { return false }
        guard let current = p.store.conversation(conversation), let chat = current.peer else { call.reply(); return true }
        call.waiveTimeout()
        if requestWrite.operation == .aiProfileAddAgent { p.addAgent(agent, chat, current.id) { if let e = $0 { call.fail(.string(e)) } else { call.reply() } } }
        else { p.removeAgent(agent, chat) { if let e = $0 { call.fail(.string(e)) } else { call.reply() } } }
        return true
    }
}

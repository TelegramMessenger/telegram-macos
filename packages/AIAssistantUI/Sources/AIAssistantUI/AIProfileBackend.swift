import Foundation
import InputDataUI
import LocalAgent
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramCoreBackend
import TelegramUtils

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
func aiChatTitles(_ ids: Set<Int64>, engine: TelegramEngine) -> Signal<[Int64: String], NoError> {
    engine.data.get(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0)) }))
        |> map { peers in Dictionary(uniqueKeysWithValues: peers.compactMap { id, peer in peer.map { (id.toInt64(), $0._asPeer().displayTitle) } }) } |> deliverOnMainQueue
}

func aiFindSticker(_ emoji: String, in stickers: [String: StickerPackItem]) -> StickerPackItem? {
    if let item = stickers[emoji] { return item }
    let key = aiNormalizedEmoji(emoji)
    return stickers[key] ?? stickers.first(where: { aiNormalizedEmoji($0.key) == key })?.value
}

private func aiAskName(_ box: AIProfileBox, kind: String, text: String, call: LoomCall, done: @escaping (String) -> Void) {
    let title = kind == "chat" ? L.aiConversation.profileControllerRenameChat : kind == "project" ? L.aiConversation.profileControllerNewProjectTitle : L.aiConversation.profileControllerRenameGroup
    showAssistantNameModal(context: box.context, title: title, text: text, window: aiProfileWindow(box.context, call), onResult: done)
}

final class AIGroupProfileState {
    private weak var box: AIProfileBox?
    private let service = AIAssistantService.shared, disposables = DisposableSet(), groupId: Int
    private var group: LocalAgentGroup, agents: [LocalAgentCustomAgent] = [], saving = false, reloadOnAppear = false
    private var publish: (() -> Void)?, reportError: ((LocalAgentError) -> Void)?

    init(box: AIProfileBox, group: LocalAgentGroup) { self.box = box; self.group = group; self.groupId = group.id }
    deinit { disposables.dispose() }
    private func send() { publish?() }

    private func load() {
        let gid = groupId
        disposables.add((service.perform { c in c.groups().flatMap { g in c.agents().map { (g, $0) } } } |> deliverOnMainQueue).start(next: { [weak self] groups, value in
            guard let self, let box = self.box else { return }
            guard let updated = groups.first(where: { $0.id == gid }) else { box.navigation.close(); return }
            self.group = updated; self.agents = value; self.send()
        }, error: { [weak self] in self?.reportError?($0) }))
    }

    private func save(name: String? = nil, members: [Int]? = nil, discuss: Bool? = nil, summary: Bool? = nil) {
        saving = true; send(); let gid = groupId
        disposables.add((service.perform { $0.saveGroup(id: gid, name: name, members: members, discuss: discuss, summary: summary) } |> deliverOnMainQueue).start(next: { [weak self] saved in
            guard let self, let box = self.box else { return }
            self.group = saved; self.saving = false; self.send()
            box.chats.groupSaved(saved)
            if let c = box.chats.store.conversation(group: gid), c.title != saved.name { box.chats.rename(c.id, title: saved.name) }
        }, error: { [weak self] error in
            guard let self else { return }
            self.saving = false; self.send(); self.reportError?(error); self.load()
        }))
    }

    func observe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard let box else { return {} }
        reportError = { call.send("groupError", [LoomAppDataAIAssistant.errorValue($0)]) }
        publish = { [weak self] in
            guard let self, let box = self.box else { return }
            let byId = Dictionary(self.agents.map { ($0.id, $0) }, uniquingKeysWith: { _, l in l })
            let members: [Value] = self.group.members.map { id in
                let a = byId[id]
                return .record(["id": .int(id), "name": .string(a?.name ?? ""), "role": .string(a?.role ?? ""), "avatar": .string(a.map { aiProfileAvatarName($0.avatar, row: true) } ?? ""), "known": .bool(a != nil)])
            }
            let conv = box.chats.store.conversation(group: self.groupId)
            update(.record(["ready": .bool(true), "name": .string(self.group.name), "avatar": .string(aiProfileAvatarName(self.group.avatar)), "members": .list(members), "ids": .list(self.group.members.map(Value.int)), "custom": .list(self.agents.map { .record(["id": .int($0.id), "name": .string($0.name)]) }), "maximum": .int(LocalAgentGroup.maximumMembers), "discuss": .bool(self.group.discuss), "summary": .bool(self.group.summary), "saving": .bool(self.saving), "chat": .bool(conv != nil), "chatList": .bool(conv?.chatList == true)]))
        }
        send()
        let changes = (box.chats.changes |> deliverOnMainQueue).start(next: { [weak self] in self?.send() })
        load()
        return { [weak self] in changes.dispose(); self?.publish = nil; self?.reportError = nil }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        guard let box else { return false }
        let chats = box.chats, nav = box.navigation
        switch requestAction.fields {
        case .aiProfileReloadGroup: if reloadOnAppear { reloadOnAppear = false; load() }
        case .aiProfileRenameGroup: aiAskName(box, kind: "group", text: group.name, call: call) { [weak self] in self?.save(name: $0) }
        case .aiProfileOpenGroupChat: if let c = chats.store.conversation(group: groupId) { nav.close(); chats.open(c.id) }
        case .aiProfileDeleteGroup:
            if let c = chats.store.conversation(group: groupId) {
                chats.deleteGroup(c.id) { if $0 { nav.close() } }
                return true
            }
            let gid = groupId
            disposables.add((service.perform { $0.removeGroup(id: gid) } |> deliverOnMainQueue).start(error: { error in
                if case let .agent(m) = error, m == AIAssistantChats.missingGroupError(gid) { nav.close() } else { call.send("groupError", [LoomAppDataAIAssistant.errorValue(error)]) }
            }, completed: { chats.loadGroups(); nav.close() }))
        case .aiProfileSetMembers(_, let inputMembers):
            let m = inputMembers.compactMap(\.asInt); guard !m.isEmpty else { return true }
            group = LocalAgentGroup(id: group.id, name: group.name, members: m, discuss: group.discuss, summary: group.summary, avatar: group.avatar, created: group.created)
            save(members: m)
        case .aiProfileSetDiscuss(_, let inputOn): save(discuss: inputOn)
        case .aiProfileSetSummary(_, let inputOn): save(summary: inputOn)
        case .aiProfileSetGroupChatList(_, let inputOn):
            if let c = chats.store.conversation(group: groupId) ?? chats.store.groupConversation(group: groupId, created: group.created, title: group.name) { chats.setChatList(c.id, inputOn) }
        case .aiProfileOpenMember(_, let id):
            guard let agent = agents.first(where: { $0.id == id }) else { return true }
            nav.open("ai.agent.profile", context: box.context, native: ["agent": agent])
            reloadOnAppear = true
        default: return false
        }
        return true
    }
}

final class AIAgentProfileState {
    private weak var box: AIProfileBox?
    private let engine: TelegramEngine, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>
    private let agentId: Int, accessKey: String, service = AIAssistantService.shared
    private let actionsDisposable = DisposableSet(), loadDisposable = MetaDisposable()
    private var reloadItem: DispatchWorkItem?, reportedError = false, loadError: LocalAgentError?
    private var agent: LocalAgentCustomAgent, routines: [LocalAgentRoutine] = [], groups: [LocalAgentGroup] = []
    private var loaded = false, titles: [Int64: String] = [:], chatList = false, access = AIAgentAccess()
    private var animation: EmojiFrameRegistration?
    private var publish: ((Value) -> Void)?

    init(box: AIProfileBox, engine: TelegramEngine, agent: LocalAgentCustomAgent, animatedEmojies: @escaping (Set<String>) -> Signal<[String: StickerPackItem], NoError>) {
        self.box = box; self.engine = engine; self.agent = agent; self.agentId = agent.id; self.animatedEmojies = animatedEmojies
        self.accessKey = AIAgentAccess.key(agent: agent.id)
        self.chatList = box.chats.store.conversation(agent: agent.id)?.chatList == true
        self.access = AIAgentAccessStore.shared.access(for: accessKey)
        actionsDisposable.add(loadDisposable)
    }
    deinit { dispose() }

    private func dispose() { reloadItem?.cancel(); reloadItem = nil; actionsDisposable.dispose(); publish = nil }

    private func refreshAccess() {
        access = AIAgentAccessStore.shared.access(for: accessKey)
        send()
    }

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
            "ready": .bool(true), "agent": LoomAppDataAIAssistant.agentValue(agent), "animationFile": animation.map { .string($0.key) } ?? .null,
            "accessLevel": .string(access.level.rawValue), "folderCount": .int(access.folders.count), "chatList": .bool(chatList),
            "loaded": .bool(loaded), "routines": .list(routineValues),
            "groups": .list(groups.map { .record(["id": .int($0.id), "name": .string($0.name), "avatar": LoomAppDataAIAssistant.avatarValue($0.avatar), "members": .list($0.members.map(Value.int))]) }),
            "loadError": loadError.map(LoomAppDataAIAssistant.errorValue) ?? .string(""),
        ]))
    }

    private func resolveTitles(_ list: [LocalAgentRoutine]) {
        var ids = Set<Int64>(); for case let .hook(h) in list { ids.formUnion(h.chats ?? []) }
        let missing = ids.subtracting(titles.keys); guard !missing.isEmpty else { return }
        actionsDisposable.add(aiChatTitles(missing, engine: engine).start(next: { [weak self] found in self?.titles.merge(found) { $1 }; self?.send() }))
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

    private func applyAgent(_ saved: LocalAgentCustomAgent) {
        box?.agent = saved
        box?.chats.agentChanged(saved)
        if agent.avatar != saved.avatar { animation = nil }
        agent = saved; send()
    }

    private func removeRoutine(_ routine: LocalAgentRoutine, onError: @escaping (LocalAgentError) -> Void) {
        let key = aiRoutineKey(routine)
        routines.removeAll { aiRoutineKey($0) == key }; send()
        actionsDisposable.add((service.perform { aiRemoveRoutine(routine, $0) } |> deliverOnMainQueue).start(error: { [weak self] in onError($0); self?.load() }, completed: { [weak self] in self?.load() }))
    }

    func observe(update: @escaping (Value) -> Void) -> () -> Void {
        guard let box else { return {} }
        publish = update; send()
        let emoji = agent.avatar.emoji
        actionsDisposable.add((animatedEmojies([emoji]) |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let self, self.animation == nil, let item = aiFindSticker(self.agent.avatar.emoji, in: stickers) else { return }
            self.animation = EmojiFrames.register(file: item.file._parse(), engine: self.engine)
            self.send()
        }))
        load()
        actionsDisposable.add((box.chats.taskChanges |> deliverOnMainQueue).start(next: { [weak self] in self?.scheduleReload() }))
        actionsDisposable.add((box.chats.changes |> deliverOnMainQueue).start(next: { [weak self] in
            guard let self, let box = self.box else { return }
            self.chatList = box.chats.store.conversation(agent: self.agentId)?.chatList == true; self.send(); self.scheduleReload()
        }))
        actionsDisposable.add((Signal<Void, NoError>.complete() |> suspendAwareDelay(10, queue: .mainQueue()) |> then(.single(())) |> restart).start(next: { [weak self] in self?.load() }))
        return { [weak self] in self?.dispose() }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        guard let box else { return false }
        let chats = box.chats, nav = box.navigation, context = box.context
        switch requestAction.fields {
        case .aiAgentProfileMessage: nav.close(); chats.openAgent(agent)
        case .aiAgentProfileEdit:
            nav.open("ai.agent.edit", context: context, state: ["agentId": .int(agent.id), "name": .string(agent.name), "instructions": .string(agent.instructions), "initial": LoomAppDataAIAssistant.avatarValue(agent.avatar), "choices": .list(LocalAgentAvatar.animals.map(Value.string))]) { [weak self] in
                if let saved = LoomAppDataAIAssistant.agentFrom($0) { self?.applyAgent(saved) }
            }
        case .aiAgentProfileOpenRoutine(let inputKey):
            guard let current = routines.first(where: { aiRoutineKey($0) == inputKey }) else { return true }
            nav.open("ai.routine", context: context, state: current.loomState(titles: titles), native: ["routine": current, "titles": titles]) { [weak self] value in
                guard let self, let box = self.box else { return }
                if let saved = LoomAppDataAIAssistant.routineFrom(value) {
                    let key = aiRoutineKey(saved)
                    self.routines = self.routines.map { aiRoutineKey($0) == key ? saved : $0 }; self.send(); box.chats.routinesChanged(); self.load()
                } else if value.asString == "delete" {
                    self.removeRoutine(current) { [weak box] in
                        if let box { LoomAppUI.info(AIAssistantChatContents.describe($0), plain: true, for: bestWindow(box.context, nil)) }
                    }
                }
            }
        case .aiAgentProfileToggleRoutine(let inputEvent, let inputKey):
            guard let current = routines.first(where: { aiRoutineKey($0) == inputKey }) else { return true }
            let paused = !current.paused
            routines = routines.map { aiRoutineKey($0) == inputKey ? aiRoutinePaused($0, paused) : $0 }; send()
            actionsDisposable.add((service.perform { aiPauseRoutine(current, paused, $0) } |> deliverOnMainQueue).start(error: { [weak self] in call.send(inputEvent, [LoomAppDataAIAssistant.errorValue($0)]); self?.load() }, completed: { [weak self] in self?.box?.chats.routinesChanged(); self?.load() }))
        case .aiAgentProfileRemoveRoutine(let inputEvent, let inputKey):
            guard let routine = routines.first(where: { aiRoutineKey($0) == inputKey }) else { return true }
            removeRoutine(routine) { call.send(inputEvent, [LoomAppDataAIAssistant.errorValue($0)]) }
        case .aiAgentProfileAddRoutine(let inputDraft): nav.close(); chats.openAgent(agent, draft: inputDraft)
        case .aiAgentProfileEditInstructions:
            nav.open("ai.agent.instructions", context: context, state: ["agentId": .int(agent.id), "name": .string(agent.name), "instructions": .string(agent.instructions)]) { [weak self] v in
                if let s = LoomAppDataAIAssistant.agentFrom(v) { self?.applyAgent(s) }
            }
        case .aiAgentProfileSetSpeed(let inputEvent, let inputSpeed):
            let c = agent, id = agentId
            guard !inputSpeed.isEmpty, c.speed != inputSpeed else { return true }
            actionsDisposable.add((service.perform { $0.saveAgent(id: id, name: c.name, instructions: c.instructions, avatar: nil, speed: inputSpeed) } |> deliverOnMainQueue).start(next: { [weak self] in self?.applyAgent($0) }, error: { call.send(inputEvent, [LoomAppDataAIAssistant.errorValue($0)]) }))
        case .aiAgentProfileOpenAccess:
            nav.open("ai.access.agent", context: context, state: ["key": .string(accessKey), "title": .string(agent.name)], observers: ["access": { [weak self] _ in self?.refreshAccess() }, "folders": { [weak self] _ in self?.refreshAccess() }])
        case .aiAgentProfileToggleChatList:
            if let cid = chats.store.conversation(agent: agent.id)?.id ?? chats.chatListConversation(agent: agent) {
                chats.setChatList(cid, !(chats.store.conversation(cid)?.chatList == true))
            }
            chatList = chats.store.conversation(agent: agentId)?.chatList == true; send()
        case .aiAgentProfileOpenGroup(let id):
            if let g = groups.first(where: { $0.id == id }) { nav.open("ai.group.profile", context: context, state: ["id": .int(g.id)], native: ["group": g]) }
        case .aiAgentProfileDelete(let inputEvent):
            let id = agentId
            actionsDisposable.add((service.perform { $0.removeAgent(id: id) } |> deliverOnMainQueue).start(next: { [weak self] removed in
                guard let self, let box = self.box else { return }
                box.chats.agentRemoved(self.agent.id, removedGroups: removed.groups); box.chats.routinesChanged(); box.navigation.close()
            }, error: { call.send(inputEvent, [LoomAppDataAIAssistant.errorValue($0)]) }))
        default: return false
        }
        return true
    }
}

extension AIProfileBox {
    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch requestRead.fields {
        case .aiProfileChat(let raw):
            let id = Int32(raw)
            let send = { [weak self] in
                guard let self else { return }
                guard let c = self.chats.store.conversation(id) else { self.navigation.close(); return }
                let ids = c.peer.map { self.chats.chatAgents($0) } ?? []
                let hooks = c.peer.map { chat in Dictionary(ids.map { ($0, self.chats.chatAgentHooks($0, in: chat).map(\.title)) }, uniquingKeysWith: { f, _ in f }) } ?? [:]
                let rows: [Value] = ids.map { aid in
                    let a = self.chatAgents.first { $0.id == aid }
                    return .record(["id": .int(aid), "name": .string(a?.name ?? self.chats.agentName(aid) ?? ""), "hooks": .list((hooks[aid] ?? []).map(Value.string)), "avatar": .string(a.map { aiProfileAvatarName($0.avatar, row: true) } ?? "")])
                }
                emit(LoomAppDataUpdate(.record(["ready": .bool(true), "title": .string(c.title), "mainTitle": .string(AIAssistantConversations.mainTitle), "main": .bool(c.isMain), "project": .string(c.project ?? ""), "projects": .list(self.chats.store.projects.map(Value.string)), "pinned": .bool(c.pinned), "chatList": .bool(c.chatList == true), "peer": .bool(c.peer != nil), "agents": .list(rows), "custom": .list(self.chatAgents.map { .record(["id": .int($0.id), "name": .string($0.name)]) })])))
            }
            send()
            let changes = (chats.changes |> deliverOnMainQueue).start(next: { send() })
            var agentsDisp: Disposable?
            if chats.store.conversation(id)?.peer != nil {
                agentsDisp = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { [weak self] in self?.chatAgents = $0; send() })
            }
            return { changes.dispose(); agentsDisp?.dispose() }
        case .aiProfileGroup:
            guard let group else { return nil }
            let st = groupState ?? AIGroupProfileState(box: self, group: group)
            groupState = st
            return st.observe(call) { emit(LoomAppDataUpdate($0)) }
        case .aiAgentProfileState:
            guard let agent else { return nil }
            let st = agentState ?? AIAgentProfileState(box: self, engine: backend.engine, agent: agent, animatedEmojies: (backend.hooks.assistant as? AIAssistantLoomScreens)?.animatedEmojies ?? { _ in .single([:]) })
            agentState = st
            return st.observe { emit(LoomAppDataUpdate($0)) }
        default: return nil
        }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch requestAction.fields {
        case .aiProfileRenameChat(let raw), .aiProfileOpenChat(let raw), .aiProfileDeleteChat(let raw), .aiProfileSetPinned(let raw, _), .aiProfileSetChatList(let raw, _), .aiProfileMove(let raw, _), .aiProfileNewProject(let raw), .aiProfileOpenAgent(let raw):
            guard let id = Int32(exactly: raw) else { return false }
            switch requestAction.fields {
            case .aiProfileRenameChat: if let c = chats.store.conversation(id) { aiAskName(self, kind: "chat", text: c.title, call: call) { [chats] in chats.rename(c.id, title: $0) } }
            case .aiProfileOpenChat: if let c = chats.store.conversation(id) { navigation.close(); chats.open(c.id) }
            case .aiProfileDeleteChat: if let c = chats.store.conversation(id) { navigation.close(); chats.delete(c.id) }
            case .aiProfileSetPinned(_, let value): if let c = chats.store.conversation(id) { chats.setPinned(c.id, value) }
            case .aiProfileSetChatList(_, let value): if let c = chats.store.conversation(id) { chats.setChatList(c.id, value) }
            case .aiProfileMove(_, let value): if let c = chats.store.conversation(id) { chats.move(c.id, toProject: value.isEmpty ? nil : value) }
            case .aiProfileNewProject: if let c = chats.store.conversation(id) { aiAskName(self, kind: "project", text: "", call: call) { [chats] in if let p = chats.addProject($0) { chats.move(c.id, toProject: p) } } }
            case .aiProfileOpenAgent:
                if let agent = chatAgents.first(where: { $0.id == raw }) { navigation.open("ai.agent.profile", context: context, native: ["agent": agent]) }
                else { chats.openProfile(agentId: Int(id), for: aiProfileWindow(context, call)) }
            default: break
            }
            return true
        case .aiProfileReloadGroup, .aiProfileRenameGroup, .aiProfileOpenGroupChat, .aiProfileDeleteGroup, .aiProfileSetMembers, .aiProfileSetDiscuss, .aiProfileSetSummary, .aiProfileSetGroupChatList, .aiProfileOpenMember:
            return groupState?.perform(requestAction, call) ?? false
        case .aiAgentProfileMessage, .aiAgentProfileEdit, .aiAgentProfileOpenRoutine, .aiAgentProfileToggleRoutine, .aiAgentProfileRemoveRoutine, .aiAgentProfileAddRoutine, .aiAgentProfileEditInstructions, .aiAgentProfileSetSpeed, .aiAgentProfileOpenAccess, .aiAgentProfileToggleChatList, .aiAgentProfileOpenGroup, .aiAgentProfileDelete:
            return agentState?.perform(requestAction, call) ?? false
        default: return false
        }
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let raw: Int, agent: Int
        switch requestWrite.fields {
        case .aiProfileAddAgent(let id, let key), .aiProfileRemoveAgent(let id, let key): (raw, agent) = (id, key)
        default: return false
        }
        guard let conversation = Int32(exactly: raw), let current = chats.store.conversation(conversation), let chat = current.peer else { call.reply(); return true }
        call.waiveTimeout()
        let done: (String?) -> Void = { if let e = $0 { call.fail(.string(e)) } else { call.reply() } }
        if requestWrite.operation == .aiProfileAddAgent { chats.addAgent(agent, toChat: chat, conversation: current.id, completion: done) }
        else { chats.removeAgent(agent, fromChat: chat, completion: done) }
        return true
    }
}
